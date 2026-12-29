-- IPON 007. Apply after 002. Compatible with optional 005 and 006.
begin;
alter table ipon.groups
  add column if not exists raffle_zone text not null default 'Asia/Manila',
  add column if not exists raffle_day int not null default 0,
  add column if not exists raffle_time time not null default '00:00',
  add column if not exists advance boolean not null default false,
  add column if not exists raffle_paused boolean not null default false,
  add column if not exists opens timestamptz[],
  add column if not exists revision integer not null default 0;

create table if not exists ipon.schedule_log (
  team text not null references ipon.groups(code) on delete cascade,
  revision int not null, actor uuid not null, changed timestamptz not null default now(),
  action text not null, settings jsonb not null, primary key(team,revision)
);
alter table ipon.schedule_log enable row level security;
revoke all on ipon.schedule_log from public,anon,authenticated;

-- The 53rd instant is the final deposit deadline.
create or replace function ipon.timeline(t ipon.groups) returns timestamptz[]
language sql stable set search_path='' as $$
  select case when t.starts is null then null else coalesce(t.opens,
    array(select ((t.starts+7*i)+t.raffle_time) at time zone t.raffle_zone
          from generate_series(0,52) i order by i)) end
$$;

create or replace function ipon.set_raffle(code_in text, data jsonb)
returns void language plpgsql security definer set search_path='' as $$
declare
  t ipon.groups;
  action_name text:=data->>'action';
  dates timestamptz[];
  opened int;
  fixed int;
  day0 date;
  anchor date;
  next_day date;
  local_now timestamp;
begin
  if not exists(select from ipon.members m join auth.users u on u.id=m.id
    where m.id=auth.uid() and m.g=code_in and lower(u.email)='lpdcabe@gmail.com'
      and u.email_confirmed_at is not null) then raise exception 'Admin access required.'; end if;
  select * into strict t from ipon.groups where code=code_in for update;
  if t.revision is distinct from (data->>'revision')::int then raise exception 'Schedule changed. Reopen settings.'; end if;
  if t.starts is null or (select count(*) from ipon.members where g=code_in)<2 then
    raise exception 'Invite a second member first.';
  end if;
  dates:=ipon.timeline(t);
  select least(52,count(*)) into opened from unnest(dates) x where x<=now();
  select greatest(opened,coalesce(max(d.week),0)) into fixed from ipon.draws d
    join ipon.members m on m.id=d.uid where m.g=code_in;
  if opened is distinct from (data->>'week')::int then raise exception 'Week changed. Refresh the schedule.'; end if;
  if action_name in ('pause','resume') then
    t.raffle_paused:=action_name='pause';
  elsif action_name in ('start','unlock') then
    if t.raffle_paused or opened>=52 or (action_name='start')<>(opened=0) then
      raise exception 'This week cannot be unlocked.'; end if;
    dates[opened+1]:=now();
    if opened=0 then
      t.starts:=(now() at time zone t.raffle_zone)::date;
      anchor:=t.starts;
      fixed:=1;
    end if;
  elsif action_name='edit' then
    if fixed>=52 then raise exception 'No upcoming draws remain.'; end if;
    t.raffle_zone:=data->>'zone';
    t.raffle_day:=(data->>'day')::int;
    t.raffle_time:=(data->>'time')::time;
    t.advance:=(data->>'advance')::boolean;
    if t.raffle_zone is null or t.raffle_zone not in ('Asia/Manila','Asia/Ho_Chi_Minh','Asia/Tokyo','UTC')
      or coalesce(t.raffle_day,-1) not between 0 and 6 or t.raffle_time is null
      or coalesce(data->>'time','') !~ '^([01][0-9]|2[0-3]):[0-5][0-9]$' or t.advance is null then
      raise exception 'Invalid raffle settings.'; end if;
    local_now:=now() at time zone t.raffle_zone;
    if fixed=0 then
      day0:=(data->>'start')::date;
      if day0 is null or not isfinite(day0) or day0+t.raffle_time<=local_now then
        raise exception 'Choose a future date and time or select Start now.'; end if;
      t.starts:=day0;
      dates[1]:=(day0+t.raffle_time) at time zone t.raffle_zone;
      anchor:=day0;
      fixed:=1;
    elsif t.raffle_day is distinct from (select raffle_day from ipon.groups where code=code_in)
       or t.raffle_time is distinct from (select raffle_time from ipon.groups where code=code_in)
       or t.raffle_zone is distinct from (select raffle_zone from ipon.groups where code=code_in) then
      anchor:=greatest((dates[fixed] at time zone t.raffle_zone)::date,
        local_now::date-case when local_now::time<t.raffle_time then 1 else 0 end);
    end if;
  else raise exception 'Unknown schedule action.';
  end if;
  if anchor is not null then
    next_day:=anchor+1+((t.raffle_day-extract(dow from anchor)::int+6)%7);
    for i in fixed+1..53 loop
      dates[i]:=((next_day+7*(i-fixed-1))+t.raffle_time) at time zone t.raffle_zone;
    end loop;
  end if;
  update ipon.groups set starts=t.starts,raffle_day=t.raffle_day,raffle_zone=t.raffle_zone,
    raffle_time=t.raffle_time,advance=t.advance,raffle_paused=t.raffle_paused,
    opens=dates,revision=t.revision+1 where code=code_in;
  insert into ipon.schedule_log(team,revision,actor,action,settings) values
    (code_in,t.revision+1,auth.uid(),action_name,jsonb_build_object(
      'start',t.starts,'day',t.raffle_day,'time',t.raffle_time,'zone',t.raffle_zone,
      'advance',t.advance,'paused',t.raffle_paused,'next',dates[opened+1]));
end $$;
revoke all on function ipon.timeline(ipon.groups),ipon.set_raffle(text,jsonb) from public,anon,authenticated;
create or replace function ipon.ipon_action(op text, entry text default null, ticket integer default null)
returns jsonb language plpgsql security definer set search_path='' as $$
declare
  who uuid := auth.uid();
  me ipon.members;
  team ipon.groups;
  today date := (now() at time zone 'Asia/Manila')::date;
  active_week int := 0;
  next_week int;
  roster jsonb;
  dates timestamptz[];
  available int;
  activity jsonb;
begin
  if who is null then raise exception 'Sign in first.'; end if;
  insert into ipon.members(id,name)
    select id,coalesce(nullif(left(trim(raw_user_meta_data->>'name'),30),''),'Saver')
    from auth.users where id=who on conflict do nothing;
  select * into strict me from ipon.members where id=who for update;
  if op in ('create','join') then
    if me.g is not null then raise exception 'Already in a group.'; end if;
    if op='create' then
      if coalesce(length(trim(entry)),0) not between 1 and 60 then raise exception 'Enter a group name.'; end if;
      insert into ipon.groups(title) values(trim(entry)) returning * into team;
    else
      select * into team from ipon.groups where code=upper(trim(entry)) for update;
      if not found then raise exception 'Unknown invite code.'; end if;
      if now()>=(ipon.timeline(team))[53] then raise exception 'Challenge has ended.'; end if;
      if team.starts is null and exists(select from ipon.members where g=team.code) then
        update ipon.groups set starts=today+((7-extract(dow from today)::int)%7) where code=team.code;
      end if;
    end if;
    update ipon.members set g=team.code where id=who returning * into me;
  end if;
  if me.g is null then return jsonb_build_object('u',me); end if;
  if op='schedule' then perform ipon.set_raffle(me.g,entry::jsonb); end if;
  if op='draw' then perform 1 from ipon.groups where code=me.g for update; end if;
  select * into team from ipon.groups where code=me.g;
  dates:=ipon.timeline(team);
  select least(52,count(*)) into active_week from unnest(dates) x where x<=now();
  available:=case when team.raffle_paused then 0
    when team.advance and active_week>0 then least(52,active_week+1) else active_week end;
  if op='draw' and team.raffle_paused then raise exception 'Raffle paused.'; end if;
  if exists(select from auth.users where id=who and lower(email)='lpdcabe@gmail.com' and email_confirmed_at is not null) then
    select coalesce(jsonb_agg(x order by x.revision desc),'[]'::jsonb) into activity from
      (select l.revision,l.changed,l.action,l.settings from ipon.schedule_log l
       where l.team=me.g order by l.revision desc limit 25) x;
  end if;
  if op='draw' then
    select count(*)+1 into next_week from ipon.draws where uid=who;
    if ticket is distinct from next_week or next_week>available then
      raise exception 'Draw unavailable. Refresh your tickets.';
    end if;
    insert into ipon.draws(uid,week,amount)
      select who,ticket,n*20 from generate_series(1,52) n
      where not exists(select from ipon.draws where uid=who and amount=n*20)
      order by random() limit 1;
  elsif op='save' then
    update ipon.draws set saved=now() where uid=who and week=ticket and saved is null;
  end if;
  select jsonb_agg(jsonb_build_object('id',m.id,'name',m.name,'draws',
    coalesce((select jsonb_agg(to_jsonb(d)-'uid' order by d.week) from ipon.draws d where d.uid=m.id),'[]'::jsonb))
    order by m.name,m.id) into roster from ipon.members m where m.g=me.g;
  return jsonb_build_object('u',me,'g',to_jsonb(team)||jsonb_build_object('opens',dates),'week',active_week,'available',available,'activity',activity,'members',roster);
end $$;
-- Check every five minutes. Existing per-week event keys prevent repeat delivery.
create or replace function ipon.scheduled_reminders(at_time timestamptz default now())
returns void language plpgsql security definer set search_path='' as $$
declare
  t ipon.groups;
  dates timestamptz[];
  w int;
  total bigint;
  pending bigint;
  local_time timestamp;
  reminder_time timestamp;
begin
  select * into t from ipon.groups where code=ipon.discord_target();
  if t.starts is null or t.raffle_paused then return; end if;
  dates:=ipon.timeline(t);
  select count(*) into w from unnest(dates) x where x<=at_time;
  if w not between 1 and 52 then return; end if;
  local_time:=at_time at time zone t.raffle_zone;
  select coalesce(sum(d.amount) filter(where d.saved is not null),0),count(*) filter(where d.saved is null)
    into total,pending from ipon.draws d join ipon.members m on m.id=d.uid where m.g=t.code;
  reminder_time:=greatest(dates[w] at time zone t.raffle_zone,
    (dates[w] at time zone t.raffle_zone)::date+time '09:00');
  if local_time>=reminder_time and local_time<reminder_time+interval '1 hour'
    and exists(select from ipon.members m where m.g=t.code and not exists(
      select from ipon.draws d where d.uid=m.id and d.week=w)) then
    perform ipon.discord_card(t.code,'sunday:'||w,'Week '||w||' | Raffle open',
      'Your draw is ready. Open IPON to pick a ticket!',5793266,total);
  end if;
  reminder_time:=(dates[w+1] at time zone t.raffle_zone)::date-2+time '09:00';
  if pending>0 and local_time>=reminder_time and local_time<reminder_time+interval '1 hour' then
    perform ipon.discord_card(t.code,'pending:'||local_time::date,'Savings reminder',
      format('Pending deposits across the group: **%s**. Check your tickets before the next deadline.',pending),15105570,total);
  end if;
end $$;
revoke all on function ipon.scheduled_reminders(timestamptz) from public,anon,authenticated;
do $$
begin
  if to_regprocedure('ipon.discord_target()') is not null and to_regnamespace('cron') is not null then
    perform cron.schedule('ipon-discord-reminders','*/5 * * * *','select ipon.scheduled_reminders()');
  end if;
end $$;
notify pgrst,'reload schema';
commit;
