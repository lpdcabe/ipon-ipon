begin;
create table if not exists ipon.payment_codes (
  team text primary key references ipon.groups(code) on delete cascade,
  image text not null
);
alter table ipon.payment_codes enable row level security;
revoke all on ipon.payment_codes from public,anon,authenticated;

create or replace function public.ipon_payment(op text,entry text default null)
returns jsonb language plpgsql security definer set search_path='' as $$
declare
  account jsonb:=public.ipon_action('state',null,null);
  team_code text:=account#>>'{g,code}';
begin
  if team_code is null then raise exception 'Join a group first.'; end if;
  if op in ('publish','clear') then
    if not coalesce(account ? 'adminEmails',false) then raise exception 'Admin access required.'; end if;
    if op='clear' then
      delete from ipon.payment_codes where team=team_code;
    else
      if entry is null or length(entry)>350000 or entry !~ '^data:image/jpeg;base64,/9j/[a-zA-Z0-9+/]+=*$' then
        raise exception 'Invalid or oversized QR image.';
      end if;
      insert into ipon.payment_codes(team,image) values(team_code,entry)
        on conflict(team) do update set image=excluded.image;
    end if;
  elsif op is distinct from 'read' then raise exception 'Invalid payment action.';
  end if;
  return jsonb_build_object('image',(select image from ipon.payment_codes where team=team_code));
end $$;
revoke all on function public.ipon_payment(text,text) from public,anon;
grant execute on function public.ipon_payment(text,text) to authenticated;
notify pgrst,'reload schema';
commit;
