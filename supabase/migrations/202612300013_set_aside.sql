-- Apply after receipt review. The original saved column remains the confirmed
-- payment timestamp for existing totals, corrections and Discord triggers.
begin;
alter table ipon.draws add column if not exists set_aside timestamptz;

do $$
begin
  if to_regprocedure('ipon.before_receipts(text,text,integer)') is null then
    raise exception 'Install receipt review before applying 013.';
  end if;
  if to_regprocedure('ipon.before_aside(text,text,integer)') is null then
    -- Only convert legacy marks in the requested group, once. Preserve
    -- approvals, including payments made before installing this upgrade.
    update ipon.draws d set set_aside=d.saved,saved=null
    from ipon.members m join ipon.groups g on g.code=m.g
    where d.uid=m.id and d.saved is not null and lower(trim(g.title))='vietnam 2027'
      and exists(select from ipon.members a join auth.users u on u.id=a.id
        where a.g=g.code and lower(u.email)='lpdcabe@gmail.com')
      and not exists(select from ipon.receipts r where r.team=g.code and r.payer=d.uid
        and r.status in ('pending','approved')
        and r.items @> jsonb_build_array(jsonb_build_object('week',d.week,'amount',d.amount)));
    alter function public.ipon_action(text,text,integer) rename to before_aside;
    alter function public.before_aside(text,text,integer) set schema ipon;
    revoke all on function ipon.before_aside(text,text,integer) from public,anon,authenticated;
  end if;
end $$;

-- Old Discord confirmations used save:<member>:<week>. Give verified
-- confirmations their own key without erasing previous event history.
do $$
declare definition text;
begin
  if to_regprocedure('ipon.notify_discord()') is not null then
    definition:=pg_get_functiondef('ipon.notify_discord()'::regprocedure);
    if position('''save:''||event_id' in definition)>0 then
      execute replace(definition,'''save:''||event_id','''save:paid:''||event_id');
    end if;
  end if;
end $$;

create or replace function ipon.clear_aside() returns trigger language plpgsql set search_path='' as $$
begin
  new.set_aside:=null;
  return new;
end $$;
drop trigger if exists clear_aside on ipon.draws;
create trigger clear_aside before update of amount on ipon.draws for each row
  when (new.amount is distinct from old.amount) execute function ipon.clear_aside();

create or replace function public.ipon_action(op text,entry text default null,ticket integer default null)
returns jsonb language plpgsql security definer set search_path='' as $$
declare
  result jsonb;
  who uuid:=auth.uid();
begin
  if op='aside' then
    perform 1 from ipon.groups g join ipon.members m on m.g=g.code where m.id=who for update of g;
    result:=ipon.before_aside('state',null,null);
    if result#>>'{g,code}' is null then raise exception 'Join a group first.'; end if;
    update ipon.draws d set set_aside=now() where d.uid=who and d.week=ticket
      and d.amount=entry::integer and d.saved is null and d.set_aside is null
      and not exists(select from ipon.receipts r where r.payer=who and r.status='pending'
        and r.items @> jsonb_build_array(jsonb_build_object('week',ticket)));
    if not found then raise exception 'Ticket changed or already submitted. Refresh and try again.'; end if;
    result:=ipon.before_aside('state',null,null);
  else
    result:=ipon.before_aside(op,entry,ticket);
  end if;
  if result ? 'members' then
    return result||jsonb_build_object('asideEnabled',true);
  end if;
  return result;
end $$;
revoke all on function public.ipon_action(text,text,integer) from public,anon;
grant execute on function public.ipon_action(text,text,integer) to authenticated;
notify pgrst,'reload schema';
commit;
select count(*) as saved_unpaid_tickets,coalesce(sum(d.amount),0) as saved_unpaid_pesos
from ipon.draws d join ipon.members m on m.id=d.uid join ipon.groups g on m.g=g.code
where lower(trim(g.title))='vietnam 2027' and d.set_aside is not null and d.saved is null;
