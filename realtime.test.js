import test from 'node:test'
import assert from 'node:assert/strict'
import {notifyMembers} from './realtime.js'
import {refreshTopic} from './client/topic.js'

test('one empty signal per distinct member without financial or account details',async t=>{
  const members=[{id:'user-a',name:'Test',draws:[{amount:500}]},{id:'user-b'}]
  const send=t.mock.method(globalThis,'fetch',async()=>({ok:true}))
  await notifyMembers({u:members[0],members},'https://example.org','test')
  const [url,options]=send.mock.calls[0].arguments
  assert.equal(url,'https://example.org/realtime/v1/api/broadcast')
  const {messages}=JSON.parse(options.body)
  assert.equal(messages.length,2)
  for(const [i,member] of members.entries()){
    assert.deepEqual(messages[i],{event:'refresh',payload:{},topic:await refreshTopic(member.id)})
    assert.ok(!options.body.includes(member.id))
  }
})

test('Discord receipt links only include the matching payment ID for the configured group',async t=>{
  const {alertReceipt}=await import('./receipt-alert.js')
  const send=t.mock.method(globalThis,'fetch',async()=>({ok:true}))
  const env={DISCORD_RECEIPTS_WEBHOOK:'https://discord.com/api/webhooks/123/mock',DISCORD_RECEIPTS_GROUP:'target'}
  const payment={id:crypto.randomUUID(),payer:'member',status:'pending',ref:'PRIVATE123',total:599}
  const state={g:{code:'target'},u:{id:'member',name:'PrivateName'},payments:[{...payment,id:crypto.randomUUID(),payer:'other'},payment]}
  const entry=JSON.stringify({ref:'private-123',image:'screenshot'})
  await alertReceipt(state,entry,{...env,DISCORD_RECEIPTS_GROUP:'wrong'})
  await alertReceipt(state,entry,{...env,DISCORD_RECEIPTS_WEBHOOK:''})
  await alertReceipt(state,entry,env)
  assert.equal(send.mock.calls.length,1)
  const [url,opts]=send.mock.calls[0].arguments
  assert.equal(url,env.DISCORD_RECEIPTS_WEBHOOK+'?wait=true')
  const payload=JSON.parse(opts.body)
  assert.equal(payload.embeds[0].url,'https://ipon-system-seven.vercel.app/?review='+payment.id)
  assert.doesNotMatch(opts.body.replace(payment.id,''),/599|private|screenshot|member|mock/i)
  assert.deepEqual(payload.allowed_mentions.parse,[])
})
