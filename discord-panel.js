const site='https://ipon-system-seven.vercel.app'
const row=(...components)=>({type:1,components})
const button=(label,id,style=2)=>({type:2,label,custom_id:'ipon:'+id,style})
const link=(label,url)=>({type:2,style:5,label,url})
const money=value=>'₱'+Number(value).toLocaleString('en-PH')
const panelActions=['dashboard','refresh','publish','profile','status','draw','reroll','swap','confirmdraw','confirmreroll','offer']
const help=[
  '**IPON · Quick guide**',
  '/dashboard · Interactive controls',
  '/profile · Savings, badges and tickets',
  '/status · This week’s draws and payments',
  '/balance · Personal totals',
  '/group · Group progress',
  '/unpaid · Outstanding balances',
  '/leaderboard · Savings rankings',
  '/countdown · Days until Vietnam',
  '/pay · Pay in IPON',
  '/draw · Draw a real ticket immediately',
  '/reroll week · Spend a reroll immediately',
  '/swap week member · Offer a swap for approval',
  '/help · Show this guide'
].join('\n')

export function dashboard(data,shared=false){
  const rows=[
    row(button('Draw','draw',3),button('Reroll','reroll'),button('Swap','swap'),link('Pay here',site+'/?tab=pay')),
    row(button('My profile','profile',1),button('Status','status'),button('Rankings','leaderboard'),button('Refresh',shared?'refresh':'dashboard'),button('Help','help'))
  ]
  if(!shared&&data.admin)rows.push(row(button('Publish to this channel','publish',1)))
  return {content:'',embeds:[{title:'✈️ '+data.title+' · Week '+data.week+'/52',url:site,color:10181046,
    description:'**'+money(data.saved)+'** of '+money(data.goal)+' saved together',
    fields:[{name:'Drawn',value:data.rolled+'/'+data.roster,inline:true},{name:'Paid',value:data.paid+'/'+data.roster,inline:true},
      {name:'Next raffle',value:data.paused?'Paused':data.next?'<t:'+data.next+':R>':'Final week',inline:true}],
    footer:{text:'IPON · Updated'},timestamp:new Date().toISOString()}],components:rows}
}

export async function panelResponse(event,client){
  const component=event.type===3
  const [name,w,amount,nonce]=component?event.data.custom_id.slice(5).split(':'):[event.data.name]
  if(name==='help')return {content:help}
  if(name==='choose'){
    const [week,value]=event.data.values[0].split(':')
    if(w==='swap')return {content:'Offer your Week '+week+' ticket ('+money(value)+'). Select a member to send the request.',
      components:[row({type:5,custom_id:'ipon:offer:'+week+':'+value+':'+event.id,placeholder:'Choose a swap partner'})]}
    return {content:'Spend one reroll to replace Week '+week+' ('+money(value)+')? Any pending offer will close.',
      components:[row(button('Confirm reroll','confirmreroll:'+week+':'+value+':'+event.id,4))]}
  }
  const actor=event.member.user.id
  const panel=panelActions.includes(name)&&(component||['dashboard','profile','status'].includes(name))
  const option=key=>event.data.options?.find(x=>x.name===key)?.value
  const result=panel?await client.rpc('ipon_panel',{actor,action_name:name,interaction:nonce||event.id,
    target_week:w?Number(w):null,expected:amount?Number(amount):null,partner:name==='offer'?event.data.values[0]:null})
    :await client.rpc('ipon_command',{actor,interaction:event.id,command_name:name,ticket:option('week')??null,partner:option('member')??null})
  if(result.error)return {content:result.error.code==='P0001'?result.error.message:
    result.error.code==='PGRST202'?'Ask the admin to install IPON migration 021.':'Check IPON before trying again.'}
  const data=result.data
  if(['dashboard','refresh','publish'].includes(name)){
    const shared=name!=='dashboard'
    const result=dashboard(data,shared)
    if(name==='publish')return {publish:result,content:'Dashboard posted. Pin it to keep it handy.'}
    return result
  }
  if(name==='status')return {content:'**Week '+data.week+' · '+data.rolled+'/'+data.roster+' drawn · '+data.paid+'/'+data.roster+' paid**\n'+data.reply}
  if(panel&&name==='draw')return {content:data.reply,components:[row(button('Confirm draw','confirmdraw:'+data.week+'::'+event.id,3))]}
  if(panel&&(name==='reroll'||name==='swap')){
    const components=[]
    for(let i=0;i<data.tickets.length;i+=25){
      components.push(row({type:3,custom_id:'ipon:choose:'+name+':'+i,placeholder:'Select a ticket · '+(i+1)+'–'+Math.min(i+25,data.tickets.length),
        options:data.tickets.slice(i,i+25).map(([week,value])=>({label:'Week '+week+' · '+money(value),value:week+':'+value}))}))
    }
    return {content:data.reply+(name==='reroll'?' '+data.remaining+' rerolls left.':''),components}
  }
  return {content:data.reply,signal:data.members?data:null}
}
