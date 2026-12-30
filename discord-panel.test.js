import test from 'node:test'
import assert from 'node:assert/strict'
import {panelResponse} from './discord-panel.js'

test('Shared dashboard only includes group data and ticket confirmations preserve the preview ID',async()=>{
  const calls=[]
  const run=(id,data={})=>panelResponse({id:'123',type:3,data:{custom_id:'ipon:'+id},member:{user:{id:'456'}}},
    {rpc:async(name,args)=>{calls.push(args);return {data}}})
  const group={title:'IPON',week:2,roster:5,saved:920,goal:137800,admin:true,reply:'private'}
  const {publish}=await run('publish',group)
  assert.doesNotMatch(JSON.stringify(publish),/private|Publish to this channel/)
  assert.equal(publish.components.length,2)
  const preview=await run('draw',{reply:'Draw?',week:3})
  await run(preview.components[0].components[0].custom_id.slice(5),{reply:'Done'})
  assert.equal(calls.at(-1).target_week,3)
  assert.equal(calls.at(-1).interaction,'123')
  assert.equal(calls.at(-1).action_name,'confirmdraw')
  const tickets=await run('reroll',{tickets:Array.from({length:52},(_,i)=>[i+1,(i+1)*20])})
  assert.deepEqual(tickets.components.map(r=>r.components[0].options.length),[25,25,2])
})
