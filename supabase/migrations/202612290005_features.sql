-- Run after 001, 002 and the Discord setup (004). No secrets required.
begin;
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
commit;
