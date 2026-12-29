import test from 'node:test'
import assert from 'node:assert/strict'
import {localDatabase} from './local.js'

test('Independent pools, Sunday gates, late saves and private groups',async t=>{
  const {db,users,call}=await localDatabase()
  t.after(()=>db.close())
  const [a,b,c]=users.map(u=>u.id)
  const {g}=await call(a,'create','Team')
  await assert.rejects(call(a,'draw',null,1))
  const group=await call(b,'join',g.code)
  assert.equal(new Date(group.g.starts).getUTCDay(),0)
  assert.equal((await call(c,'state')).members,undefined)
  await db.exec("update ipon.groups set starts=(now() at time zone 'Asia/Manila')::date-6")
  await call(a,'draw',null,1)
  await assert.rejects(call(a,'draw',null,1))
  await assert.rejects(call(a,'draw',null,2))
  await db.exec('update ipon.groups set starts=starts-1')
  await call(a,'draw',null,2)
  await call(b,'save',null,1)
  assert.equal((await call(a,'state')).members.find(m=>m.id===a).draws[0].saved,null)
  await db.exec('update ipon.groups set starts=starts-364')
  await assert.rejects(call(c,'join',g.code))
  for(const id of [a,b]){
    for(let i=id===a?3:1;i<=52;i++)await call(id,'draw',null,i)
    for(let i=1;i<=52;i++)await call(id,'save',null,i)
    await assert.rejects(call(id,'draw',null,53))
  }
  for(const m of (await call(a,'state')).members){
    assert.equal(new Set(m.draws.map(d=>d.amount)).size,52)
    assert.equal(m.draws.reduce((n,d)=>n+(d.saved?d.amount:0),0),27560)
  }
})

test('Only a confirmed owner can manage email access',async t=>{
  const {db,users,call}=await localDatabase()
  t.after(()=>db.close())
  const [admin,member]=users.map(u=>u.id)
  assert.equal((await call(member,'state')).adminEmails,undefined)
  await assert.rejects(call(member,'allow','other@example.org'),/Admin access required/)
  await assert.rejects(call(admin,'allow','invalid'),/valid email/)
  await call(admin,'remove','Sam@example.org')
  await assert.rejects(call(member,'create','Team'),/Ask the IPON admin/)
  const state=await call(admin,'allow',' SAM@example.org ')
  assert.deepEqual(state.adminEmails,['jo@example.org','sam@example.org'])
  await call(member,'state')
  await db.query('update auth.users set email_confirmed_at=null where id=$1',[admin])
  await assert.rejects(call(admin,'allow','other@example.org'),/Confirm your email/)
  const perms=await db.query("select has_function_privilege('authenticated','ipon.ipon_action(text,text,integer)','execute') as bypass")
  assert.equal(perms.rows[0].bypass,false)
})
