-- Run after 004 and 006, and after 008 if using custom limits.
begin;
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

-- Replay only the requested historical results, deduplicated by discord_events.
do $$
declare r record;
begin
  for r in select l.* from ipon.free_draw_log l join ipon.members m on m.id=l.member_id
    join ipon.groups g on g.code=m.g where l.week=1 and l.granted_by is null
      and lower(trim(g.title))='vietnam 2027' and lower(trim(m.name)) in ('jayen monares','anne')
  loop
    perform ipon.announce_exchange('free',r.member_id||':'||r.week,r.member_id,r.week,r.previous,r.replacement);
  end loop;
end $$;
notify pgrst,'reload schema';
commit;
