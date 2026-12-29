-- Install after Discord and free rerolls. Only future draws trigger a recap.
begin;
create or replace function ipon.weekly_recap() returns trigger
language plpgsql security definer set search_path='' as $$
declare
  team text;
  title_text text;
  hook text;
  event_id text:='weekly-recap:'||new.week;
  roster int;
  finished int;
  total bigint;
  lines text;
  request bigint;
begin
  select g.code,g.title into team,title_text from ipon.groups g
    join ipon.members m on m.g=g.code where m.id=new.uid for update of g;
  if team is null or team is distinct from ipon.discord_target() then return new; end if;
  select count(*),count(d.uid),sum(d.amount),
    string_agg(format('%s - **₱%s**%s',
      coalesce(nullif(trim(regexp_replace(m.name,'[^[:alnum:] .-]','','g')),''),'Member'),
      to_char(d.amount,'FM9,990'),
      case when f.replacement=d.amount then ' (free reroll)' else '' end),
      chr(10) order by d.amount desc,m.name,m.id)
    into roster,finished,total,lines
  from ipon.members m join auth.users u on u.id=m.id
    left join ipon.draws d on d.uid=m.id and d.week=new.week
    left join ipon.free_draw_log f on f.member_id=m.id and f.week=new.week
  where m.g=team and u.email_confirmed_at is not null
    and (lower(u.email)='lpdcabe@gmail.com' or exists(
      select from ipon.access_list a where a.email=lower(u.email)));
  if roster<2 or finished<>roster then return new; end if;
  hook:=ipon.discord_hook('draw');
  if hook is null or hook !~ '^https://discord[.]com/api/webhooks/[0-9]+/[A-Za-z0-9_-]+$' then return new; end if;
  insert into ipon.discord_events(group_code,event_key) values(team,event_id) on conflict do nothing;
  if not found then return new; end if;
  request:=net.http_post(url:=hook,headers:='{"Content-Type":"application/json"}'::jsonb,
    body:=jsonb_build_object('username','IPON','allowed_mentions',jsonb_build_object('parse','[]'::jsonb),
      'embeds',jsonb_build_array(jsonb_build_object(
        'title',format('Week %s | Raffle results - %s of %s',new.week,finished,roster),
        'description',lines,'color',10181046,'url','https://ipon-system-seven.vercel.app',
        'fields',jsonb_build_array(jsonb_build_object('name','Total drawn','value','₱'||to_char(total,'FM999,999,990'))),
        'footer',jsonb_build_object('text',title_text||' | Weekly raffle recap')))));
  update ipon.discord_events set request_id=request where group_code=team and event_key=event_id;
  return new;
exception when others then
  raise warning 'Weekly recap unavailable (%)',sqlstate;
  return new;
end $$;
revoke all on function ipon.weekly_recap() from public,anon,authenticated;
drop trigger if exists weekly_recap on ipon.draws;
create trigger weekly_recap after insert on ipon.draws for each row execute function ipon.weekly_recap();
commit;
select exists(select from pg_trigger where tgrelid='ipon.draws'::regclass and tgname='weekly_recap') as recap_installed;
