-- Run after 013. Existing submissions keep their original status.
begin;
alter table ipon.receipts add column if not exists automatic boolean not null default false;

create or replace function ipon.auto_team(code_in text) returns boolean
language sql stable set search_path='' as $$
  select exists(select from ipon.groups g join ipon.members m on m.g=g.code
    join auth.users u on u.id=m.id where g.code=code_in
    and lower(trim(g.title))='vietnam 2027' and lower(u.email)='lpdcabe@gmail.com')
$$;
revoke all on function ipon.auto_team(text) from public,anon,authenticated;

create or replace function ipon.auto_receipt() returns trigger
language plpgsql set search_path='' as $$
declare
  changed integer;
  picture bytea;
begin
  if tg_when='BEFORE' then
    if not ipon.auto_team(new.team) then return new; end if;
    if new.payer is distinct from auth.uid() or new.extra<>0 or jsonb_array_length(new.items)=0 then
      raise exception 'Select your unpaid tickets only.';
    end if;
    picture:=decode(split_part(new.image,',',2),'base64');
    if length(picture)<100 or right(encode(picture,'hex'),4)<>'ffd9' then
      raise exception 'Upload a complete receipt screenshot.';
    end if;
    new.ref:=upper(encode(sha256(picture),'hex'));
    new.status:='approved';
    new.reviewed:=now();
    new.automatic:=true;
    return new;
  end if;
  -- Only an actual insert reaches this point. Conflicting references never credit tickets.
  if new.automatic then
    update ipon.draws d set saved=new.reviewed where d.uid=new.payer and d.saved is null
      and new.items @> jsonb_build_array(jsonb_build_object('week',d.week,'amount',d.amount));
    get diagnostics changed=row_count;
    if changed<>jsonb_array_length(new.items) then raise exception 'Ticket changed. Refresh and try again.'; end if;
  end if;
  return new;
end $$;
revoke all on function ipon.auto_receipt() from public,anon,authenticated;
drop trigger if exists auto_prepare on ipon.receipts;
create trigger auto_prepare before insert on ipon.receipts for each row execute function ipon.auto_receipt();
drop trigger if exists auto_credit on ipon.receipts;
create trigger auto_credit after insert on ipon.receipts for each row execute function ipon.auto_receipt();

do $$
begin
  if to_regprocedure('ipon.before_aside(text,text,integer)') is null then
    raise exception 'Install migration 013 before 014.';
  end if;
  if to_regprocedure('ipon.before_auto(text,text,integer)') is null then
    alter function public.ipon_action(text,text,integer) rename to before_auto;
    alter function public.before_auto(text,text,integer) set schema ipon;
    revoke all on function ipon.before_auto(text,text,integer) from public,anon,authenticated;
  end if;
end $$;
create or replace function public.ipon_action(op text,entry text default null,ticket integer default null)
returns jsonb language plpgsql security definer set search_path='' as $$
declare result jsonb:=ipon.before_auto(op,entry,ticket);
begin
  if not (result ? 'payments') then return result; end if;
  return result||jsonb_build_object('autoApproval',ipon.auto_team(result#>>'{g,code}'),
    'payments',coalesce((select jsonb_agg(p.item||jsonb_build_object('automatic',r.automatic) order by p.pos)
      from jsonb_array_elements(result->'payments') with ordinality p(item,pos)
      join ipon.receipts r on r.id=(p.item->>'id')::uuid),'[]'));
end $$;
revoke all on function public.ipon_action(text,text,integer) from public,anon;
grant execute on function public.ipon_action(text,text,integer) to authenticated;
notify pgrst,'reload schema';
commit;
select exists(select from ipon.groups where ipon.auto_team(code)) as auto_approval_enabled;
