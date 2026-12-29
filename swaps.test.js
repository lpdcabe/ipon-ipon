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

test('First five cap is account-specific and preserves confirmed history',async t=>{
  const {readFile}=await import('node:fs/promises')
  const {db,users,call}=await localDatabase()
  t.after(()=>db.close())
  const [a,b]=users.map(m=>m.id)
  const {g}=await call(a,'create','Trip')
  await call(b,'join',g.code)
  await db.exec('update ipon.groups set starts=current_date-365')
  for(let i=1;i<=5;i++)await call(a,'draw',null,i)
  const mine=async()=> (await call(a,'state')).members.find(m=>m.id===a)
  const initial=await mine()
  assert.equal(initial.firstFiveLimit,300)
  assert.ok(initial.draws.every(d=>d.amount<=300))
  await db.query('insert into ipon.draws(uid,week,amount) values ($1,1,900)',[b])
  await assert.rejects(call(b,'offer',JSON.stringify({amount:900,uid:a,requested:initial.draws[0].amount}),1),/limit/)
  await call(a,'reroll',JSON.stringify({amount:initial.draws[0].amount}),1)
  assert.ok((await mine()).draws[0].amount<=300)
  await db.query('update ipon.draws set amount=600+20*week where uid=$1 and week<=2',[a])
  await call(a,'save',null,2)
  const sql=await readFile('supabase/migrations/202612300008_ticket_limit.sql','utf8')
  await db.exec(sql)
  await db.exec(sql)
  const after=await mine()
  assert.ok(after.draws[0].amount<=300)
  assert.equal(after.draws[1].amount,640)
  assert.equal((await call(a,'state')).rerollsLeft,1)
  assert.equal((await db.query('select * from ipon.ticket_adjustments')).rows.length,1)
  assert.equal((await db.query('select ipon.ticket_limit($1,6) as n,ipon.ticket_limit($2,1) as other',[a,b])).rows[0].n,1040)
  assert.equal((await call(b,'state')).members.find(m=>m.id===b).firstFiveLimit,1040)
})

test('Free redraws, regular rerolls, accepted swaps and one-time Discord catch-up',async t=>{
  const {readFile}=await import('node:fs/promises')
  const {db,users,call}=await localDatabase()
  t.after(()=>db.close())
  const [a,b,c]=users.map(u=>u.id)
  const {g}=await call(a,'create','Vietnam 2027')
  await call(b,'join',g.code)
  await call(c,'create','Other')
  await db.exec(`
    update ipon.groups set starts=current_date-30;
    create schema vault;
    create table vault.decrypted_secrets(name text primary key,decrypted_secret text);
    create schema net;
    create table net.messages(payload jsonb,destination text);
    create function net.http_post(url text,headers jsonb,body jsonb) returns bigint
      language sql as $$insert into net.messages values(body,url) returning 1::bigint$$;
    create schema cron;
    create function cron.schedule(text,text,text) returns bigint language sql as $$select 1::bigint$$;
  `)
  await db.exec((await readFile('supabase/migrations/202612290004_discord_embeds.sql','utf8')).replace(/^create extension .*;$/gm,''))
  await db.query("update ipon.members set name='anne' where id=$1",[b])
  for(const uid of [a,b,c])await db.query('insert into ipon.draws(uid,week,amount) values ($1,1,20),($1,2,40),($1,3,60)',[uid])
  await db.query('update ipon.draws set amount=80 where uid=$1 and week=2',[b])
  await db.query('insert into ipon.free_draw_log(member_id,week,previous,replacement) values($1,1,300,20)',[b])
  await db.query("insert into vault.decrypted_secrets values ('ipon_discord_group_code',$1),('ipon_discord_draw','https://discord.com/api/webhooks/123/mock')",[g.code])
  const sql=await readFile('supabase/migrations/202612300009_free_notifications.sql','utf8')
  await db.exec(sql)
  await db.exec(sql)
  const act=(user,op,data,w)=>call(user,op,JSON.stringify(data),w)
  const free=(user,uid,amount,w)=>act(user,'free',{uid,amount},w)
  await assert.rejects(free(b,a,20,1),/Admin/)
  await assert.rejects(free(a,c,20,1),/group member/)
  await assert.rejects(free(a,b,20,1),/already used/)
  await assert.rejects(free(a,a,100,1),/changed/)
  const offer=await act(a,'offer',{uid:b,amount:40,requested:80},2)
  await act(b,'accept',{id:offer.swaps[0].id},2)
  const state=await free(a,a,20,1)
  assert.equal(state.rerollsLeft,2)
  const r=state.freeDraws.find(r=>r.member_id===a)
  assert.ok(r.replacement<=300&&r.replacement!==20)
  await assert.rejects(free(a,a,r.replacement,1),/already used/)
  assert.equal((await call(b,'state')).freeDraws.length,1)
  await act(b,'reroll',{amount:60},3)
  const rows=(await db.query('select * from net.messages')).rows
  assert.equal(rows.length,4)
  assert.ok(rows.every(r=>r.destination.endsWith('/123/mock')))
  assert.deepEqual(rows.map(r=>r.payload.embeds[0].title.split(' • ')[1]),['Free reroll','Ticket swap','Free reroll','Reroll'])
  await call(b,'save',null,2)
  await assert.rejects(free(a,b,40,2),/already saved/)
})
