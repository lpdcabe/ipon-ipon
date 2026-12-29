-- Run after receipt review and Discord setup. No historical messages.
begin;
create or replace function ipon.payment_reminder() returns trigger
language plpgsql security definer set search_path='' as $$
declare
  hook text;
  event_id text:='payment-reminder:'||new.id;
  outstanding int;
  total bigint;
  ids text[];
  mentions text;
  request bigint;
begin
  if new.status<>'approved' or new.team is distinct from ipon.discord_target() then return new; end if;
  if tg_op='UPDATE' and old.status<>'pending' then return new; end if;
  -- Use only the dedicated reminder destination.
  select trim(decrypted_secret) into hook from vault.decrypted_secrets
    where name in ('ipon_discord_reminders','ipon_discord_pending')
    order by name='ipon_discord_reminders' desc limit 1;
  if hook is null or hook !~ '^https://discord[.]com/api/webhooks/[0-9]+/[A-Za-z0-9_-]+$' then return new; end if;

  with unpaid as (
    select d.uid,count(*) as tickets
    from ipon.draws d join ipon.members m on m.id=d.uid join auth.users u on u.id=m.id
    where m.g=new.team and d.saved is null
      and (lower(u.email)='lpdcabe@gmail.com' or exists(
        select from ipon.access_list a where a.email=lower(u.email)))
      and not exists(select from ipon.receipts r where r.team=new.team and r.payer=d.uid
        and r.status='pending' and r.items @> jsonb_build_array(jsonb_build_object('week',d.week)))
    group by d.uid
  )
  select coalesce(sum(tickets),0),array(select du.snowflake from unpaid p
    join ipon.discord_users du on du.uid=p.uid order by du.snowflake limit 80)
  into outstanding,ids from unpaid;
  if outstanding=0 then return new; end if;
  select coalesce(sum(d.amount),0) into total from ipon.draws d join ipon.members m on m.id=d.uid
    where m.g=new.team and d.saved is not null;
  select string_agg('<@'||id||'>',' ') into mentions from unnest(ids) id;
  insert into ipon.discord_events(group_code,event_key) values(new.team,event_id) on conflict do nothing;
  if not found then return new; end if;
  request:=net.http_post(url:=hook,headers:='{"Content-Type":"application/json"}'::jsonb,
    body:=jsonb_build_object('username','IPON','content',coalesce(mentions,''),
      'allowed_mentions',jsonb_build_object('parse','[]'::jsonb,'users',ids),
      'embeds',jsonb_build_array(jsonb_build_object(
        'title','🔔 Savings reminder','color',15105570,'url','https://ipon-system-seven.vercel.app',
        'description',format('A payment was recorded. Pending deposits across the group: **%s**. Check your tickets before the next deadline.',outstanding),
        'fields',jsonb_build_array(jsonb_build_object('name','Group savings','value','₱'||to_char(total,'FM999,999,999,999,990'))),
        'timestamp',now()))));
  update ipon.discord_events set request_id=request where group_code=new.team and event_key=event_id;
  return new;
exception when others then
  raise warning 'Payment reminder unavailable (%)',sqlstate;
  return new;
end $$;
revoke all on function ipon.payment_reminder() from public,anon,authenticated;
-- Manual approval updates the receipt before the tickets. Wait until both are final.
drop trigger if exists payment_reminder on ipon.receipts;
create constraint trigger payment_reminder after insert or update of status on ipon.receipts
  deferrable initially deferred for each row execute function ipon.payment_reminder();
commit;
select exists(select from pg_trigger where tgrelid='ipon.receipts'::regclass and tgname='payment_reminder') as reminder_installed,
  (select count(*) from ipon.discord_users d join ipon.members m on m.id=d.uid
    where m.g=ipon.discord_target()) as linked_members;
