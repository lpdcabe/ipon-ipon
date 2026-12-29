-- IPON receipt recovery for existing installations after 002.
-- One transaction. No redraws, payment changes or historical Discord posts.
begin;
do $repair$
begin
  if to_regclass('ipon.extras') is null and to_regprocedure('ipon.before_swaps(text,text,integer)') is not null then
    execute $install$
alter function public.ipon_action(text,text,integer) rename to ipon_restore_temp;
alter table ipon.groups add column if not exists departure date;
create table if not exists ipon.extras (
  id uuid primary key,
  uid uuid not null references ipon.members(id),
  amount numeric(12,2) not null check(amount>0 and amount<=1000000),
  saved timestamptz not null default now(),
  voided timestamptz
);
create table if not exists ipon.corrections (
  id bigint generated always as identity primary key,
  actor uuid not null, member_id uuid not null, team text not null,
  corrected timestamptz not null default now(),
  original jsonb not null, reason text not null check(length(reason) between 1 and 200)
);
create table if not exists ipon.discord_users (
  uid uuid primary key references ipon.members(id) on delete cascade,
  snowflake text unique not null check(snowflake ~ '^[0-9]{17,20}$')
);
alter table ipon.extras enable row level security;
alter table ipon.corrections enable row level security;
alter table ipon.discord_users enable row level security;
revoke all on ipon.extras,ipon.corrections,ipon.discord_users from public,anon,authenticated;

do $$
begin
  if to_regprocedure('ipon.authorized_action(text,text,integer)') is null then
    alter function public.ipon_action(text,text,integer) rename to authorized_action;
    alter function public.authorized_action(text,text,integer) set schema ipon;
    revoke all on function ipon.authorized_action(text,text,integer) from public,anon,authenticated;
  end if;
end $$;

create or replace function public.ipon_action(op text, entry text default null, ticket integer default null)
returns jsonb language plpgsql security definer set search_path='' as $$
declare
  who uuid:=auth.uid();
  result jsonb;
  team text;
  owner boolean;
  payload jsonb;
  target uuid;
  previous jsonb;
  reason text;
  address text;
  special boolean:=op in ('extra','correct','departure','discord','pause','restore');
begin
  -- The original function checks auth, confirmed email and the access list, and locks the caller.
  result:=ipon.authorized_action(case when special then 'state' else op end,entry,ticket);
  team:=result#>>'{g,code}';
  owner:=result ? 'adminEmails';
  if special then
    if team is null then raise exception 'Join a group first.'; end if;
    if op<>'extra' and not owner then raise exception 'Admin access required.'; end if;
    payload:=entry::jsonb;
    if op='extra' then
      if coalesce(payload->>'amount','') !~ '^[0-9]{1,7}([.][0-9]{1,2})?$' then
        raise exception 'Use a peso amount with up to two decimals.';
      end if;
      if (payload->>'amount')::numeric not between 0.01 and 1000000 then
        raise exception 'Amount must be between PHP 0.01 and 1,000,000.';
      end if;
      insert into ipon.extras(id,uid,amount) values((payload->>'id')::uuid,who,(payload->>'amount')::numeric)
        on conflict(id) do nothing;
    elsif op='departure' then
      update ipon.groups set departure=nullif(payload->>'date','')::date where code=team;
    else
      target:=(payload->>'uid')::uuid;
      if not exists(select from ipon.members where id=target and g=team) then
        raise exception 'Select a member of your group.';
      end if;
      if op in ('pause','restore') then
        if who=target then raise exception 'Cannot pause the admin.'; end if;
        select lower(email) into strict address from auth.users where id=target;
        perform ipon.authorized_action(case when op='pause' then 'remove' else 'allow' end,address,null);
      elsif op='discord' then
        if coalesce(payload->>'discord','')='' then
          delete from ipon.discord_users where uid=target;
        else
          if (payload->>'discord') !~ '^[0-9]{17,20}$' then raise exception 'Enter a numeric Discord user ID.'; end if;
          insert into ipon.discord_users values(target,payload->>'discord')
            on conflict(uid) do update set snowflake=excluded.snowflake;
        end if;
      elsif op='correct' then
        reason:=trim(payload->>'reason');
        if coalesce(length(reason),0) not between 1 and 200 then raise exception 'Enter a correction reason.'; end if;
        if payload ? 'extra' then
          select to_jsonb(e) into previous from ipon.extras e
            where e.id=(payload->>'extra')::uuid and e.uid=target and e.voided is null for update;
          if previous is not null then update ipon.extras set voided=now() where id=(previous->>'id')::uuid; end if;
        else
          select to_jsonb(d) into previous from ipon.draws d
            where d.uid=target and d.week=ticket and d.saved=(payload->>'saved')::timestamptz for update;
          if previous is not null then update ipon.draws set saved=null where uid=target and week=ticket; end if;
        end if;
        if previous is null then raise exception 'Deposit changed. Refresh and try again.'; end if;
        insert into ipon.corrections(actor,member_id,team,original,reason) values(who,target,team,previous,reason);
      end if;
    end if;
    result:=ipon.authorized_action('state',null,null);
  end if;
  if team is null then return result; end if;
  result:=result||jsonb_build_object('features',5,'extras',coalesce((
    select jsonb_agg(to_jsonb(e)-'voided' order by e.saved desc)
    from ipon.extras e join ipon.members m on m.id=e.uid where m.g=team and e.voided is null),'[]'::jsonb));
  if owner then
    result:=result||jsonb_build_object('directory',(
      select jsonb_object_agg(m.id,jsonb_build_object('email',u.email,'discord',d.snowflake,
        'active',m.id=who or exists(select from ipon.access_list a where a.email=lower(u.email))))
      from ipon.members m join auth.users u on u.id=m.id left join ipon.discord_users d on d.uid=m.id where m.g=team),
      'corrections',coalesce((select jsonb_agg(to_jsonb(c) order by c.id desc) from ipon.corrections c where c.team=(result#>>'{g,code}')),'[]'::jsonb));
  end if;
  return result;
exception when unique_violation then raise exception 'This ID is already linked.';
end $$;
revoke all on function public.ipon_action(text,text,integer) from public,anon;
grant execute on function public.ipon_action(text,text,integer) to authenticated;
create or replace function ipon.discord_card(
  team text, event_id text, heading text, message text, color_value int,
  total bigint, personal bigint default null
) returns void language plpgsql security definer set search_path='' as $$
declare
  hook text;
  request bigint;
  ids text[];
  mentions text;
  permission jsonb:='{"parse":[]}';
  fields jsonb := '[]';
begin
  if team is null or team is distinct from ipon.discord_target() then return; end if;
  hook:=ipon.discord_hook(split_part(event_id,':',1));
  if hook is null or hook !~ '^https://discord[.]com/api/webhooks/[0-9]+/[A-Za-z0-9_-]+$' then return; end if;

  insert into ipon.discord_events(group_code,event_key) values(team,event_id)
    on conflict do nothing;
  if not found then return; end if;
  if personal is not null then
    fields:=jsonb_build_array(jsonb_build_object('name','Individual raffle savings',
      'value','₱'||to_char(personal,'FM99,990'),'inline',true));
  end if;
  fields:=fields||jsonb_build_array(jsonb_build_object('name','Group raffle savings',
    'value','₱'||to_char(total,'FM999,999,999,999,990'),'inline',true));

  if split_part(event_id,':',1)='pending' then
    select array_agg(item),string_agg('<@'||item||'>',' ') into ids,mentions
    from (
      select du.snowflake as item from ipon.discord_users du
      join ipon.members m on m.id=du.uid join auth.users u on u.id=m.id
      where m.g=team and (lower(u.email)='lpdcabe@gmail.com' or exists(
        select from ipon.access_list a where a.email=lower(u.email)))
        and exists(select from ipon.draws d where d.uid=m.id and d.saved is null)
      order by du.snowflake limit 80
    ) eligible;
    if ids is not null then permission:=permission||jsonb_build_object('users',ids); end if;
  end if;
  request:=net.http_post(url:=hook, headers:='{"Content-Type":"application/json"}'::jsonb,
    body:=jsonb_build_object('username','IPON','allowed_mentions',permission,'content',coalesce(mentions,''),
      'embeds',jsonb_build_array(jsonb_build_object(
        'title',heading,'description',message,'color',color_value,'fields',fields,
        'url','https://ipon-system-seven.vercel.app',
        'footer',jsonb_build_object('text','IPON • 52-week savings challenge'),
        'timestamp',now()))));
  update ipon.discord_events set request_id=request where group_code=team and event_key=event_id;
end $$;

revoke all on function ipon.discord_card(text,text,text,text,int,bigint,bigint) from public,anon,authenticated;
notify pgrst, 'reload schema';
drop function ipon.before_swaps(text,text,integer);
alter function public.ipon_action(text,text,integer) rename to before_swaps;
alter function public.before_swaps(text,text,integer) set schema ipon;
revoke all on function ipon.before_swaps(text,text,integer) from public,anon,authenticated;
alter function public.ipon_restore_temp(text,text,integer) rename to ipon_action;
$install$;
  end if;
end $repair$;
do $repair$
begin
  if to_regclass('ipon.extras') is null then
    execute $install$
alter table ipon.groups add column if not exists departure date;
create table if not exists ipon.extras (
  id uuid primary key,
  uid uuid not null references ipon.members(id),
  amount numeric(12,2) not null check(amount>0 and amount<=1000000),
  saved timestamptz not null default now(),
  voided timestamptz
);
create table if not exists ipon.corrections (
  id bigint generated always as identity primary key,
  actor uuid not null, member_id uuid not null, team text not null,
  corrected timestamptz not null default now(),
  original jsonb not null, reason text not null check(length(reason) between 1 and 200)
);
create table if not exists ipon.discord_users (
  uid uuid primary key references ipon.members(id) on delete cascade,
  snowflake text unique not null check(snowflake ~ '^[0-9]{17,20}$')
);
alter table ipon.extras enable row level security;
alter table ipon.corrections enable row level security;
alter table ipon.discord_users enable row level security;
revoke all on ipon.extras,ipon.corrections,ipon.discord_users from public,anon,authenticated;

do $$
begin
  if to_regprocedure('ipon.authorized_action(text,text,integer)') is null then
    alter function public.ipon_action(text,text,integer) rename to authorized_action;
    alter function public.authorized_action(text,text,integer) set schema ipon;
    revoke all on function ipon.authorized_action(text,text,integer) from public,anon,authenticated;
  end if;
end $$;

create or replace function public.ipon_action(op text, entry text default null, ticket integer default null)
returns jsonb language plpgsql security definer set search_path='' as $$
declare
  who uuid:=auth.uid();
  result jsonb;
  team text;
  owner boolean;
  payload jsonb;
  target uuid;
  previous jsonb;
  reason text;
  address text;
  special boolean:=op in ('extra','correct','departure','discord','pause','restore');
begin
  -- The original function checks auth, confirmed email and the access list, and locks the caller.
  result:=ipon.authorized_action(case when special then 'state' else op end,entry,ticket);
  team:=result#>>'{g,code}';
  owner:=result ? 'adminEmails';
  if special then
    if team is null then raise exception 'Join a group first.'; end if;
    if op<>'extra' and not owner then raise exception 'Admin access required.'; end if;
    payload:=entry::jsonb;
    if op='extra' then
      if coalesce(payload->>'amount','') !~ '^[0-9]{1,7}([.][0-9]{1,2})?$' then
        raise exception 'Use a peso amount with up to two decimals.';
      end if;
      if (payload->>'amount')::numeric not between 0.01 and 1000000 then
        raise exception 'Amount must be between PHP 0.01 and 1,000,000.';
      end if;
      insert into ipon.extras(id,uid,amount) values((payload->>'id')::uuid,who,(payload->>'amount')::numeric)
        on conflict(id) do nothing;
    elsif op='departure' then
      update ipon.groups set departure=nullif(payload->>'date','')::date where code=team;
    else
      target:=(payload->>'uid')::uuid;
      if not exists(select from ipon.members where id=target and g=team) then
        raise exception 'Select a member of your group.';
      end if;
      if op in ('pause','restore') then
        if who=target then raise exception 'Cannot pause the admin.'; end if;
        select lower(email) into strict address from auth.users where id=target;
        perform ipon.authorized_action(case when op='pause' then 'remove' else 'allow' end,address,null);
      elsif op='discord' then
        if coalesce(payload->>'discord','')='' then
          delete from ipon.discord_users where uid=target;
        else
          if (payload->>'discord') !~ '^[0-9]{17,20}$' then raise exception 'Enter a numeric Discord user ID.'; end if;
          insert into ipon.discord_users values(target,payload->>'discord')
            on conflict(uid) do update set snowflake=excluded.snowflake;
        end if;
      elsif op='correct' then
        reason:=trim(payload->>'reason');
        if coalesce(length(reason),0) not between 1 and 200 then raise exception 'Enter a correction reason.'; end if;
        if payload ? 'extra' then
          select to_jsonb(e) into previous from ipon.extras e
            where e.id=(payload->>'extra')::uuid and e.uid=target and e.voided is null for update;
          if previous is not null then update ipon.extras set voided=now() where id=(previous->>'id')::uuid; end if;
        else
          select to_jsonb(d) into previous from ipon.draws d
            where d.uid=target and d.week=ticket and d.saved=(payload->>'saved')::timestamptz for update;
          if previous is not null then update ipon.draws set saved=null where uid=target and week=ticket; end if;
        end if;
        if previous is null then raise exception 'Deposit changed. Refresh and try again.'; end if;
        insert into ipon.corrections(actor,member_id,team,original,reason) values(who,target,team,previous,reason);
      end if;
    end if;
    result:=ipon.authorized_action('state',null,null);
  end if;
  if team is null then return result; end if;
  result:=result||jsonb_build_object('features',5,'extras',coalesce((
    select jsonb_agg(to_jsonb(e)-'voided' order by e.saved desc)
    from ipon.extras e join ipon.members m on m.id=e.uid where m.g=team and e.voided is null),'[]'::jsonb));
  if owner then
    result:=result||jsonb_build_object('directory',(
      select jsonb_object_agg(m.id,jsonb_build_object('email',u.email,'discord',d.snowflake,
        'active',m.id=who or exists(select from ipon.access_list a where a.email=lower(u.email))))
      from ipon.members m join auth.users u on u.id=m.id left join ipon.discord_users d on d.uid=m.id where m.g=team),
      'corrections',coalesce((select jsonb_agg(to_jsonb(c) order by c.id desc) from ipon.corrections c where c.team=(result#>>'{g,code}')),'[]'::jsonb));
  end if;
  return result;
exception when unique_violation then raise exception 'This ID is already linked.';
end $$;
revoke all on function public.ipon_action(text,text,integer) from public,anon;
grant execute on function public.ipon_action(text,text,integer) to authenticated;
create or replace function ipon.discord_card(
  team text, event_id text, heading text, message text, color_value int,
  total bigint, personal bigint default null
) returns void language plpgsql security definer set search_path='' as $$
declare
  hook text;
  request bigint;
  ids text[];
  mentions text;
  permission jsonb:='{"parse":[]}';
  fields jsonb := '[]';
begin
  if team is null or team is distinct from ipon.discord_target() then return; end if;
  hook:=ipon.discord_hook(split_part(event_id,':',1));
  if hook is null or hook !~ '^https://discord[.]com/api/webhooks/[0-9]+/[A-Za-z0-9_-]+$' then return; end if;

  insert into ipon.discord_events(group_code,event_key) values(team,event_id)
    on conflict do nothing;
  if not found then return; end if;
  if personal is not null then
    fields:=jsonb_build_array(jsonb_build_object('name','Individual raffle savings',
      'value','₱'||to_char(personal,'FM99,990'),'inline',true));
  end if;
  fields:=fields||jsonb_build_array(jsonb_build_object('name','Group raffle savings',
    'value','₱'||to_char(total,'FM999,999,999,999,990'),'inline',true));

  if split_part(event_id,':',1)='pending' then
    select array_agg(item),string_agg('<@'||item||'>',' ') into ids,mentions
    from (
      select du.snowflake as item from ipon.discord_users du
      join ipon.members m on m.id=du.uid join auth.users u on u.id=m.id
      where m.g=team and (lower(u.email)='lpdcabe@gmail.com' or exists(
        select from ipon.access_list a where a.email=lower(u.email)))
        and exists(select from ipon.draws d where d.uid=m.id and d.saved is null)
      order by du.snowflake limit 80
    ) eligible;
    if ids is not null then permission:=permission||jsonb_build_object('users',ids); end if;
  end if;
  request:=net.http_post(url:=hook, headers:='{"Content-Type":"application/json"}'::jsonb,
    body:=jsonb_build_object('username','IPON','allowed_mentions',permission,'content',coalesce(mentions,''),
      'embeds',jsonb_build_array(jsonb_build_object(
        'title',heading,'description',message,'color',color_value,'fields',fields,
        'url','https://ipon-system-seven.vercel.app',
        'footer',jsonb_build_object('text','IPON • 52-week savings challenge'),
        'timestamp',now()))));
  update ipon.discord_events set request_id=request where group_code=team and event_key=event_id;
end $$;

revoke all on function ipon.discord_card(text,text,text,text,int,bigint,bigint) from public,anon,authenticated;
notify pgrst, 'reload schema';
$install$;
  end if;
end $repair$;
do $repair$
begin
  if to_regclass('ipon.swaps') is null then
    execute $install$
create table if not exists ipon.rerolls (
  id uuid primary key default gen_random_uuid(),
  uid uuid not null references ipon.members(id) on delete cascade,
  week integer not null, before_amount integer not null, after_amount integer not null,
  used_at timestamptz not null default now()
);
create table if not exists ipon.swaps (
  id uuid primary key default gen_random_uuid(),
  sender uuid not null references ipon.members(id) on delete cascade,
  recipient uuid not null references ipon.members(id) on delete cascade,
  week integer not null, offered integer not null, requested integer not null,
  status text not null default 'pending', created timestamptz not null default now()
);
alter table ipon.rerolls enable row level security;
alter table ipon.swaps enable row level security;
revoke all on ipon.rerolls,ipon.swaps from public,anon,authenticated;

-- Keep the existing access controls and all installed savings features.
do $$
begin
  if to_regprocedure('ipon.before_swaps(text,text,integer)') is null
    or position('ipon.before_swaps' in pg_get_functiondef('public.ipon_action(text,text,integer)'::regprocedure))=0 then
    drop function if exists ipon.before_swaps(text,text,integer);
    alter function public.ipon_action(text,text,integer) rename to before_swaps;
    alter function public.before_swaps(text,text,integer) set schema ipon;
    revoke all on function ipon.before_swaps(text,text,integer) from public,anon,authenticated;
    -- Reserve the original access gate for installations that add 005 later.
    if to_regprocedure('ipon.authorized_action(text,text,integer)') is null then
      alter function ipon.before_swaps(text,text,integer) rename to authorized_action;
      create function ipon.before_swaps(text,text,integer) returns jsonb
        language sql set search_path='' as 'select ipon.authorized_action($1,$2,$3)';
      revoke all on function ipon.before_swaps(text,text,integer) from public,anon,authenticated;
    end if;
  end if;
end $$;

create or replace function public.ipon_action(op text, entry text default null, ticket integer default null)
returns jsonb language plpgsql security definer set search_path='' as $$
declare
  who uuid:=auth.uid();
  team text;
  result jsonb;
  special boolean:=op in ('reroll','offer','accept','decline','cancel');
  first_day timestamp:=date_trunc('month',now() at time zone 'Asia/Manila');
  used int;
  mine int;
  theirs int;
  other uuid;
  deal ipon.swaps;
  payload jsonb;
begin
  -- Queue competing ticket changes in this group before taking individual row locks.
  select g into team from ipon.members where id=who;
  if team is not null and (special or op in ('draw','save','correct','pause','restore','remove')) then
    perform 1 from ipon.groups where code=team for update;
    if op='save' and entry is not null and not exists(
      select from ipon.draws where uid=who and week=ticket and amount=entry::integer
    ) then raise exception 'Ticket changed. Refresh before saving.'; end if;
  end if;
  result:=ipon.before_swaps(case when special then 'state' else op end,entry,ticket);
  team:=result#>>'{g,code}';
  if team is null then
    if special then raise exception 'Join a group first.'; end if;
    return result;
  end if;
  select count(*) into used from ipon.rerolls where uid=who
    and used_at >= (first_day at time zone 'Asia/Manila')
    and used_at < ((first_day+interval '1 month') at time zone 'Asia/Manila');

  if special then
    payload:=entry::jsonb;
    if op in ('accept','decline','cancel') then
      select * into deal from ipon.swaps where id=(payload->>'id')::uuid and status='pending'
        and (case when op='cancel' then sender else recipient end)=who for update;
      if not found then raise exception 'Swap is no longer available.'; end if;
      ticket:=deal.week;
      other:=deal.sender;
    end if;
    if op in ('decline','cancel') then
      update ipon.swaps set status=case when op='cancel' then 'cancelled' else 'declined' end where id=deal.id;
    else
      select amount into mine from ipon.draws where uid=who and week=ticket and saved is null;
      if mine is null or (op<>'accept' and mine is distinct from (payload->>'amount')::int) then
        raise exception 'Only unchanged pending tickets can be exchanged.';
      end if;
      if op='reroll' then
        if used>=2 then raise exception 'Both monthly rerolls have been used.'; end if;
        select n*20 into theirs from generate_series(1,52) n
          where not exists(select from ipon.draws where uid=who and amount=n*20)
          order by random() limit 1;
        if theirs is null then raise exception 'No unused tickets remain.'; end if;
        insert into ipon.rerolls(uid,week,before_amount,after_amount) values(who,ticket,mine,theirs);
        update ipon.draws set amount=theirs where uid=who and week=ticket;
        used:=used+1;
      else
        if op='offer' then other:=(payload->>'uid')::uuid; end if;
        if other=who or not exists(
          select from ipon.members m join auth.users u on u.id=m.id
          where m.id=other and m.g=team and u.email_confirmed_at is not null and
          (lower(u.email)='lpdcabe@gmail.com' or exists(select from ipon.access_list where email=lower(u.email)))
        ) then raise exception 'Choose another active group member.'; end if;
        select amount into theirs from ipon.draws where uid=other and week=ticket and saved is null;
        if theirs is null or (op='offer' and theirs is distinct from (payload->>'requested')::int)
          or (op='accept' and (mine<>deal.requested or theirs<>deal.offered)) then
          raise exception 'The other ticket changed. Refresh and try again.';
        end if;
        if exists(select from ipon.draws where (uid=who and amount=theirs) or (uid=other and amount=mine)) then
          raise exception 'Swap would duplicate a ticket.';
        end if;
        if op='offer' then
          if exists(select from ipon.swaps where status='pending' and week=ticket and
            (sender in (who,other) or recipient in (who,other))) then
            raise exception 'A swap is already pending for this ticket.';
          end if;
          insert into ipon.swaps(sender,recipient,week,offered,requested) values(who,other,ticket,mine,theirs);
        else
          update ipon.draws set amount=case when uid=who then theirs else mine end
            where uid in (who,other) and week=ticket;
          update ipon.swaps set status='accepted' where id=deal.id;
        end if;
      end if;
    end if;
    result:=ipon.before_swaps('state',null,null);
  end if;

  if op in ('draw','save','reroll','accept','pause','remove') then
    update ipon.swaps s set status='expired' where s.status='pending'
      and (s.sender=who or s.recipient=who or op in ('pause','remove'))
      and (exists(select from ipon.draws d where
        (d.uid=s.sender and (d.amount=s.requested or (d.week=s.week and (d.amount<>s.offered or d.saved is not null))))
        or (d.uid=s.recipient and (d.amount=s.offered or (d.week=s.week and (d.amount<>s.requested or d.saved is not null)))))
      or exists(select from auth.users u where u.id in (s.sender,s.recipient)
        and lower(u.email)<>'lpdcabe@gmail.com' and not exists(select from ipon.access_list where email=lower(u.email))));
  end if;
  return result||jsonb_build_object('rerollsLeft',greatest(0,2-used),
    'swaps',coalesce((select jsonb_agg(s order by s.created desc) from ipon.swaps s
      where who in (sender,recipient) and status in ('pending','accepted')),'[]'::jsonb),
    'rerolls',coalesce((select jsonb_agg(r order by r.used_at desc) from ipon.rerolls r where uid=who),'[]'::jsonb));
end $$;
revoke all on function public.ipon_action(text,text,integer) from public,anon;
grant execute on function public.ipon_action(text,text,integer) to authenticated;
notify pgrst, 'reload schema';
do $patch$
begin
  if to_regprocedure('ipon.ticket_limit(uuid,integer)') is not null then
    execute $limits$
do $$
declare
  core text:=pg_get_functiondef('ipon.ipon_action(text,text,integer)'::regprocedure);
  swaps text:=pg_get_functiondef(coalesce(to_regprocedure('ipon.before_free(text,text,integer)'),
    'public.ipon_action(text,text,integer)'::regprocedure));
begin
  if position('ipon.ticket_limit(who,ticket)' in core)=0 then
    core:=replace(core,'select who,ticket,n*20 from generate_series(1,52)',
      'select who,ticket,n*20 from generate_series(1,ipon.ticket_limit(who,ticket)/20)');
    core:=replace(core,'''name'',m.name,''draws''',
      '''name'',m.name,''firstFiveLimit'',ipon.ticket_limit(m.id,1),''draws''');
    if position('ipon.ticket_limit(who,ticket)' in core)=0 or position('firstFiveLimit' in core)=0 then
      raise exception 'Unexpected draw function. No changes applied.';
    end if;
    execute core;
  end if;
  if to_regclass('ipon.swaps') is not null and position('ipon.ticket_limit(who,ticket)' in swaps)=0 then
    swaps:=replace(swaps,'select n*20 into theirs from generate_series(1,52)',
      'select n*20 into theirs from generate_series(1,ipon.ticket_limit(who,ticket)/20)');
    swaps:=replace(swaps,'if exists(select from ipon.draws where (uid=who and amount=theirs)',
      $guard$if theirs>ipon.ticket_limit(who,ticket) or mine>ipon.ticket_limit(other,ticket) then
          raise exception 'This swap exceeds the week 1-5 ticket limit.';
        end if;
        if exists(select from ipon.draws where (uid=who and amount=theirs)$guard$);
    if position('generate_series(1,ipon.ticket_limit(who,ticket)/20)' in swaps)=0
      or position('ipon.ticket_limit(other,ticket)' in swaps)=0 then
      raise exception 'Unexpected swap function. No changes applied.';
    end if;
    execute swaps;
  end if;
end $$;


$limits$;
  end if;
end $patch$;

$install$;
  end if;
end $repair$;
do $repair$
begin
  if to_regprocedure('ipon.before_free(text,text,integer)') is null and to_regprocedure('ipon.before_receipts(text,text,integer)') is null then
    execute $install$
create table if not exists ipon.free_draw_log (
  member_id uuid not null, week int not null, previous int not null, replacement int not null,
  changed_at timestamptz not null default now(), primary key(member_id,week)
);
alter table ipon.free_draw_log add column if not exists granted_by uuid;
alter table ipon.free_draw_log enable row level security;
revoke all on ipon.free_draw_log from public,anon,authenticated;

create or replace function ipon.announce_exchange(kind text, event_ref text, person uuid,
  wk int, previous int, replacement int, partner uuid default null)
returns void language plpgsql security definer set search_path='' as $$
declare
  team text;
  first_name text;
  second_name text;
  headline text;
  body text;
  balance bigint;
begin
  select g,regexp_replace(name,'[^[:alnum:] -]','','g') into team,first_name from ipon.members where id=person;
  if team is null or team is distinct from ipon.discord_target() then return; end if;
  headline:=case kind when 'free' then 'Free reroll' when 'swap' then 'Ticket swap' else 'Reroll' end;
  body:=format('**%s** · ₱%s → **₱%s**',coalesce(nullif(trim(first_name),''),'Member'),previous,replacement);
  if kind='swap' then
    select regexp_replace(name,'[^[:alnum:] -]','','g') into second_name from ipon.members where id=partner and g=team;
    if not found then return; end if;
    body:=body||chr(10)||format('**%s** · ₱%s → **₱%s**',coalesce(nullif(trim(second_name),''),'Member'),replacement,previous);
  elsif kind='free' then
    body:=body||chr(10)||'Monthly reroll allowance unchanged.';
  end if;
  select coalesce(sum(d.amount),0) into balance from ipon.draws d join ipon.members m on m.id=d.uid
    where m.g=team and d.saved is not null;
  perform ipon.discord_card(team,'draw:'||kind||':'||event_ref,'🎰 Week '||wk||' • '||headline,body,10181046,balance);
exception when others then
  raise warning 'Could not queue IPON exchange notification (%)',sqlstate;
end $$;

create or replace function ipon.exchange_event()
returns trigger language plpgsql security definer set search_path='' as $$
begin
  if tg_table_name='free_draw_log' then
    perform ipon.announce_exchange('free',new.member_id||':'||new.week,new.member_id,new.week,new.previous,new.replacement);
  elsif tg_table_name='rerolls' then
    perform ipon.announce_exchange('reroll',new.id::text,new.uid,new.week,new.before_amount,new.after_amount);
  else
    perform ipon.announce_exchange('swap',new.id::text,new.sender,new.week,new.offered,new.requested,new.recipient);
  end if;
  return new;
end $$;
revoke all on function ipon.announce_exchange(text,text,uuid,int,int,int,uuid),ipon.exchange_event() from public,anon,authenticated;
drop trigger if exists ipon_free_event on ipon.free_draw_log;
create trigger ipon_free_event after insert on ipon.free_draw_log for each row execute function ipon.exchange_event();
drop trigger if exists ipon_reroll_event on ipon.rerolls;
create trigger ipon_reroll_event after insert on ipon.rerolls for each row execute function ipon.exchange_event();
drop trigger if exists ipon_swap_event on ipon.swaps;
create trigger ipon_swap_event after update of status on ipon.swaps for each row
  when (old.status='pending' and new.status='accepted') execute function ipon.exchange_event();

do $$
begin
  if to_regprocedure('ipon.before_free(text,text,integer)') is null then
    alter function public.ipon_action(text,text,integer) rename to before_free;
    alter function public.before_free(text,text,integer) set schema ipon;
    revoke all on function ipon.before_free(text,text,integer) from public,anon,authenticated;
  end if;
end $$;

create or replace function public.ipon_action(op text, entry text default null, ticket integer default null)
returns jsonb language plpgsql security definer set search_path='' as $$
declare
  result jsonb;
  team text;
  person uuid;
  old_amount int;
  new_amount int;
  cap int:=1040;
begin
  if op='free' then
    -- Same group lock order as swaps, saves and standard rerolls.
    select g.code into team from ipon.groups g join ipon.members m on m.g=g.code
      where m.id=auth.uid() for update of g;
    result:=ipon.before_free('state',null,null);
    if team is null or not (result ? 'adminEmails') then raise exception 'Admin access required.'; end if;
    person:=(entry::jsonb->>'uid')::uuid;
    if not exists(select from ipon.members where id=person and g=team) then raise exception 'Choose a group member.'; end if;
    if exists(select from ipon.free_draw_log where member_id=person and week=ticket) then
      raise exception 'Free reroll already used for this ticket.';
    end if;
    select amount into old_amount from ipon.draws where uid=person and week=ticket and saved is null for update;
    if old_amount is null or old_amount is distinct from (entry::jsonb->>'amount')::int then
      raise exception 'Ticket changed or already saved. Refresh and try again.';
    end if;
    if to_regprocedure('ipon.ticket_limit(uuid,integer)') is not null then
      cap:=ipon.ticket_limit(person,ticket);
    end if;
    select n*20 into new_amount from generate_series(1,cap/20) n
      where not exists(select from ipon.draws where uid=person and amount=n*20) order by random() limit 1;
    if new_amount is null then raise exception 'No eligible unused tickets remain.'; end if;
    update ipon.draws set amount=new_amount where uid=person and week=ticket;
    update ipon.swaps set status='expired' where status='pending' and
      ((sender=person and (week=ticket or requested=new_amount)) or
       (recipient=person and (week=ticket or offered=new_amount)));
    insert into ipon.free_draw_log(member_id,week,previous,replacement,granted_by)
      values(person,ticket,old_amount,new_amount,auth.uid());
    result:=ipon.before_free('state',null,null);
  else
    result:=ipon.before_free(op,entry,ticket);
  end if;
  team:=result#>>'{g,code}';
  if team is null then return result; end if;
  return result||jsonb_build_object('freeDraws',coalesce((
    select jsonb_agg(to_jsonb(l)-'granted_by' order by changed_at desc)
    from ipon.free_draw_log l join ipon.members m on l.member_id=m.id
    where m.g=team and (l.member_id=auth.uid() or result ? 'adminEmails')),'[]'::jsonb));
end $$;
revoke all on function public.ipon_action(text,text,integer) from public,anon;
grant execute on function public.ipon_action(text,text,integer) to authenticated;


$install$;
  end if;
end $repair$;
do $repair$
begin
  if to_regclass('ipon.payment_codes') is null then
    execute $install$
create table if not exists ipon.payment_codes (
  team text primary key references ipon.groups(code) on delete cascade,
  image text not null
);
alter table ipon.payment_codes enable row level security;
revoke all on ipon.payment_codes from public,anon,authenticated;

create or replace function public.ipon_payment(op text,entry text default null)
returns jsonb language plpgsql security definer set search_path='' as $$
declare
  account jsonb:=public.ipon_action('state',null,null);
  team_code text:=account#>>'{g,code}';
begin
  if team_code is null then raise exception 'Join a group first.'; end if;
  if op in ('publish','clear') then
    if not coalesce(account ? 'adminEmails',false) then raise exception 'Admin access required.'; end if;
    if op='clear' then
      delete from ipon.payment_codes where team=team_code;
    else
      if entry is null or length(entry)>350000 or entry !~ '^data:image/jpeg;base64,/9j/[a-zA-Z0-9+/]+=*$' then
        raise exception 'Invalid or oversized QR image.';
      end if;
      insert into ipon.payment_codes(team,image) values(team_code,entry)
        on conflict(team) do update set image=excluded.image;
    end if;
  elsif op is distinct from 'read' then raise exception 'Invalid payment action.';
  end if;
  return jsonb_build_object('image',(select image from ipon.payment_codes where team=team_code));
end $$;
revoke all on function public.ipon_payment(text,text) from public,anon;
grant execute on function public.ipon_payment(text,text) to authenticated;
notify pgrst,'reload schema';
$install$;
  end if;
end $repair$;
do $$
begin
  if to_regclass('ipon.swaps') is null or to_regclass('ipon.extras') is null or to_regclass('ipon.payment_codes') is null then
    raise exception 'Install IPON features, swaps and payment QR migrations before receipt review.';
  end if;
end $$;
create table if not exists ipon.receipts (
  id uuid primary key default gen_random_uuid(),
  team text not null references ipon.groups(code),
  payer uuid not null references ipon.members(id),
  ref text not null,
  image text not null,
  items jsonb not null,
  extra numeric(12,2) not null,
  total numeric(12,2) not null check(total>0),
  submitted timestamptz not null default now(),
  status text not null default 'pending' check(status in ('pending','approved','rejected')),
  reviewer uuid, reviewed timestamptz, reason text
);
alter table ipon.receipts enable row level security;
revoke all on ipon.receipts from public,anon,authenticated;
create unique index if not exists receipt_reference on ipon.receipts(team,ref) where status<>'rejected';
create index if not exists payer_pending on ipon.receipts(payer) where status='pending';

create or replace function ipon.guard_receipt() returns trigger
language plpgsql security definer set search_path='' as $$
begin
  if exists(select from ipon.receipts r where r.payer=old.uid and r.status='pending'
    and r.items @> jsonb_build_array(jsonb_build_object('week',old.week))) then
    raise exception 'Payment under review. The ticket is locked.';
  end if;
  return new;
end $$;
revoke all on function ipon.guard_receipt() from public,anon,authenticated;
drop trigger if exists receipt_lock on ipon.draws;
create trigger receipt_lock before update of amount,saved on ipon.draws
  for each row execute function ipon.guard_receipt();

do $$
begin
  if to_regprocedure('ipon.before_receipts(text,text,integer)') is null then
    alter function public.ipon_action(text,text,integer) rename to before_receipts;
    alter function public.before_receipts(text,text,integer) set schema ipon;
    revoke all on function ipon.before_receipts(text,text,integer) from public,anon,authenticated;
  end if;
end $$;

create or replace function public.ipon_action(op text,entry text default null,ticket integer default null)
returns jsonb language plpgsql security definer set search_path='' as $$
declare
  who uuid:=auth.uid();
  result jsonb;
  grp text;
  admin_ok boolean;
  body jsonb;
  proof ipon.receipts;
  selected jsonb;
  subtotal int;
  additional numeric;
  reference_no text;
  changed int;
  special boolean:=op in ('submit','approve','reject','receipt');
begin
  if op in ('save','extra') then raise exception 'Submit a receipt in Pay Here for approval.'; end if;
  if special then
    perform 1 from ipon.groups g join ipon.members m on m.g=g.code where m.id=who for update of g;
  end if;
  result:=ipon.before_receipts(case when special then 'state' else op end,
    case when special then null else entry end,ticket);
  if op='offer' and exists(select from ipon.receipts r where r.status='pending'
    and r.payer in (who,(entry::jsonb->>'uid')::uuid)
    and r.items @> jsonb_build_array(jsonb_build_object('week',ticket))) then
    raise exception 'A ticket in this swap is under payment review.';
  end if;
  grp:=result#>>'{g,code}';
  if grp is null then
    if special then raise exception 'Join a group first.'; end if;
    return result;
  end if;
  admin_ok:=coalesce(result ? 'adminEmails',false);
  if special then body:=entry::jsonb; end if;
  if op='submit' then
    reference_no:=upper(regexp_replace(body->>'ref','[ -]','','g'));
    if coalesce(reference_no,'') !~ '^[A-Z0-9]{4,80}$' then raise exception 'Enter a valid transfer reference.'; end if;
    if length(body->>'image')>1200000 or coalesce(body->>'image','') !~ '^data:image/jpeg;base64,/9j/[a-zA-Z0-9+/]+=*$' then
      raise exception 'Upload a valid receipt image.';
    end if;
    if coalesce(body->>'extra','0') !~ '^[0-9]{1,7}([.][0-9]{1,2})?$' then raise exception 'Invalid extra amount.'; end if;
    additional:=coalesce(body->>'extra','0')::numeric;
    if additional>1000000 then raise exception 'Extra amount exceeds the limit.'; end if;
    if jsonb_typeof(body->'items') is distinct from 'array' then raise exception 'Select your tickets.'; end if;
    select coalesce(jsonb_agg(jsonb_build_object('week',d.week,'amount',d.amount) order by d.week),'[]'),
      coalesce(sum(d.amount),0) into selected,subtotal from ipon.draws d
      where d.uid=who and d.saved is null and (body->'items') @> jsonb_build_array(jsonb_build_object('week',d.week,'amount',d.amount));
    if jsonb_array_length(selected)<>jsonb_array_length(body->'items') or subtotal+additional<=0 then
      raise exception 'Check the tickets and amount, then try again.';
    end if;
    if exists(select from ipon.receipts r,jsonb_array_elements(selected) i where r.payer=who
      and r.status='pending' and r.items @> jsonb_build_array(i)) then raise exception 'Ticket already under review.'; end if;
    insert into ipon.receipts(team,payer,ref,image,items,extra,total)
      values(grp,who,reference_no,body->>'image',selected,additional,subtotal+additional)
      on conflict do nothing;
    if not found then raise exception 'This transfer reference has already been submitted.'; end if;
    update ipon.swaps s set status='expired' where status='pending' and who in (s.sender,s.recipient)
      and selected @> jsonb_build_array(jsonb_build_object('week',s.week));
  elsif op in ('approve','reject','receipt') then
    if not admin_ok then raise exception 'Admin access required.'; end if;
    select * into proof from ipon.receipts r where r.team=grp and r.id=(body->>'id')::uuid for update;
    if not found then raise exception 'Payment unavailable.'; end if;
    if op='receipt' then return jsonb_build_object('image',proof.image); end if;
    if proof.status<>'pending' then raise exception 'Payment already reviewed.'; end if;
    if op='reject' and length(trim(coalesce(body->>'reason',''))) not between 1 and 200 then
      raise exception 'Give a reason for rejection.';
    end if;
    update ipon.receipts set status=case when op='approve' then 'approved' else 'rejected' end,
      reviewer=who,reviewed=now(),reason=case when op='reject' then trim(body->>'reason') end where id=proof.id;
    if op='approve' then
      if not exists(select from ipon.members where id=proof.payer and g=grp) then raise exception 'Member unavailable.'; end if;
      update ipon.draws d set saved=now() where d.uid=proof.payer and d.saved is null and
        proof.items @> jsonb_build_array(jsonb_build_object('week',d.week,'amount',d.amount));
      get diagnostics changed=row_count;
      if changed<>jsonb_array_length(proof.items) then raise exception 'Ticket changed. Reject and request a new submission.'; end if;
      if proof.extra>0 then
        insert into ipon.extras(id,uid,amount) values(proof.id,proof.payer,proof.extra);
        begin
          perform ipon.discord_card(grp,'save:extra:'||proof.id,'Extra deposit confirmed',
            format('%s saved an extra PHP %s.',(select name from ipon.members where id=proof.payer),proof.extra),3066993,
            (select coalesce(sum(d.amount),0)::bigint from ipon.draws d join ipon.members m on m.id=d.uid where m.g=grp and d.saved is not null));
        exception when others then raise warning 'Extra notification unavailable'; end;
      end if;
    end if;
  end if;
  if special then result:=ipon.before_receipts('state',null,null); end if;
  return result||jsonb_build_object('payments',coalesce((
    select jsonb_agg(jsonb_build_object('id',r.id,'payer',r.payer,'ref',r.ref,'items',r.items,'extra',r.extra,
      'total',r.total,'status',r.status,'submitted',r.submitted,'reviewed',r.reviewed,'reason',r.reason)
      order by (r.status='pending') desc,r.submitted desc)
    from ipon.receipts r where r.team=grp and (admin_ok or r.payer=who)),'[]'));
end $$;
revoke all on function public.ipon_action(text,text,integer) from public,anon;
grant execute on function public.ipon_action(text,text,integer) to authenticated;
notify pgrst,'reload schema';
commit;
select to_regclass('ipon.extras') is not null as extras_ready,
  to_regclass('ipon.swaps') is not null as swaps_ready,
  to_regclass('ipon.payment_codes') is not null as qr_ready,
  to_regclass('ipon.receipts') is not null as receipts_ready;
