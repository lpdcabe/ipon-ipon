-- Run after 002 and any optional 005 upgrade. Reapply after installing 005 later.
begin;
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
commit;
