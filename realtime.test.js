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
