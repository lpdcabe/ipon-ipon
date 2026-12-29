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

test('Discord only queues new draws and first deposits for the selected group', async t=>{
  const {readFile}=await import('node:fs/promises')
  const {db,users,call}=await localDatabase()
  t.after(()=>db.close())
  await db.exec(`
    create schema vault;
    create table vault.decrypted_secrets(name text primary key,decrypted_secret text);
    create schema net;
    create table net.messages(payload jsonb, destination text);
    create function net.http_post(url text, headers jsonb, body jsonb) returns bigint
    language sql as $$ insert into net.messages values(body,url) returning 1::bigint $$;
  `)
  const sql=await readFile('supabase/migrations/202612290003_discord.sql','utf8')
  await db.exec(sql.replace(/^create extension .*;$/gm,''))
  const [a,b,c]=users.map(u=>u.id)
  const {g}=await call(a,'create','Vietnam')
  await call(b,'join',g.code)
  await call(c,'create','Other')
  await db.exec("update ipon.groups set starts=current_date-1")
  await call(b,'draw',null,1)
  await db.query("insert into vault.decrypted_secrets values ('ipon_discord_group_code',$1),('ipon_discord_webhook','https://discord.com/api/webhooks/123/mock-token')",[g.code])
  await call(c,'draw',null,1)
  await call(a,'draw',null,1)
  await call(a,'save',null,1)
  await call(a,'save',null,1)
  const {rows}=await db.query('select payload from net.messages')
  assert.equal(rows.length,2)
  assert.match(rows[0].payload.content,/drew a ticket/)
  assert.match(rows[1].payload.content,/confirmed their deposit/)
  assert.ok(!JSON.stringify(rows).includes(g.code))
  await db.exec(`
    create schema cron;
    create function cron.schedule(text,text,text) returns bigint language sql as $$select 1::bigint$$;
    truncate net.messages;
    update ipon.groups set starts=date '2027-01-03';
  `)
  const upgrade=await readFile('supabase/migrations/202612290004_discord_embeds.sql','utf8')
  await db.exec(upgrade.replace(/^create extension .*;$/gm,''))
  await db.exec(await readFile('supabase/migrations/202612290005_features.sql','utf8'))
  await call(a,'discord',JSON.stringify({uid:b,discord:'123456789012345678'}))
  await call(a,'discord',JSON.stringify({uid:a,discord:'987654321012345678'}))
  for(const type of ['draw','save','pending','sunday','milestone','complete']){
    await db.query('insert into vault.decrypted_secrets values ($1,$2)',
      ['ipon_discord_'+type,'https://discord.com/api/webhooks/123/'+type])
  }
  await db.exec(`
    select ipon.discord_reminders('2027-01-10');
    select ipon.discord_reminders('2027-01-10');
    select ipon.discord_reminders('2027-01-15');
    select ipon.discord_reminders('2027-01-15');
    select ipon.discord_reminders('2028-01-02');
    update ipon.groups set starts=current_date-365;
  `)
  await call(c,'draw',null,2)
  await call(a,'draw',null,2)
  await call(b,'save',null,1)
  await call(b,'save',null,1)
  const cards=async()=> (await db.query('select payload from net.messages')).rows.map(r=>r.payload)
  const messages=await cards()
  assert.equal(messages.length,4)
  const embeds=messages.map(m=>m.embeds[0])
  assert.match(embeds[0].title,/Sunday/)
  assert.match(embeds[1].title,/Friday/)
  assert.match(embeds[2].description,/Alex.*drew.*₱/)
  assert.match(embeds[3].description,/Sam.*saved.*₱/)
  assert.equal(embeds[3].fields.length,2)
  assert.deepEqual(messages[0].allowed_mentions.parse,[])
  assert.deepEqual(messages[1].allowed_mentions.users,['123456789012345678'])
  assert.equal(messages[1].content,'<@123456789012345678>')
  assert.equal(messages[2].content,'')
  assert.ok(!JSON.stringify(messages).includes(g.code))
  for(const uid of [a,b]){
    await db.query(`insert into ipon.draws(uid,week,amount)
      select $1::uuid,row_number() over(order by n)+(select count(*) from ipon.draws where uid=$1),n*20
      from generate_series(1,52) n where not exists(select from ipon.draws where uid=$1 and amount=n*20)`,[uid])
    for(let i=2;i<=52;i++)await db.query('update ipon.draws set saved=now() where uid=$1 and week=$2',[uid,i])
  }
  const all=(await cards()).map(m=>m.embeds[0])
  assert.equal(all.filter(e=>e.title.includes('milestone')).length,5)
  assert.equal(all.filter(e=>e.title.includes('Challenge complete')).length,1)
  assert.equal(all.at(-1).fields[0].value,'₱55,120')
  const routes=async()=> (await db.query('select destination from net.messages')).rows.map(r=>r.destination.split('/').pop())
  const sent=await routes()
  assert.deepEqual(sent.slice(0,4),['sunday','pending','draw','save'])
  assert.equal(sent.filter(type=>type==='milestone').length,5)
  assert.equal(sent.at(-1),'complete')
  await db.exec(`
    delete from vault.decrypted_secrets where name in ('ipon_discord_pending','ipon_discord_milestone','ipon_discord_complete');
    insert into vault.decrypted_secrets values ('ipon_discord_reminders','reminders'),('ipon_discord_achievements','achievements');
  `)
  assert.deepEqual((await db.query("select ipon.discord_hook(k) as route from unnest(array['pending','milestone','complete']) as t(k)")).rows.map(r=>r.route),['reminders','achievements','achievements'])
  assert.match((await db.query("select ipon.discord_hook('sunday') as route")).rows[0].route,/sunday$/)
  await db.exec("delete from vault.decrypted_secrets where name='ipon_discord_sunday'; select ipon.discord_reminders('2027-01-17')")
  await db.query("update vault.decrypted_secrets set decrypted_secret=$1 where name='ipon_discord_group_code'",[(await call(c,'state')).g.code])
  await db.exec("delete from vault.decrypted_secrets where name='ipon_discord_draw'")
  await call(c,'draw',null,3)
  assert.equal((await routes()).at(-1),'mock-token')
  await db.exec('drop table net.messages')
  assert.ok((await call(c,'save',null,1)).members.find(m=>m.id===c).draws[0].saved)
})

test('Group administration, extra deposits and audited reversals',async t=>{
  const {db,users,call}=await localDatabase()
  t.after(()=>db.close())
  const [a,b,c]=users.map(u=>u.id)
  const {g}=await call(a,'create','Vietnam')
  await call(b,'join',g.code)
  await call(c,'create','Other')
  const post=(id,op,obj,week)=>call(id,op,JSON.stringify(obj),week)
  await db.exec("update ipon.groups set starts=current_date-1")
  const entry={id:b,amount:'125.50'}
  await post(b,'extra',entry)
  const member=await post(b,'extra',entry)
  assert.equal(member.extras.length,1)
  assert.equal(member.extras[0].amount,125.5)
  assert.equal(member.directory,undefined)
  assert.equal((await call(c,'state')).extras.length,0)
  await assert.rejects(post(b,'extra',{id:c,amount:'-50'}))
  await assert.rejects(post(b,'correct',{uid:b,extra:b,reason:'test'}),/Admin/)
  await assert.rejects(post(a,'pause',{uid:c}),/your group/)
  await post(a,'pause',{uid:b})
  await assert.rejects(call(b,'state'),/admin/)
  await post(a,'restore',{uid:b})
  const date=await post(a,'departure',{date:'2027-12-12'})
  assert.equal(date.g.departure,'2027-12-12')
  const fixed=await post(a,'correct',{uid:b,extra:b,reason:'Duplicate'})
  assert.equal(fixed.extras.length,0)
  await call(b,'draw',null,1)
  const state=await call(b,'save',null,1)
  const saved=state.members.find(m=>m.id===b).draws[0].saved
  const correction={uid:b,saved,reason:'Mistake'}
  const reopened=await post(a,'correct',correction,1)
  assert.equal(reopened.corrections.length,2)
  assert.equal(reopened.members.find(m=>m.id===b).draws[0].saved,null)
  await assert.rejects(post(a,'correct',correction,1),/changed/)
})
