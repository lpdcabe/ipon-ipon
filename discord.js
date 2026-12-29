import {verify} from 'node:crypto'
import {waitUntil} from '@vercel/functions'
import {createClient} from '@supabase/supabase-js'
import {notifyMembers} from './realtime.js'

const week={name:'week',type:4,description:'Week of the unpaid ticket',required:true,min_value:1,max_value:52}
export const commands=[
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

async function respond(event,env){
  const option=name=>event.data.options?.find(x=>x.name===name)?.value
  const client=createClient(env.SUPABASE_URL,env.SUPABASE_SERVICE_ROLE_KEY,{
    auth:{persistSession:false,autoRefreshToken:false}
  })
  const fallback='Could not confirm this command. Check IPON before trying again.'
  let content=fallback
  let data
  try{
    const result=await client.rpc('ipon_command',{actor:event.member.user.id,interaction:event.id,
      command_name:event.data.name,ticket:option('week')??null,partner:option('member')??null})
    data=result.data
    content=result.error?.code==='P0001'?result.error.message:data?.reply||fallback
  }catch{console.warn('Discord command unavailable')}
  const endpoint='https://discord.com/api/v10/webhooks/'+event.application_id+'/'+encodeURIComponent(event.token)+'/messages/@original'
  const reply=fetch(endpoint,{method:'PATCH',headers:{'Content-Type':'application/json'},
    body:JSON.stringify({content:content.slice(0,2000),allowed_mentions:{parse:[]}})})
    .then(r=>{if(!r.ok)console.warn('Discord reply failed',r.status)})
  await Promise.all([reply,data?.members&&notifyMembers(data,env.SUPABASE_URL,env.SUPABASE_PUBLISHABLE_KEY)])
}

export function interactions(req,res){
  const env=process.env
  if(!verified(req.body,req.get('x-signature-timestamp'),req.get('x-signature-ed25519'),env.DISCORD_PUBLIC_KEY))
    return res.sendStatus(401)
  const event=JSON.parse(req.body.toString('utf8'))
  if(event.type===1)return res.json({type:1})
  if(event.type!==2||!env.DISCORD_GUILD_ID||event.guild_id!==env.DISCORD_GUILD_ID||
    event.application_id!==env.DISCORD_APPLICATION_ID||!event.member?.user?.id||
    !commands.some(c=>c.name===event.data?.name))return res.sendStatus(403)
  if(!env.SUPABASE_SERVICE_ROLE_KEY)return res.json({type:4,data:{flags:64,content:'IPON commands are not configured yet.'}})
  waitUntil(respond(event,env).catch(()=>console.warn('Discord response or live refresh unavailable')))
  return res.json({type:5,data:{flags:64}})
}
