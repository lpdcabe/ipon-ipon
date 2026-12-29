import {refreshTopic} from './client/topic.js'

export async function notifyMembers(data,url,apikey){
  const ids=new Set([data.u.id,...(data.members||[]).map(m=>m.id)])
  const messages=await Promise.all([...ids].map(async id=>({
    topic:await refreshTopic(id),event:'refresh',payload:{}
  })))
  const response=await fetch(url+'/realtime/v1/api/broadcast',{
    method:'POST',headers:{apikey,'Content-Type':'application/json'},
    body:JSON.stringify({messages}),signal:AbortSignal.timeout(2000)
  })
  if(!response.ok)throw Error('Broadcast failed')
}
