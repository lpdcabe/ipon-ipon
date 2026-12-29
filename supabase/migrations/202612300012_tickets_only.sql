-- Existing receipts remain reviewable. Only new ticket payments are accepted.
begin;
create or replace function ipon.require_ticket_payment() returns trigger
language plpgsql set search_path='' as $$
begin
  if new.extra<>0 or jsonb_array_length(new.items)=0 then
    raise exception 'Select unpaid tickets only. Extra deposits are disabled.';
  end if;
  return new;
end $$;
revoke all on function ipon.require_ticket_payment() from public,anon,authenticated;
drop trigger if exists ticket_payments_only on ipon.receipts;
create trigger ticket_payments_only before insert on ipon.receipts
  for each row execute function ipon.require_ticket_payment();
commit;
