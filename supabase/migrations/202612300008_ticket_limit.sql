-- Run last, after the installed raffle migrations. Reapply after replacing the draw or swap functions.
begin;
create or replace function ipon.ticket_limit(member_id uuid, week_no int)
returns int language sql stable security definer set search_path='' as $$
  select case when week_no between 1 and 5 and exists(
    select from auth.users where id=member_id and lower(email)='lpdcabe@gmail.com'
  ) then 300 else 1040 end
$$;
revoke all on function ipon.ticket_limit(uuid,int) from public,anon,authenticated;

-- Keep the installed scheduler and optional swap module intact. Abort on an unknown version.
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

-- Correct only unpaid, over-limit tickets. Keep a record without using a monthly reroll.
create table if not exists ipon.ticket_adjustments (
  uid uuid not null, week int not null, old_amount int not null, new_amount int not null,
  changed_at timestamptz not null default now()
);
alter table ipon.ticket_adjustments enable row level security;
revoke all on ipon.ticket_adjustments from public,anon,authenticated;
do $$
declare
  target uuid;
  item record;
  replacement int;
begin
  select id into target from auth.users where lower(email)='lpdcabe@gmail.com';
  if target is null then raise exception 'Account not found. No changes applied.'; end if;
  perform 1 from ipon.members where id=target for update;
  for item in select week,amount from ipon.draws where uid=target and week between 1 and 5
      and amount>300 and saved is null order by week for update loop
    select n*20 into replacement from generate_series(1,15) n
      where not exists(select from ipon.draws where uid=target and amount=n*20)
      order by random() limit 1;
    if replacement is null then raise exception 'No unused tickets under the limit. No changes applied.'; end if;
    insert into ipon.ticket_adjustments(uid,week,old_amount,new_amount) values(target,item.week,item.amount,replacement);
    update ipon.draws set amount=replacement where uid=target and week=item.week;
  end loop;
  if to_regclass('ipon.swaps') is not null then
    update ipon.swaps s set status='expired' where status='pending' and target in (sender,recipient)
      and ((week<=5 and (offered>300 or requested>300)) or exists(
        select from ipon.draws d where d.uid=target and d.amount=case when s.sender=target then s.requested else s.offered end));
  end if;
end $$;
commit;
select week,amount,saved is not null as already_saved from ipon.draws
where uid=(select id from auth.users where lower(email)='lpdcabe@gmail.com') and week<=5 order by week;
