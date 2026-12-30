-- Install after 019 and 020. No messages are sent by this migration.
begin;
create table if not exists ipon.shared_board(
  team text primary key references ipon.groups(code) on delete cascade,
  channel_id text not null, message_id text not null
);
revoke all on ipon.shared_board from public,anon,authenticated;
create or replace function public.ipon_panel(actor text,action_name text,interaction text,
  target_week integer default null,expected integer default null,partner text default null)
returns jsonb language plpgsql security definer set search_path='' as $$
declare
  grp ipon.groups; person ipon.active_discord_members; dates timestamptz[];
  wk int; roster int; rolled int; paid int; summary text; saved_total numeric; due bigint;
  entries jsonb; left_count int; next_week int; amount_now int; is_admin boolean; streak int;
begin
  select * into strict grp from ipon.groups where code=ipon.discord_target() for update;
  select * into person from ipon.active_discord_members where snowflake=actor;
  if not found then raise exception 'Ask the IPON admin to link your Discord ID.'; end if;
  select lower(email)='lpdcabe@gmail.com' into is_admin from auth.users where id=person.id;
  dates:=ipon.timeline(grp);
  select count(*) into wk from generate_series(1,52) n where dates[n]<=now();

  if action_name in ('dashboard','publish','refresh','status') then
    if action_name='publish' and not is_admin then raise exception 'Only the IPON admin can publish a dashboard.'; end if;
    select count(*),count(d.uid),count(d.saved),string_agg(
      case when d.saved is not null then '✅ ' when d.uid is null then '⚪ ' else '⏳ ' end||m.label||
      case when d.uid is null then ' · No draw' else ' · ₱'||d.amount||case when d.saved is null then ' outstanding' else ' paid' end end,
      chr(10) order by m.label)
      into roster,rolled,paid,summary from ipon.active_discord_members m
      left join ipon.draws d on d.uid=m.id and d.week=wk;
    select coalesce(sum(amount),0) into saved_total from (
      select uid,amount from ipon.draws where saved is not null
      union all select uid,amount from ipon.extras where voided is null
    ) deposits join ipon.active_discord_members m on m.id=deposits.uid;
    return jsonb_build_object('title',grp.title,'week',wk,'roster',roster,'rolled',rolled,'paid',paid,
      'saved',saved_total,'goal',roster*27560,'admin',is_admin,'paused',grp.raffle_paused,
      'next',case when wk<52 then extract(epoch from dates[wk+1])::bigint end,
      'reply',case when wk=0 then 'Waiting for the first draw.' else summary end);
  end if;

  select count(*)+1,count(saved),coalesce(sum(amount) filter(where saved is not null),0),
    coalesce(sum(amount) filter(where saved is null),0) into next_week,paid,saved_total,due
    from ipon.draws where uid=person.id;
  select greatest(0,2-count(*)) into left_count from ipon.rerolls where uid=person.id
    and date_trunc('month',used_at at time zone 'Asia/Manila')=date_trunc('month',now() at time zone 'Asia/Manila');
  if action_name='profile' then
    select string_agg(caption,' · ') into summary from ipon.badge_list(person.id) where unlocked;
    select coalesce(max(length),0) into streak from (
      select count(*) length from (
        select week-row_number() over(order by week) run from ipon.draws
        where uid=person.id and saved<dates[week+1]
      ) weeks group by run
    ) runs;
    saved_total:=saved_total+coalesce((select sum(amount) from ipon.extras where uid=person.id and voided is null),0);
    return jsonb_build_object('reply',format('**%s** · ₱%s saved · ₱%s outstanding',person.label,saved_total,due)
      ||chr(10)||format('%s/52 paid · %s tickets left · %s rerolls left this month',paid,53-next_week,left_count)
      ||chr(10)||format('Best on-time streak · %s weeks',streak)||chr(10)||coalesce(summary,'No badges yet.'));
  elsif action_name='draw' then
    if grp.raffle_paused or next_week>least(52,wk+case when grp.advance and wk>0 then 1 else 0 end) then
      raise exception 'No draw available right now.'; end if;
    return jsonb_build_object('week',next_week,'reply',format('Draw your real Week %s ticket?',next_week));
  elsif action_name in ('reroll','swap') then
    if action_name='reroll' and left_count=0 then raise exception 'No monthly rerolls left.'; end if;
    select jsonb_agg(jsonb_build_array(d.week,d.amount) order by d.week desc) into entries from ipon.draws d
      where d.uid=person.id and d.saved is null and not exists(select from ipon.receipts r
        where r.payer=person.id and r.status='pending' and r.items @> jsonb_build_array(jsonb_build_object('week',d.week)));
    if entries is null then raise exception 'No available unpaid tickets.'; end if;
    return jsonb_build_object('tickets',entries,'remaining',left_count,'reply','Select an unpaid ticket.');
  elsif action_name in ('confirmdraw','confirmreroll','offer') then
    if action_name='confirmdraw' then
      if target_week is distinct from next_week then raise exception 'Your next ticket changed. Reopen the dashboard.'; end if;
    else
      select amount into amount_now from ipon.draws where uid=person.id and week=target_week and saved is null;
      if amount_now is null or amount_now is distinct from expected then raise exception 'Ticket changed. Select it again.'; end if;
    end if;
    return public.ipon_command(actor,interaction,case action_name when 'offer' then 'swap'
      when 'confirmdraw' then 'draw' else 'reroll' end,target_week,partner);
  end if;
  raise exception 'Unknown dashboard action.';
end $$;
revoke all on function public.ipon_panel(text,text,text,integer,integer,text) from public,anon,authenticated;
grant execute on function public.ipon_panel(text,text,text,integer,integer,text) to service_role;

create or replace function public.ipon_board(publisher text default null,channel text default null,message text default null)
returns jsonb language plpgsql security definer set search_path='' as $$
declare board ipon.shared_board; linked text; team_code text:=ipon.discord_target();
begin
  if publisher is not null then
    perform public.ipon_panel(publisher,'publish',null);
    if channel !~ '^[0-9]{17,20}$' or message !~ '^[0-9]{17,20}$' then raise exception 'Invalid message.'; end if;
    insert into ipon.shared_board values(team_code,channel,message)
      on conflict(team) do update set channel_id=excluded.channel_id,message_id=excluded.message_id;
    return null;
  end if;
  select * into board from ipon.shared_board where team=team_code;
  if not found then return null; end if;
  select snowflake into linked from ipon.active_discord_members where snowflake is not null limit 1;
  if linked is null then return null; end if;
  return jsonb_build_object('channel',board.channel_id,'message',board.message_id,
    'stats',public.ipon_panel(linked,'refresh',null)-'reply'-'admin');
end $$;
revoke all on function public.ipon_board(text,text,text) from public,anon,authenticated;
grant execute on function public.ipon_board(text,text,text) to service_role;

create or replace function ipon.group_rewards() returns trigger
language plpgsql security definer set search_path='' as $$
declare roster int; paid int; total bigint; target int;
begin
  if not exists(select from ipon.active_discord_members where id=new.uid) then return new; end if;
  select count(*),count(d.saved) into roster,paid from ipon.active_discord_members m
    left join ipon.draws d on d.uid=m.id and d.week=new.week;
  if roster>=2 and roster=paid then
    perform ipon.community_post('achievements','perfect-week:'||new.week,jsonb_build_object(
      'title',format('🎉 Perfect Week · Week %s',new.week),'color',3066993,
      'description',format('All %s members paid their tickets! 🎉',roster)));
  end if;
  select coalesce(sum(d.amount),0) into total from ipon.draws d join ipon.members m on m.id=d.uid
    where m.g=ipon.discord_target() and d.saved is not null;
  -- Reuse 004's keys so an existing milestone cannot post twice.
  foreach target in array array[10000,25000,50000,100000] loop
    if total>=target then
      perform ipon.community_post('achievements','milestone:'||target,jsonb_build_object(
        'title','🏆 Group milestone','color',16763904,
        'description','Together you reached **₱'||to_char(target,'FM999,990')||'**!'));
    end if;
  end loop;
  return new;
exception when others then raise warning 'Group celebration unavailable (%)',sqlstate; return new;
end $$;
drop trigger if exists group_rewards on ipon.draws;
create constraint trigger group_rewards after update of saved on ipon.draws deferrable initially deferred
  for each row when (old.saved is null and new.saved is not null) execute function ipon.group_rewards();

create or replace function ipon.draw_countdown() returns void
language plpgsql security definer set search_path='' as $$
declare grp ipon.groups; dates timestamptz[]; n int; hook text; event_id text; req bigint;
begin
  select * into grp from ipon.groups where code=ipon.discord_target();
  if grp.starts is null or grp.raffle_paused then return; end if;
  dates:=ipon.timeline(grp);
  select i into n from generate_series(1,52) i where dates[i]>now() and dates[i]<=now()+interval '30 minutes' order by i limit 1;
  if n is null then return; end if;
  hook:=ipon.discord_hook('sunday');
  if hook is null or hook !~ '^https://discord[.]com/api/webhooks/[0-9]+/[A-Za-z0-9_-]+$' then return; end if;
  event_id:='countdown:'||n||':'||extract(epoch from dates[n])::bigint;
  insert into ipon.discord_events(group_code,event_key) values(grp.code,event_id) on conflict do nothing;
  if not found then return; end if;
  req:=net.http_post(url:=hook,headers:='{"Content-Type":"application/json"}'::jsonb,
    body:=jsonb_build_object('username','IPON','allowed_mentions',jsonb_build_object('parse','[]'::jsonb),
    'content',format('🎰 **Week %s raffle** starts <t:%s:R> · https://ipon-system-seven.vercel.app',n,extract(epoch from dates[n])::bigint)));
  update ipon.discord_events set request_id=req where group_code=grp.code and event_key=event_id;
end $$;

-- Score by scheduled deadline month so every ticket has had its full payment window.
create or replace function ipon.monthly_mvp() returns void
language plpgsql security definer set search_path='' as $$
declare dates timestamptz[]; month_end timestamp:=date_trunc('month',now() at time zone 'Asia/Manila');
  period text:=to_char(month_end-interval '1 month','YYYY-MM'); winners text; score int;
begin
  select ipon.timeline(grp.*) into dates from ipon.groups grp where grp.code=ipon.discord_target();
  with scores as (
    select m.id,m.label,count(*) points from ipon.active_discord_members m join ipon.draws d on d.uid=m.id
    where d.saved<dates[d.week+1] and dates[d.week+1] at time zone 'Asia/Manila'>=month_end-interval '1 month'
      and dates[d.week+1] at time zone 'Asia/Manila'<month_end group by m.id,m.label
  ) select string_agg(label,', ' order by label),max(points) into winners,score from scores where points=(select max(points) from scores);
  if winners is null then return; end if;
  perform ipon.community_post('achievements','mvp:'||period,jsonb_build_object('title','👑 Monthly MVP · '||period,
    'color',16763904,'description',format('**%s** · %s on-time payments each',winners,score)));
end $$;
revoke all on function ipon.draw_countdown(),ipon.monthly_mvp(),ipon.group_rewards() from public,anon,authenticated;
select cron.schedule('ipon-draw-countdown','* * * * *','select ipon.draw_countdown()');
select cron.schedule('ipon-monthly-mvp','0 1 1 * *','select ipon.monthly_mvp()');
notify pgrst,'reload schema';
commit;
