-- After 013 and Discord setup. Installation announces outstanding badges.
begin;
create or replace function ipon.member_badges(person uuid) returns void
language plpgsql security definer set search_path='' as $$
declare
  team text;
  dates timestamptz[];
  label text;
  discord_id text;
  hook text;
  paid int;
  streak int;
  personal numeric;
  total numeric;
  keys text[];
  badges text;
  request bigint;
begin
  select m.g,ipon.timeline(g.*),coalesce(nullif(trim(regexp_replace(m.name,'[^[:alnum:] .-]','','g')),''),'Member'),du.snowflake
    into team,dates,label,discord_id
    from ipon.members m join ipon.groups g on g.code=m.g join auth.users u on u.id=m.id
    left join ipon.discord_users du on du.uid=m.id
    where m.id=person and m.g=ipon.discord_target() and u.email_confirmed_at is not null
      and (lower(u.email)='lpdcabe@gmail.com' or exists(select from ipon.access_list where email=lower(u.email)));
  if team is null then return; end if;
  select count(*) into paid from ipon.draws where uid=person and saved is not null;
  select coalesce(max(n),0) into streak from (
    select count(*) n from (
      select week-row_number() over(order by week) as run_id from ipon.draws
      where uid=person and coalesce(set_aside,saved)<dates[week+1]
    ) weeks group by run_id
  ) runs;
  with earned(code,caption,unlocked) as (values
    ('first','⭐ First Save',paid>=1),('streak','🔥 Four-week streak',streak>=4),
    ('half','💎 Halfway',paid>=26),('all','🏆 All 52',paid=52)
  ), fresh as (
    insert into ipon.discord_events(group_code,event_key)
      select team,'badge:'||person||':'||code from earned where unlocked
      on conflict do nothing returning event_key
  )
  select array_agg(event_key),string_agg(caption,', ') into keys,badges
    from fresh join earned on event_key='badge:'||person||':'||code;
  if keys is null then return; end if;
  select trim(decrypted_secret) into hook from vault.decrypted_secrets
    where name in ('ipon_discord_achievements','ipon_discord_milestone')
    order by name='ipon_discord_achievements' desc limit 1;
  if hook is null or hook !~ '^https://discord[.]com/api/webhooks/[0-9]+/[A-Za-z0-9_-]+$' then
    raise exception 'Configure the achievements webhook in Vault.';
  end if;
  select coalesce(sum(amount) filter(where uid=person),0),coalesce(sum(amount),0) into personal,total
    from (select uid,amount from ipon.draws where saved is not null
          union all select uid,amount from ipon.extras where voided is null) deposits
    join ipon.members m on m.id=deposits.uid where m.g=team;
  request:=net.http_post(url:=hook,headers:='{"Content-Type":"application/json"}'::jsonb,
    body:=jsonb_build_object('username','IPON','content',coalesce('<@'||discord_id||'>',''),
      'allowed_mentions',jsonb_build_object('parse','[]'::jsonb,'users',array_remove(array[discord_id],null)),
      'embeds',jsonb_build_array(jsonb_build_object('title','Achievement unlocked!','color',16763904,
        'description',format('**%s** earned **%s**!',label,badges),'url','https://ipon-system-seven.vercel.app',
        'fields',jsonb_build_array(
          jsonb_build_object('name','Personal savings','value','₱'||to_char(personal,'FM999,999,999,990.00'),'inline',true),
          jsonb_build_object('name','Group savings','value','₱'||to_char(total,'FM999,999,999,990.00'),'inline',true)),
        'timestamp',now()))));
  update ipon.discord_events set request_id=request where group_code=team and event_key=any(keys);
end $$;

create or replace function ipon.badge_event() returns trigger
language plpgsql security definer set search_path='' as $$
begin
  perform ipon.member_badges(new.uid);
  return new;
exception when others then
  raise warning 'Achievement notification unavailable (%)',sqlstate;
  return new;
end $$;
revoke all on function ipon.member_badges(uuid),ipon.badge_event() from public,anon,authenticated;
drop trigger if exists badge_event on ipon.draws;
create constraint trigger badge_event after update of saved,set_aside on ipon.draws
  deferrable initially deferred for each row execute function ipon.badge_event();

-- First Save already posted manually to Discord (message 1587533664307384361).
insert into ipon.discord_events(group_code,event_key)
select m.g,'badge:'||m.id||':first' from ipon.members m join auth.users u on u.id=m.id
where m.g='6E60BDD278D8' and lower(u.email)='lpdcabe@gmail.com'
  and exists(select from ipon.draws where uid=m.id and saved is not null)
on conflict do nothing;
do $$
declare person uuid;
begin
  if ipon.discord_target() is null then raise exception 'Configure the Discord group in Vault.'; end if;
  for person in select id from ipon.members where g=ipon.discord_target() loop
    perform ipon.member_badges(person);
  end loop;
end $$;
commit;
select count(distinct request_id) as achievement_posts_queued
from ipon.discord_events where group_code=ipon.discord_target() and event_key like 'badge:%';
