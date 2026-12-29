-- Run after 014 and Discord setup. Includes the corrected replacement for 018.
begin;
create or replace view ipon.active_discord_members as
select m.id,m.g,coalesce(nullif(trim(regexp_replace(m.name,'[^[:alnum:] .-]','','g')),''),'Member') as label,
  du.snowflake
from ipon.members m join auth.users u on u.id=m.id
left join ipon.discord_users du on du.uid=m.id
where m.g=ipon.discord_target() and u.email_confirmed_at is not null
and (lower(u.email)='lpdcabe@gmail.com' or exists(select from ipon.access_list where email=lower(u.email)));
revoke all on ipon.active_discord_members from public,anon,authenticated;

create or replace function ipon.badge_list(person uuid)
returns table(code text,caption text,unlocked boolean)
language sql stable set search_path='' as $$
  with schedule as (
    select ipon.timeline(grp.*) dates from ipon.groups grp join ipon.members m on m.g=grp.code where m.id=person
  ), weeks as (
    select n, date_trunc('month',dates[n] at time zone 'Asia/Manila') mon,
      coalesce(d.saved<dates[n+1],false) timely
    from schedule cross join generate_series(1,52) n
    left join ipon.draws d on d.uid=person and d.week=n where dates[n] is not null
  ), ticket_history as (
    -- Include replaced draws and exclude tickets received only through a swap.
    select week,amount from ipon.draws where uid=person
    union select week,before_amount from ipon.rerolls where uid=person
    union select week,previous from ipon.free_draw_log where member_id=person
    union select week,case when sender=person then offered else requested end
      from ipon.swaps where person in (sender,recipient) and status='accepted'
    except select week,case when sender=person then requested else offered end
      from ipon.swaps where person in (sender,recipient) and status='accepted'
  ), actual_draws as (
    select amount from ticket_history
    union select after_amount from ipon.rerolls where uid=person
    union select replacement from ipon.free_draw_log where member_id=person
  ), payments as (
    select count(saved) paid,coalesce(sum(amount) filter(where saved is not null),0)
      +coalesce((select sum(amount) from ipon.extras where uid=person and voided is null),0) total,
      bool_or(saved between drawn and drawn+interval '10 minutes') fast,
      exists(select from actual_draws where amount=20) lucky,exists(select from actual_draws where amount=1040) big
    from ipon.draws where uid=person
  )
  select b.key,b.title,coalesce(b.won,false) from payments cross join lateral (values
    ('first','🌱 First Save',paid>=1),
    ('streak','🔥 On Fire',exists(select from (select n-row_number() over(order by n) as run from weeks where timely) r group by run having count(*)>=4)),
    ('speed','⚡ Speed Saver',fast),
    ('thousand','💰 First Thousand',total>=1000),
    ('five','💎 Five Thousand Club',total>=5000),
    ('month','👑 Perfect Month',exists(select from weeks group by mon having bool_and(timely))),
    ('team','🤝 Team Player',exists(select from ipon.swaps where person in (sender,recipient) and status='accepted')),
    ('lucky','🍀 Lucky Draw',lucky),
    ('big','🐋 Big Catch',big),
    ('all','🏆 IPON Champion',paid=52)
  ) b(key,title,won)
$$;

do $$ begin
  if to_regprocedure('ipon.before_community(text,text,integer)') is null then
    alter function public.ipon_action(text,text,integer) rename to before_community;
    alter function public.before_community(text,text,integer) set schema ipon;
    revoke all on function ipon.before_community(text,text,integer) from public,anon,authenticated;
  end if;
end $$;
create or replace function public.ipon_action(op text,entry text default null,ticket integer default null)
returns jsonb language plpgsql security definer set search_path='' as $$
declare result jsonb:=ipon.before_community(op,entry,ticket);
begin
  if result ? 'members' then
    result:=result||jsonb_build_object('badges',(select jsonb_agg(jsonb_build_array(caption,unlocked)) from ipon.badge_list(auth.uid())));
  end if;
  return result;
end $$;
revoke all on function public.ipon_action(text,text,integer) from public,anon;
grant execute on function public.ipon_action(text,text,integer) to authenticated;

create or replace function ipon.community_post(kind text,event_id text,card jsonb,mention text default null)
returns void language plpgsql set search_path='' as $$
declare team text:=ipon.discord_target(); hook text; req bigint;
begin
  select trim(decrypted_secret) into hook from vault.decrypted_secrets where name='ipon_discord_'||kind;
  if kind='weekly' then hook:=coalesce(hook,ipon.discord_hook('save')); end if;
  if kind='achievements' then hook:=coalesce(hook,ipon.discord_hook('milestone')); end if;
  if hook is null or hook !~ '^https://discord[.]com/api/webhooks/[0-9]+/[A-Za-z0-9_-]+$' then
    raise warning 'Missing Discord destination for %',kind;
    return;
  end if;
  insert into ipon.discord_events(group_code,event_key) values(team,event_id) on conflict do nothing;
  if not found then return; end if;
  req:=net.http_post(url:=hook,headers:='{"Content-Type":"application/json"}'::jsonb,
    body:=jsonb_build_object('username','IPON','content',coalesce('<@'||mention||'>',''),
    'allowed_mentions',jsonb_build_object('parse','[]'::jsonb,'users',array_remove(array[mention],null)),
    'embeds',jsonb_build_array(card||jsonb_build_object('timestamp',now(),'url','https://ipon-system-seven.vercel.app'))));
  update ipon.discord_events set request_id=req where group_code=team and event_key=event_id;
end $$;

create or replace function ipon.member_badges(person uuid) returns void
language plpgsql security definer set search_path='' as $$
declare member_row ipon.active_discord_members; titles text; keys text[]; req bigint; personal numeric; total numeric;
begin
  select * into member_row from ipon.active_discord_members where id=person;
  if not found then return; end if;
  perform pg_advisory_xact_lock(hashtext(person::text));
  select string_agg(caption,', '),array_agg('badge:'||person||':'||code order by code)
    into titles,keys from ipon.badge_list(person) where unlocked and not exists(
      select from ipon.discord_events where group_code=member_row.g and event_key='badge:'||person||':'||code);
  if keys is null then return; end if;
  select coalesce(sum(amount) filter(where uid=person),0),coalesce(sum(amount),0) into personal,total
    from (select uid,amount from ipon.draws where saved is not null
      union all select uid,amount from ipon.extras where voided is null) deposits
    join ipon.members m on m.id=deposits.uid where m.g=member_row.g;
  perform ipon.community_post('achievements',keys[1],jsonb_build_object('title','Achievement unlocked!','color',16763904,
    'description',format('**%s** earned **%s**!',member_row.label,titles),
    'fields',jsonb_build_array(jsonb_build_object('name','Personal savings','value','₱'||personal,'inline',true),
      jsonb_build_object('name','Group savings','value','₱'||total,'inline',true))),member_row.snowflake);
  select request_id into req from ipon.discord_events where group_code=member_row.g and event_key=keys[1];
  if found then
    insert into ipon.discord_events(group_code,event_key,request_id)
      select member_row.g,k,req from unnest(keys) k on conflict do nothing;
  end if;
end $$;

create or replace function ipon.badge_event() returns trigger language plpgsql security definer set search_path='' as $$
begin
  perform ipon.member_badges(new.uid);
  return new;
exception when others then raise warning 'Badge queue failed (%)',sqlstate; return new;
end $$;
drop trigger if exists badge_event on ipon.draws;
create constraint trigger badge_event after insert or update of saved,amount on ipon.draws
  deferrable initially deferred for each row execute function ipon.badge_event();

create or replace function ipon.swap_notice() returns trigger language plpgsql security definer set search_path='' as $$
declare a ipon.active_discord_members; b ipon.active_discord_members;
begin
  if new.status not in ('pending','accepted') then return new; end if;
  select * into a from ipon.active_discord_members where id=new.sender;
  select * into b from ipon.active_discord_members where id=new.recipient;
  if a.id is null or b.id is null then return new; end if;
  perform ipon.community_post('swaps','swap:'||new.id||':'||new.status,jsonb_build_object(
    'title',format('🔄 Week %s · Swap %s',new.week,case when new.status='pending' then 'requested' else 'approved' end),
    'color',10181046,'description',format('%s · ₱%s ↔ %s · ₱%s%s',a.label,new.offered,b.label,new.requested,
      case when new.status='pending' then chr(10)||'Open IPON to accept or decline.' else ' · Tickets exchanged' end)),
    case when new.status='pending' then b.snowflake else a.snowflake end);
  return new;
exception when others then raise warning 'Swap notice failed (%)',sqlstate; return new;
end $$;
drop trigger if exists swap_notice on ipon.swaps;
create trigger swap_notice after insert or update of status on ipon.swaps for each row execute function ipon.swap_notice();

create or replace function ipon.sunday_report() returns void language plpgsql security definer set search_path='' as $$
declare
  grp ipon.groups; dates timestamptz[]; wk int; roster int; paid int; collected bigint; outstanding bigint;
  lines text; saved_total numeric; goal int; progress numeric; blocks int;
begin
  select * into grp from ipon.groups where code=ipon.discord_target();
  if grp.starts is null or grp.raffle_paused then return; end if;
  dates:=ipon.timeline(grp);
  select max(i) into wk from generate_series(1,52) i where dates[i]<=now();
  if wk is null then return; end if;
  select count(*),count(d.saved),coalesce(sum(d.amount) filter(where d.saved is not null),0),
    coalesce(sum(d.amount) filter(where d.saved is null),0),
    string_agg(format('%s %s — %s',case when d.saved is not null then '✅' when d.amount is null then '⚪' else '⏳' end,
      m.label,coalesce('₱'||d.amount,'No draw')),chr(10) order by d.amount desc nulls last,m.label)
  into roster,paid,collected,outstanding,lines
  from ipon.active_discord_members m left join ipon.draws d on d.uid=m.id and d.week=wk;
  if roster=0 then return; end if;
  select coalesce(sum(amount),0) into saved_total from (
    select uid,amount from ipon.draws where saved is not null union all
    select uid,amount from ipon.extras where voided is null
  ) deposits join ipon.active_discord_members m on m.id=uid;
  goal:=27560*roster;
  progress:=round(100*saved_total/goal,2);
  blocks:=least(10,ceil(progress/10)::int);
  perform ipon.community_post('weekly','sunday-report:'||wk,jsonb_build_object(
    'title',format('📊 Week %s — Savings Report',wk),'color',3066993,
    'description',lines||chr(10)||chr(10)||format('**Collected** ₱%s',to_char(collected,'FM999,999,990'))
      ||chr(10)||format('**Paid** %s/%s members',paid,roster)
      ||chr(10)||format('**Outstanding** ₱%s',to_char(outstanding,'FM999,999,990'))
      ||chr(10)||format('**Group savings** ₱%s / ₱%s',to_char(saved_total,'FM999,999,990.00'),to_char(goal,'FM999,999,990'))
      ||chr(10)||repeat('🟩',blocks)||repeat('⬜',10-blocks)||' '||progress||'%'
      ||case when paid=roster then chr(10)||'🎉 Everyone has paid for this week!' else '' end));
end $$;
select cron.schedule('ipon-sunday-report','0 12 * * 0','select ipon.sunday_report()');

revoke all on function ipon.badge_list(uuid),ipon.member_badges(uuid),ipon.badge_event(),
  ipon.community_post(text,text,jsonb,text),ipon.swap_notice(),ipon.sunday_report() from public,anon,authenticated;
-- The original First Save announcement was posted manually before migration 018.
insert into ipon.discord_events(group_code,event_key)
select m.g,'badge:'||m.id||':first' from ipon.members m join auth.users u on u.id=m.id
where m.g='6E60BDD278D8' and lower(u.email)='lpdcabe@gmail.com'
  and exists(select from ipon.draws where uid=m.id and saved is not null)
on conflict do nothing;
do $$ declare person uuid;
begin
  for person in select id from ipon.active_discord_members loop
    perform ipon.member_badges(person);
  end loop;
end $$;
notify pgrst,'reload schema';
commit;
select exists(select from vault.decrypted_secrets where name='ipon_discord_swaps') as swap_hook_configured,
  (select count(*) from ipon.active_discord_members) as members;


