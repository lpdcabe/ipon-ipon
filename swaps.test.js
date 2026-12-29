import test from 'node:test'
import assert from 'node:assert/strict'
import {localDatabase} from './local.js'
test('Swap consent, stale tickets, Manila limits and pool integrity',async t=>{
  const {db,users,call}=await localDatabase()
  t.after(()=>db.close())
  const [a,b,c]=users.map(u=>u.id)
  const {g}=await call(a,'create','Group')
  await call(b,'join',g.code)
  await call(c,'create','Other')
  await db.exec("update ipon.groups set starts=current_date-365")
  for(const [id,n] of [[a,20],[b,40],[c,60]])await db.query('insert into ipon.draws(uid,week,amount) values($1,1,$2)',[id,n])
  const act=(id,op,body,week=1)=>call(id,op,JSON.stringify(body),week)
  const offer=()=>act(a,'offer',{uid:b,amount:20,requested:40})
  await assert.rejects(act(a,'offer',{uid:c,amount:20,requested:60}))
  const first=(await offer()).swaps[0]
  await assert.rejects(act(a,'accept',first))
  await assert.rejects(act(c,'accept',first))
  await act(b,'decline',first)
  const second=(await offer()).swaps[0]
  await act(a,'cancel',second)
  const next=(await offer()).swaps[0]
  const swapped=await act(b,'accept',next)
  assert.equal(swapped.rerollsLeft,2)
  assert.equal(swapped.members.find(m=>m.id===b).draws[0].amount,20)
  await assert.rejects(call(a,'save','20',1))
  const roll=async()=>act(a,'reroll',{amount:(await call(a,'state')).members.find(m=>m.id===a).draws[0].amount})
  const pending=(await act(b,'offer',{uid:a,amount:20,requested:40})).swaps[0]
  assert.equal((await roll()).rerollsLeft,1)
  await assert.rejects(act(a,'accept',pending))
  assert.equal((await roll()).rerollsLeft,0)
  await assert.rejects(roll(),/monthly/)
  await db.exec("update ipon.rerolls set used_at=now()-interval '1 month'")
  assert.equal((await roll()).rerollsLeft,1)
  await call(a,'save',null,1)
  await assert.rejects(roll(),/pending/)
  for(let i=2;i<=52;i++)await call(a,'draw',null,i)
  const ds=(await call(a,'state')).members.find(m=>m.id===a).draws
  assert.equal(ds.reduce((v,d)=>v+d.amount,0),27560)
  await assert.rejects(act(a,'reroll',{amount:ds[51].amount},52),/unused/)
})
