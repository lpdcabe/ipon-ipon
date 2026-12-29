begin;
create table ipon.access_list (
  email text primary key,
  added_at timestamptz not null default now()
);
alter table ipon.access_list enable row level security;
revoke all on ipon.access_list from public,anon,authenticated;

-- Preserve existing confirmed participants.
insert into ipon.access_list(email)
select distinct lower(u.email) from auth.users u join ipon.members m on m.id=u.id
where u.email_confirmed_at is not null and lower(u.email)<>'lpdcabe@gmail.com';

alter function public.ipon_action(text,text,integer) set schema ipon;
revoke all on function ipon.ipon_action(text,text,integer) from public,anon,authenticated;

create function public.ipon_action(op text, entry text default null, ticket integer default null)
returns jsonb language plpgsql security definer set search_path='' as $$
declare
  account text;
  owner boolean;
  address text := lower(trim(entry));
  result jsonb;
begin
  select lower(email) into account from auth.users
    where id=auth.uid() and email_confirmed_at is not null;
  if account is null then raise exception 'Confirm your email before signing in.'; end if;
  owner := account='lpdcabe@gmail.com';
  if not owner and not exists(select from ipon.access_list where email=account) then
    raise exception 'Ask the IPON admin to add your email address.';
  end if;
  if op in ('allow','remove') then
    if not owner then raise exception 'Admin access required.'; end if;
    if address is null or length(address)>254 or address !~ '^[^@[:space:]]+@[^@[:space:]]+[.][^@[:space:]]+$' then
      raise exception 'Enter a valid email address.';
    end if;
    if address=account then raise exception 'The admin account is already active.'; end if;
    if op='allow' then
      insert into ipon.access_list(email) values(address) on conflict do nothing;
    else
      delete from ipon.access_list where email=address;
    end if;
    op:='state';
  end if;
  result:=ipon.ipon_action(op,entry,ticket);
  if owner then
    result:=result || jsonb_build_object('adminEmails',coalesce(
      (select jsonb_agg(email order by email) from ipon.access_list),'[]'::jsonb));
  end if;
  return result;
end $$;
revoke all on function public.ipon_action(text,text,integer) from public,anon;
grant execute on function public.ipon_action(text,text,integer) to authenticated;
commit;
