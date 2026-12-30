import {verify} from 'node:crypto'
import {waitUntil} from '@vercel/functions'
import {createClient} from '@supabase/supabase-js'
import {notifyMembers} from './realtime.js'
import {dashboard,panelResponse} from './discord-panel.js'

const week={name:'week',type:4,description:'Week of the unpaid ticket',required:true,min_value:1,max_value:52}
export const commands=[
  ['dashboard','Open your IPON controls and group progress'],
  ['status','See this week’s draws and payments'],
  ['profile','Check your tickets, savings and achievements'],
  ['help','Show the IPON command guide'],
  ['balance','Check your savings and outstanding tickets'],
  ['group','See group savings and goal'],
  ['unpaid','List members with outstanding tickets'],
  ['draw','Draw your next available weekly ticket'],
  ['reroll','Use one monthly reroll on an unpaid ticket',[week]],
  ['swap','Offer a same-week swap for approval',[week,{name:'member',type:6,description:'Swap partner',required:true}]],
  ['leaderboard','Rank members by savings'],
  ['countdown','Days until Vietnam'],
  ['pay','Open Pay Here in IPON']
].map(([name,description,options])=>({name,description,options,type:1}))

export function verified(raw,time,signature,key){
  if(!Buffer.isBuffer(raw)||!/^\d{10}$/.test(time)||Math.abs(Date.now()/1000-Number(time))>300||
    !/^[a-f0-9]{128}$/i.test(signature)||!/^[a-f0-9]{64}$/i.test(key))return false
  const der=Buffer.from('302a300506032b6570032100'+key,'hex')
  return verify(null,Buffer.concat([Buffer.from(time),raw]),{key:der,type:'spki',format:'der'},Buffer.from(signature,'hex'))
}

export async function updateBoard(env=process.env){
  if(!env.DISCORD_BOT_TOKEN||!env.SUPABASE_SERVICE_ROLE_KEY)return
  try{
    const client=createClient(env.SUPABASE_URL,env.SUPABASE_SERVICE_ROLE_KEY,{auth:{persistSession:false,autoRefreshToken:false}})
    const {data,error}=await client.rpc('ipon_board',{})
    if(error)throw error
    if(!data)return
    if(![data.channel,data.message].every(id=>/^\d{17,20}$/.test(id)))return
    const r=await fetch('https://discord.com/api/v10/channels/'+data.channel+'/messages/'+data.message,{
      method:'PATCH',headers:{Authorization:'Bot '+env.DISCORD_BOT_TOKEN,'Content-Type':'application/json'},
      body:JSON.stringify({...dashboard(data.stats,true),allowed_mentions:{parse:[]}}),signal:AbortSignal.timeout(4500)})
    if(!r.ok)console.warn('Board refresh failed',r.status)
  }catch{console.warn('Board update unavailable')}
}

async function respond(event,env){
  const client=createClient(env.SUPABASE_URL,env.SUPABASE_SERVICE_ROLE_KEY,{
    auth:{persistSession:false,autoRefreshToken:false}
  })
  const fallback='Could not confirm this command. Check IPON before trying again.'
  const base='https://discord.com/api/v10/webhooks/'+event.application_id+'/'+encodeURIComponent(event.token)
  const send=(url,method,body)=>fetch(url,{method,headers:{'Content-Type':'application/json'},
    body:JSON.stringify({...body,allowed_mentions:{parse:[]}})})
  const refresh=event.data.custom_id==='ipon:refresh'
  let response={content:fallback}
  try{
    response=await panelResponse(event,client)
  }catch{console.warn('Discord command unavailable')}
  const {signal,publish,...body}=response
  body.content=body.content.slice(0,2000)
  if(event.data.custom_id==='ipon:publish'){
    if(publish){
      const posted=await send(base+'?wait=true','POST',publish)
      if(!posted.ok)body.content='Could not publish in this channel.'
      else{
        const message=await posted.json()
        const {error}=await client.rpc('ipon_board',{publisher:event.member.user.id,channel:message.channel_id,message:message.id})
        if(error||!env.DISCORD_BOT_TOKEN)body.content+=' Use Refresh to update totals.'
      }
    }
    return send(base,'POST',{...body,flags:64})
  }
  if(refresh&&!body.embeds)return send(base,'POST',{...body,flags:64})
  const reply=send(base+'/messages/@original','PATCH',body)
    .then(r=>{if(!r.ok)console.warn('Discord reply failed',r.status)})
  await Promise.allSettled([reply,signal&&notifyMembers(signal,env.SUPABASE_URL,env.SUPABASE_PUBLISHABLE_KEY),signal&&updateBoard(env)])
}

export function interactions(req,res){
  const env=process.env
  if(!verified(req.body,req.get('x-signature-timestamp'),req.get('x-signature-ed25519'),env.DISCORD_PUBLIC_KEY))
    return res.sendStatus(401)
  const event=JSON.parse(req.body.toString('utf8'))
  if(event.type===1)return res.json({type:1})
  const valid=event.type===2?commands.some(c=>c.name===event.data?.name):
    event.type===3&&/^ipon:(dashboard|refresh|publish|profile|status|draw|reroll|swap|leaderboard|help|choose|confirmdraw|confirmreroll|offer)(:|$)/.test(event.data?.custom_id)
  if(!valid||!env.DISCORD_GUILD_ID||event.guild_id!==env.DISCORD_GUILD_ID||
    event.application_id!==env.DISCORD_APPLICATION_ID||!event.member?.user?.id)return res.sendStatus(403)
  if(!env.SUPABASE_SERVICE_ROLE_KEY)return res.json({type:4,data:{flags:64,content:'IPON commands are not configured yet.'}})
  waitUntil(respond(event,env).catch(()=>console.warn('Discord response or live refresh unavailable')))
  return res.json(['ipon:refresh','ipon:publish'].includes(event.data.custom_id)?{type:6}:{type:5,data:{flags:64}})
}
