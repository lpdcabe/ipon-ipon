create schema if not exists ipon;
revoke all on schema ipon from public, anon, authenticated;

create table ipon.groups (
  code text primary key default upper(left(replace(gen_random_uuid()::text,'-',''),12)),
  title text not null check (length(title) between 1 and 60),
  starts date
);
create table ipon.members (
  id uuid primary key references auth.users(id) on delete cascade,
  name text not null,
  g text references ipon.groups(code)
);
create table ipon.draws (
  uid uuid references ipon.members(id) on delete cascade,
  week integer check(week between 1 and 52),
  amount integer not null check(amount between 20 and 1040 and amount % 20=0),
  drawn timestamptz not null default now(),
  saved timestamptz,
  primary key(uid,week), unique(uid,amount)
);
alter table ipon.groups enable row level security;
alter table ipon.members enable row level security;
alter table ipon.draws enable row level security;

create function public.ipon_action(op text, entry text default null, ticket integer default null)
returns jsonb language plpgsql security definer set search_path='' as $$
declare
  who uuid := auth.uid();
  me ipon.members;
  team ipon.groups;
  today date := (now() at time zone 'Asia/Manila')::date;
  active_week int := 0;
  next_week int;
  roster jsonb;
begin
  if who is null then raise exception 'Sign in first.'; end if;
  insert into ipon.members(id,name)
    select id,coalesce(nullif(left(trim(raw_user_meta_data->>'name'),30),''),'Saver')
    from auth.users where id=who on conflict do nothing;
  select * into strict me from ipon.members where id=who for update;
  if op in ('create','join') then
    if me.g is not null then raise exception 'Already in a group.'; end if;
    if op='create' then
      if coalesce(length(trim(entry)),0) not between 1 and 60 then raise exception 'Enter a group name.'; end if;
      insert into ipon.groups(title) values(trim(entry)) returning * into team;
    else
      select * into team from ipon.groups where code=upper(trim(entry)) for update;
      if not found then raise exception 'Unknown invite code.'; end if;
      if today>=team.starts+364 then raise exception 'Challenge has ended.'; end if;
      if team.starts is null and exists(select from ipon.members where g=team.code) then
        update ipon.groups set starts=today+((7-extract(dow from today)::int)%7) where code=team.code;
      end if;
    end if;
    update ipon.members set g=team.code where id=who returning * into me;
  end if;
  if me.g is null then return jsonb_build_object('u',me); end if;
  select * into team from ipon.groups where code=me.g;
  if team.starts<=today then active_week:=least(52,1+(today-team.starts)/7); end if;
  if op='draw' then
    select count(*)+1 into next_week from ipon.draws where uid=who;
    if ticket is distinct from next_week or next_week>active_week then
      raise exception 'Draw unavailable. Refresh your tickets.';
    end if;
    insert into ipon.draws(uid,week,amount)
      select who,ticket,n*20 from generate_series(1,52) n
      where not exists(select from ipon.draws where uid=who and amount=n*20)
      order by random() limit 1;
  elsif op='save' then
    update ipon.draws set saved=now() where uid=who and week=ticket and saved is null;
  end if;
  select jsonb_agg(jsonb_build_object('id',m.id,'name',m.name,'draws',
    coalesce((select jsonb_agg(to_jsonb(d)-'uid' order by d.week) from ipon.draws d where d.uid=m.id),'[]'::jsonb))
    order by m.name,m.id) into roster from ipon.members m where m.g=me.g;
  return jsonb_build_object('u',me,'g',team,'week',active_week,'members',roster);
end $$;
revoke all on function public.ipon_action(text,text,integer) from public,anon;
grant execute on function public.ipon_action(text,text,integer) to authenticated;
