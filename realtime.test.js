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

test('Discord shares new screenshots only on confirmed submission and sends status updates without files',async t=>{
  const {alertReceipt}=await import('./receipt-alert.js')
  const send=t.mock.method(globalThis,'fetch',async()=>({ok:true,json:async()=>({attachments:[{filename:'receipt.jpg'}]})}))
  const env={DISCORD_RECEIPTS_WEBHOOK:'https://discord.com/api/webhooks/123/mock',DISCORD_RECEIPTS_GROUP:'target'}
  const payment={id:crypto.randomUUID(),payer:'member',status:'pending',ref:'PRIVATE123',total:599,items:[{week:1},{week:3}]}
  const state={g:{code:'target'},u:{id:'member'},members:[{id:'member',name:'Sam'}],payments:[{...payment,id:crypto.randomUUID(),payer:'other'},payment]}
  const entry=JSON.stringify({ref:'private-123',image:'data:image/jpeg;base64,/9j/AAAA',shareReceipt:true})
  await alertReceipt(state,entry,{...env,DISCORD_RECEIPTS_GROUP:'wrong'})
  await alertReceipt(state,entry,{...env,DISCORD_RECEIPTS_WEBHOOK:''})
  await alertReceipt(state,entry,env)
  assert.equal(send.mock.calls.length,1)
  const [url,opts]=send.mock.calls[0].arguments
  assert.equal(url,env.DISCORD_RECEIPTS_WEBHOOK+'?wait=true')
  const payload=JSON.parse(opts.body.get('payload_json'))
  assert.equal(payload.embeds[0].url,'https://ipon-system-seven.vercel.app/?review='+payment.id)
  assert.deepEqual(payload.embeds[0].fields.map(f=>f.value),['Sam','₱599','1, 3'])
  assert.equal(payload.embeds[0].image.url,'attachment://receipt.jpg')
  const file=opts.body.get('files[0]')
  assert.equal(file.name,'receipt.jpg')
  assert.equal(Buffer.from(await file.arrayBuffer()).toString('base64'),'/9j/AAAA')
  assert.doesNotMatch(opts.body.get('payload_json'),/PRIVATE123|base64/)
  assert.deepEqual(payload.allowed_mentions.parse,[])
  const auto={...state,autoApproval:true,payments:[{...payment,status:'approved',automatic:true}]}
  await alertReceipt(auto,entry,env)
  const approved=send.mock.calls.at(-1).arguments[1].body
  assert.equal(JSON.parse(approved.get('payload_json')).embeds[0].title,'Payment auto-approved')
  assert.equal(approved.get('files[0]').name,'receipt.jpg')
  await alertReceipt(state,JSON.stringify({ref:payment.ref}),env)
  assert.equal(send.mock.calls.at(-1).arguments[1].body.has('files[0]'),false)
  state.u.id='admin'
  const share=JSON.stringify({id:payment.id,shareReceipt:true,image:JSON.parse(entry).image})
  assert.equal(await alertReceipt(state,share,env,'share'),undefined)
  state.adminEmails=[]
  assert.equal(await alertReceipt(state,share,env,'share'),true)
  assert.equal(send.mock.calls.at(-1).arguments[1].body.get('files[0]').name,'receipt.jpg')
  send.mock.mockImplementationOnce(async()=>({ok:true,json:async()=>({attachments:[]})}))
  await assert.rejects(alertReceipt(state,share,env,'share'),/Attachment missing/)
  for(const [op,status] of [['approve','approved'],['reject','rejected']]){
    payment.status=status
    await alertReceipt(state,JSON.stringify({id:payment.id,reason:'confidential'}),env,op)
    const form=send.mock.calls.at(-1).arguments[1].body
    assert.equal(form.has('files[0]'),false)
    assert.equal(JSON.parse(form.get('payload_json')).embeds[0].title,'Payment '+status)
    assert.doesNotMatch(form.get('payload_json'),/confidential/)
  }
})
