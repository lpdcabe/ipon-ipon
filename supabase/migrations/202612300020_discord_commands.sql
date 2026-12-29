-- Run after 019. Only the server-side Discord interaction handler can call this RPC.
begin;
create table if not exists ipon.discord_actions(interaction text primary key,created timestamptz default now());
revoke all on ipon.discord_actions from public,anon,authenticated;

create or replace function public.ipon_command(actor text,interaction text,command_name text,
  ticket integer default null,partner text default null)
returns jsonb language plpgsql security definer set search_path='' as $$
declare
  who uuid; other_id uuid; grp ipon.groups; mine int; theirs int; reply text; result jsonb;
  msg jsonb; members jsonb; prior text:=current_setting('request.jwt.claim.sub',true);
begin
  select id into who from ipon.active_discord_members where snowflake=actor;
  if who is null then raise exception 'Ask your IPON admin to link your Discord ID to an active member.'; end if;
  select * into strict grp from ipon.groups where code=ipon.discord_target() for update;
  if command_name in ('draw','reroll','swap') then
    insert into ipon.discord_actions(interaction) values(interaction) on conflict do nothing;
    if not found then raise exception 'Already processed. Check your tickets in IPON.'; end if;
    if command_name='draw' then
      select count(*)+1 into ticket from ipon.draws where uid=who;
    else
      select amount into mine from ipon.draws where uid=who and week=ticket and saved is null;
      if mine is null then raise exception 'Choose a week with an unpaid ticket.'; end if;
      msg:=jsonb_build_object('amount',mine);
      if command_name='swap' then
        select id into other_id from ipon.active_discord_members where snowflake=partner;
        select amount into theirs from ipon.draws where uid=other_id and week=ticket and saved is null;
        if theirs is null then raise exception 'Select a linked member with an unpaid ticket for this week.'; end if;
        msg:=msg||jsonb_build_object('uid',other_id,'requested',theirs);
      end if;
    end if;
    -- Bind only the admin-linked account for this transaction and reuse IPON's checks.
    perform set_config('request.jwt.claim.sub',who::text,true);
    result:=public.ipon_action(case when command_name='swap' then 'offer' else command_name end,msg::text,ticket);
    perform set_config('request.jwt.claim.sub',coalesce(prior,''),true);
    select amount into mine from ipon.draws where uid=who and week=ticket;
    reply:=format('Week %s · ₱%s',ticket,mine)||case command_name
      when 'swap' then format(' ↔ ₱%s · Request sent. Your partner can accept or decline in IPON.',theirs)
      when 'reroll' then format(' · %s rerolls left',result->>'rerollsLeft') else ' · Draw complete' end;
    select jsonb_agg(jsonb_build_object('id',id)) into members from ipon.members where g=grp.code;
  elsif command_name='pay' then reply:='Pay your tickets in IPON · https://ipon-system-seven.vercel.app/?tab=pay';
  elsif command_name='countdown' then
    reply:=case when grp.departure is null then 'Trip date has not been set.'
      when grp.departure<(now() at time zone 'Asia/Manila')::date then 'The trip has started!'
      else format('✈ Vietnam · %s days until %s',grp.departure-(now() at time zone 'Asia/Manila')::date,grp.departure) end;
  elsif command_name in ('balance','group','leaderboard','unpaid') then
    with stats as (
      select m.id,m.label,coalesce(sum(d.amount) filter(where d.saved is not null),0)
        +coalesce((select sum(e.amount) from ipon.extras e where e.uid=m.id and e.voided is null),0) saved,
        coalesce(sum(d.amount) filter(where d.saved is null),0) due
      from ipon.active_discord_members m left join ipon.draws d on d.uid=m.id group by m.id,m.label
    )
    select case command_name
      when 'balance' then format('Saved ₱%s · Outstanding ₱%s',max(saved) filter(where id=who),max(due) filter(where id=who))
      when 'group' then format('Group savings · ₱%s of ₱%s · %s members',sum(saved),count(*)*27560,count(*))
      when 'leaderboard' then '🏆 Savings rankings'||chr(10)||string_agg(label||' · ₱'||saved,chr(10) order by saved desc,label)
      else coalesce(string_agg(label||' · ₱'||due,chr(10) order by due desc,label) filter(where due>0),'No outstanding tickets.') end
    into reply from stats;
  else raise exception 'Unknown command.';
  end if;
  return jsonb_build_object('reply',reply,'members',members,'u',jsonb_build_object('id',who));
end $$;
revoke all on function public.ipon_command(text,text,text,integer,text) from public,anon,authenticated;
grant execute on function public.ipon_command(text,text,text,integer,text) to service_role;
notify pgrst,'reload schema';
commit;
