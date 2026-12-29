-- Run after the two IPON migrations. Configure the two secrets in Supabase Vault.
begin;
create extension if not exists pg_net;
create extension if not exists supabase_vault;

create or replace function ipon.notify_discord()
returns trigger language plpgsql security definer set search_path='' as $$
declare
  hook text;
  target text;
  action text;
begin
  if tg_op='UPDATE' then
    if old.saved is not null or new.saved is null then return new; end if;
    action := 'A member confirmed their deposit.';
  else
    action := 'A member drew a ticket.';
  end if;

  select trim(decrypted_secret) into target from vault.decrypted_secrets
    where name='ipon_discord_group_code';
  if not exists(select from ipon.members where id=new.uid and g=upper(target)) then
    return new;
  end if;
  select trim(decrypted_secret) into hook from vault.decrypted_secrets
    where name='ipon_discord_webhook';
  if hook is null or hook !~ '^https://discord[.]com/api/webhooks/[0-9]+/[A-Za-z0-9_-]+$' then
    return new;
  end if;

  perform net.http_post(
    url := hook,
    headers := '{"Content-Type":"application/json"}'::jsonb,
    body := jsonb_build_object(
      'username','IPON',
      'allowed_mentions',jsonb_build_object('parse','[]'::jsonb),
      'content',format('**IPON | Week %s** %s <https://ipon-system-seven.vercel.app>',new.week,action)
    )
  );
  return new;
exception when others then
  -- Keep savings available if queueing fails. Never log the webhook URL.
  raise warning 'IPON notification queue failed (%)',sqlstate;
  return new;
end $$;
revoke all on function ipon.notify_discord() from public,anon,authenticated;
drop trigger if exists discord_activity on ipon.draws;
create trigger discord_activity after insert or update of saved on ipon.draws
for each row execute function ipon.notify_discord();
commit;

