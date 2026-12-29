-- Run once after migrations 001 through 010. Existing savings are preserved.
begin;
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
