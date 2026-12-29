import { PGlite } from '@electric-sql/pglite'
import { readFile } from 'node:fs/promises'

export async function localDatabase(receipts=false){
  const db = new PGlite()
  await db.exec(`
    create role anon;
    create role authenticated;
    create schema auth;
    create table auth.users(id uuid primary key default gen_random_uuid(),raw_user_meta_data jsonb,email text,email_confirmed_at timestamptz default now());
    create function auth.uid() returns uuid language sql as $$
      select current_setting('ipon.user_id')::uuid
    $$;
    insert into auth.users(raw_user_meta_data) values ('{"name":"Alex"}'),('{"name":"Sam"}'),('{"name":"Jo"}');
    update auth.users set email=case when raw_user_meta_data->>'name'='Alex' then 'lpdcabe@gmail.com'
      else lower(raw_user_meta_data->>'name')||'@example.org' end;
  `)
  await db.exec(await readFile(new URL('./supabase/migrations/202612290001_ipon.sql',import.meta.url),'utf8'))
  await db.exec(await readFile(new URL('./supabase/migrations/202612290002_admin.sql',import.meta.url),'utf8'))
  await db.exec(await readFile(new URL('./supabase/migrations/202612290005_features.sql',import.meta.url),'utf8'))
  await db.exec(await readFile(new URL('./supabase/migrations/202612300006_swaps.sql',import.meta.url),'utf8'))
  await db.exec(await readFile(new URL('./supabase/migrations/202612300007_schedule.sql',import.meta.url),'utf8'))
  await db.exec(await readFile(new URL('./supabase/migrations/202612300008_ticket_limit.sql',import.meta.url),'utf8'))
  await db.exec(await readFile(new URL('./supabase/migrations/202612300009_free_notifications.sql',import.meta.url),'utf8'))
  await db.exec(await readFile(new URL('./supabase/migrations/202612300010_payment.sql',import.meta.url),'utf8'))
  await db.exec("insert into ipon.access_list(email) values ('sam@example.org'),('jo@example.org')")
  if(receipts)await db.exec(await readFile(new URL('./supabase/migrations/202612300011_receipts.sql',import.meta.url),'utf8'))
  if(receipts)await db.exec(await readFile(new URL('./supabase/migrations/202612300013_set_aside.sql',import.meta.url),'utf8'))
  const users=(await db.query("select id,raw_user_meta_data->>'name' as name from auth.users order by email like '%@gmail.com' desc,name desc")).rows
  const call=(id,op,entry=null,ticket=null)=>db.transaction(async tx=>{
    await tx.query("select set_config('ipon.user_id',$1,true)",[id])
    if(op==='payment')return (await tx.query('select public.ipon_payment($1,$2) as result',[ticket,entry])).rows[0].result
    return (await tx.query('select public.ipon_action($1,$2,$3) as result',[op,entry,ticket])).rows[0].result
  })
  return {db,users,call}
}
