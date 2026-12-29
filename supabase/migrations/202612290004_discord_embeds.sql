-- Standalone upgrade after 001 and 002. Replaces the optional 003 trigger.
begin;
create extension if not exists pg_net;
create extension if not exists supabase_vault;
create extension if not exists pg_cron;

create table if not exists ipon.discord_events (
  group_code text not null references ipon.groups(code) on delete cascade,
  event_key text not null,
  request_id bigint,
  queued_at timestamptz not null default now(),
  primary key(group_code,event_key)
);
alter table ipon.discord_events enable row level security;
revoke all on ipon.discord_events from public,anon,authenticated;

create or replace function ipon.discord_target() returns text
language sql stable security definer set search_path='' as $$
  select upper(trim(decrypted_secret)) from vault.decrypted_secrets
  where name='ipon_discord_group_code'
$$;

create or replace function ipon.discord_hook(kind text) returns text
language sql stable security definer set search_path='' as $$
  select trim(s.decrypted_secret)
  from unnest(array[
    'ipon_discord_'||kind,
    case when kind in ('sunday','pending') then 'ipon_discord_reminders'
         when kind in ('milestone','complete') then 'ipon_discord_achievements' end,
    'ipon_discord_webhook'
  ]) with ordinality as pref(secret_name,priority)
  join vault.decrypted_secrets s on s.name=pref.secret_name
  order by pref.priority limit 1
$$;
revoke all on function ipon.discord_hook(text) from public,anon,authenticated;

create or replace function ipon.discord_card(
  team text, event_id text, heading text, message text, color_value int,
  total bigint, personal bigint default null
) returns void language plpgsql security definer set search_path='' as $$
declare
  hook text;
  request bigint;
  fields jsonb := '[]';
begin
  if team is null or team is distinct from ipon.discord_target() then return; end if;
  hook:=ipon.discord_hook(split_part(event_id,':',1));
  if hook is null or hook !~ '^https://discord[.]com/api/webhooks/[0-9]+/[A-Za-z0-9_-]+$' then return; end if;

  insert into ipon.discord_events(group_code,event_key) values(team,event_id)
    on conflict do nothing;
  if not found then return; end if;
  if personal is not null then
    fields:=jsonb_build_array(jsonb_build_object('name','Individual savings',
      'value','₱'||to_char(personal,'FM99,990'),'inline',true));
  end if;
  fields:=fields||jsonb_build_array(jsonb_build_object('name','Group savings',
    'value','₱'||to_char(total,'FM999,999,999,999,990'),'inline',true));

  request:=net.http_post(url:=hook, headers:='{"Content-Type":"application/json"}'::jsonb,
    body:=jsonb_build_object('username','IPON','allowed_mentions','{"parse":[]}'::jsonb,
      'embeds',jsonb_build_array(jsonb_build_object(
        'title',heading,'description',message,'color',color_value,'fields',fields,
        'url','https://ipon-system-seven.vercel.app',
        'footer',jsonb_build_object('text','IPON • 52-week savings challenge'),
        'timestamp',now()))));
  update ipon.discord_events set request_id=request where group_code=team and event_key=event_id;
end $$;

create or replace function ipon.notify_discord()
returns trigger language plpgsql security definer set search_path='' as $$
declare
  team text;
  person text;
  personal bigint;
  total bigint;
  threshold bigint;
  event_id text:=new.uid::text||':'||new.week;
  description text;
begin
  if tg_op='UPDATE' and (old.saved is not null or new.saved is null) then return new; end if;
  select m.g,regexp_replace(m.name,'[^[:alnum:] -]','','g') into team,person
    from ipon.members m where m.id=new.uid;
  if team is null or team is distinct from ipon.discord_target() then return new; end if;
  person:=coalesce(nullif(trim(person),''),'A member');
  -- Serialize group totals for concurrent confirmations.
  perform 1 from ipon.groups where code=team for update;
  select coalesce(sum(d.amount),0),coalesce(sum(d.amount) filter(where d.uid=new.uid),0)
    into total,personal from ipon.draws d join ipon.members m on m.id=d.uid
    where m.g=team and d.saved is not null;
  description:=format('**%s** %s **₱%s**.',person,
    case when tg_op='INSERT' then 'drew' else 'saved' end,to_char(new.amount,'FM9,990'));
  if tg_op='INSERT' then
    perform ipon.discord_card(team,'draw:'||event_id,'🎰 Week '||new.week||' • Raffle result',
      description,10181046,total,personal);
  else
    perform ipon.discord_card(team,'save:'||event_id,'✅ Week '||new.week||' • Savings confirmed',
      description,3066993,total,personal);
    threshold:=total/10000*10000;
    if total-new.amount<threshold then
      perform ipon.discord_card(team,'milestone:'||threshold,'🏆 Group milestone',
        'Together you reached **₱'||to_char(threshold,'FM999,999,999,999,990')||'**!',16763904,total);
    end if;
    if total=(select count(*)*27560 from ipon.members where g=team) and
       not exists(select from ipon.members m where m.g=team and
         (select count(*) from ipon.draws d where d.uid=m.id and d.saved is not null)<>52) then
      perform ipon.discord_card(team,'complete','🎉 Challenge complete',
        'Every member confirmed all **52 weeks** of savings!',15844367,total);
    end if;
  end if;
  return new;
exception when others then
  raise warning 'IPON notification queue failed (%)',sqlstate;
  return new;
end $$;

create or replace function ipon.discord_reminders(
  today date default (now() at time zone 'Asia/Manila')::date
) returns void language plpgsql security definer set search_path='' as $$
declare
  team text:=ipon.discord_target();
  first_day date;
  week_no int;
  total bigint;
  pending bigint;
  waiting bigint;
begin
  select starts into first_day from ipon.groups where code=team;
  if first_day is null or today<first_day then return; end if;
  week_no:=1+(today-first_day)/7;
  select coalesce(sum(d.amount) filter(where d.saved is not null),0),
    count(*) filter(where d.saved is null) into total,pending
    from ipon.draws d join ipon.members m on m.id=d.uid where m.g=team;
  if extract(dow from today)=0 and week_no<=52 then
    select count(*) into waiting from ipon.members m where m.g=team and not exists(
      select from ipon.draws d where d.uid=m.id and d.week=week_no);
    if waiting>0 then
      perform ipon.discord_card(team,'sunday:'||week_no,'🎟️ Week '||week_no||' • Sunday raffle',
        'Your weekly draw is ready. Open IPON to pick a ticket!',5793266,total);
    end if;
  elsif extract(dow from today)=5 and pending>0 and week_no<=52 then
    perform ipon.discord_card(team,'pending:'||today::text,'⏰ Friday savings reminder',
      format('Pending deposits across the group: **%s**. Check your tickets and confirm any savings you have set aside.',pending),
      15105570,total);
  end if;
end $$;

revoke all on function ipon.discord_target(),ipon.discord_card(text,text,text,text,int,bigint,bigint),
  ipon.notify_discord(),ipon.discord_reminders(date) from public,anon,authenticated;
drop trigger if exists discord_activity on ipon.draws;
create trigger discord_activity after insert or update of saved on ipon.draws
  for each row execute function ipon.notify_discord();

-- 01:00 UTC is 09:00 Manila.
select cron.schedule('ipon-discord-reminders','0 1 * * 0,5','select ipon.discord_reminders()');
commit;

-- Configuration check only. No messages are sent and no secrets are displayed.
select kind as notification,
  exists(select from ipon.groups where code=ipon.discord_target()) as group_found,
  coalesce(ipon.discord_hook(kind) ~ '^https://discord[.]com/api/webhooks/[0-9]+/[A-Za-z0-9_-]+$',false) as webhook_format_ok
from unnest(array['draw','save','sunday','pending','milestone','complete']) as events(kind);
