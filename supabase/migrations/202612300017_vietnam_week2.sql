-- December 30 replaced January 3. Keep Week 1 and shift the remaining
-- Sunday openings and final deadline together. No ticket or payment edits.
begin;
do $$
declare
  t ipon.groups;
  actor_id uuid;
  dates timestamptz[];
  second_open constant timestamptz:='2027-01-10 00:00:00+08';
begin
  select g.* into strict t from ipon.groups g
    join ipon.members m on m.g=g.code join auth.users u on u.id=m.id
    where lower(trim(g.title))='vietnam 2027' and lower(u.email)='lpdcabe@gmail.com'
    for update of g;
  select m.id into strict actor_id from ipon.members m join auth.users u on u.id=m.id
    where m.g=t.code and lower(u.email)='lpdcabe@gmail.com';
  dates:=ipon.timeline(t);
  if dates[2]=second_open and not t.advance then return; end if;
  if (dates[1] at time zone 'Asia/Manila')::date is distinct from date '2026-12-30'
     or dates[2] is distinct from timestamptz '2027-01-03 00:00:00+08'
     or t.raffle_zone<>'Asia/Manila' or t.raffle_day<>0 or t.raffle_time<>time '00:00'
     or t.advance or cardinality(dates)<>53 then
    raise exception 'Schedule differs from the expected December 30 and January 3 openings. No changes applied.';
  end if;
  if exists(select from ipon.draws d join ipon.members m on m.id=d.uid where m.g=t.code and d.week>=2) then
    raise exception 'Week 2 or later already has tickets. No changes applied.';
  end if;
  for i in 2..53 loop
    if dates[i] is distinct from second_open+(i-3)*interval '168 hours' then
      raise exception 'Custom dates found. No changes applied.';
    end if;
    dates[i]:=second_open+(i-2)*interval '168 hours';
  end loop;
  update ipon.groups set opens=dates,revision=t.revision+1 where code=t.code;
  insert into ipon.schedule_log(team,revision,actor,action,settings)
    values(t.code,t.revision+1,actor_id,'edit',jsonb_build_object(
      'start',t.starts,'day',t.raffle_day,'time',t.raffle_time,'zone',t.raffle_zone,
      'advance',t.advance,'paused',t.raffle_paused,'next',dates[2],'reason','Week 1 drawn early'));
end $$;
commit;
select g.opens[1] at time zone 'Asia/Manila' as week_1,
       g.opens[2] at time zone 'Asia/Manila' as week_2,
       g.opens[3] at time zone 'Asia/Manila' as week_3
from ipon.groups g join ipon.members m on m.g=g.code join auth.users u on u.id=m.id
where lower(trim(g.title))='vietnam 2027' and lower(u.email)='lpdcabe@gmail.com';
