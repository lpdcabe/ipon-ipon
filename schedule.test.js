import test from 'node:test'
import assert from 'node:assert/strict'
import {localDatabase} from './local.js'
test('admin schedule, instant unlock, advance, pause, reminders and history',async t=>{
  const {db,users,call}=await localDatabase()
  t.after(()=>db.close())
  const [a,b]=users.map(u=>u.id)
  const {g}=await call(a,'create','Team')
  await call(b,'join',g.code)
  await db.exec("update ipon.groups set starts=current_date+30")
  let state=await call(a,'state')
  const update=(action,data={},user=a)=>call(user,'schedule',JSON.stringify({
    revision:state.g.revision,week:state.week,action,...data
  }))
  await assert.rejects(update('start',{},b),/Admin/)
  const settings={day:3,zone:'Asia/Manila',start:'2099-01-04',time:'12:30',advance:true}
  state=await update('edit',settings)
  assert.equal(state.available,0)
  assert.equal(state.g.opens.length,53)
  assert.equal(Date.parse(state.g.opens[0]),Date.parse('2099-01-04T12:30:00+08:00'))
  assert.equal(new Date(state.g.opens[1]).getUTCDay(),3)
  await assert.rejects(call(b,'draw',null,1))
  state=await update('start')
  assert.equal(state.week,1)
  assert.equal(state.available,2)
  const first=state.g.opens.slice(0,2)
  await call(b,'draw',null,1)
  await call(b,'draw',null,2)
  await assert.rejects(call(b,'draw',null,3))
  state=await update('edit',{...settings,zone:'UTC',day:5,advance:false})
  assert.deepEqual(state.g.opens.slice(0,2),first)
  assert.equal(new Date(state.g.opens[2]).getUTCDay(),5)
  state=await update('pause')
  await assert.rejects(call(a,'draw',null,1),/paused/)
  await call(b,'save',null,1)
  state=await update('resume')
  state=await update('unlock')
  assert.equal(state.week,2)
  assert.equal(state.activity.length,6)
  assert.equal((await call(b,'state')).activity,null)
  await assert.rejects(update('unlock',{revision:0}),/changed/)
  await db.exec(`
    create function ipon.discord_target() returns text language sql as $$select code from ipon.groups limit 1$$;
    drop function ipon.discord_card(text,text,text,text,int,bigint,bigint); create table ipon.sent(k text);
    create function ipon.discord_card(text,text,text,text,int,bigint) returns void language sql as $$insert into ipon.sent values($2)$$;
  `)
  const third=state.g.opens[2]
  await db.query('select ipon.scheduled_reminders($1)',[third])
  assert.equal((await db.query('select k from ipon.sent')).rows[0].k,'sunday:3')
})

