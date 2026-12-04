-- TMC-UPD-20261204-C, C6 stage 2: email alerts that open straight in the TMC Admin phone app.
--
-- The owner already gets an email (private.mail_owners, sent through Resend by the "notify" function) for new
-- applications, documents received, applications sent back, adverts waiting, reported adverts, new messages and
-- complaints, complaint reminders, new business accounts and failed dealer payments. Their button now opens the
-- item itself in the app (/admin/#...), so one tap from the email shows it, ready to approve or reject.
-- Two things that had no email get one: a refund that is now due, and a business top-up sent by bank transfer.
-- Other emails to the owner (demo requests, plan changes, name changes, sign-ups started) keep their old links.

-- ---------- 1. the link in the owner's email ----------
create or replace function private.admin_app_link(p_kind text, p_ref text, p_link text)
returns text language sql immutable set search_path to '' as $$
  select case
    when p_kind in ('staff_new_application', 'staff_resubmitted', 'staff_docs_received')
         and split_part(coalesce(p_ref, ''), ':', 2) ~ '^[0-9a-f-]{36}$'
      then '/admin/#app/' || split_part(p_ref, ':', 2)
    when p_kind in ('staff_advert_waiting', 'staff_advert_reported') then '/admin/#list/ads'
    when p_kind in ('staff_complaint', 'staff_contact', 'staff_complaint_due')
         and split_part(coalesce(p_ref, ''), ':', 2) ~ '^[0-9]+$'
      then '/admin/#msg/' || split_part(p_ref, ':', 2)
    when p_kind = 'business' and coalesce(p_ref, '') like 'bizapply:%'
         and split_part(p_ref, ':', 2) ~ '^[0-9a-f-]{36}$'
      then '/admin/#biz/' || split_part(p_ref, ':', 2)
    when p_kind = 'staff_dealer_pay_failed' and split_part(coalesce(p_ref, ''), ':', 2) ~ '^[0-9a-f-]{36}$'
      then '/admin/#payfail/' || split_part(p_ref, ':', 2)
    when p_kind in ('staff_refund_due') and split_part(coalesce(p_ref, ''), ':', 2) ~ '^[0-9a-f-]{36}$'
      then '/admin/#refund/' || split_part(p_ref, ':', 2)
    when p_kind = 'staff_topup_bank' then '/admin/#list/biz'
    else p_link
  end
$$;
revoke all on function private.admin_app_link(text, text, text) from public, anon, authenticated;

create or replace function private.mail_owners(p_subject text, p_body text, p_link text, p_kind text, p_ref text)
returns void language plpgsql security definer set search_path to '' as $$
declare r record; lnk text := private.admin_app_link(p_kind, p_ref, p_link);
begin
  for r in select u.email from public.staff s join auth.users u on u.id = s.user_id where s.level = 'owner' loop
    perform private.mail(r.email, 'staff', p_subject, p_body, lnk, p_kind, case when p_ref is null then null else p_ref || ':' || r.email end);
  end loop;
end $$;

-- ---------- 2. a refund is now due ----------
create or replace function private.mail_refund_due()
returns trigger language plpgsql security definer set search_path to '' as $$
begin
  -- car wash passes paid by card are refunded by themselves (private.kick_wash_refunds), so no email for those
  if new.refund_status = 'due' and (tg_op = 'INSERT' or old.refund_status is distinct from 'due')
     and not (new.kind = 'Car wash' and new.payment_ref is not null) then
    perform private.mail_owners('Refund due: £' || to_char(coalesce(new.refund_amount, 0), 'FM999,990.00') || ' to ' || coalesce(nullif(new.customer_name, ''), 'a customer'),
      E'A booking was cancelled and the customer is owed a refund.\n\nCustomer: ' || coalesce(new.customer_name, '') ||
      E'\nBooking: ' || coalesce(new.kind, '') || coalesce(' with ' || nullif(new.partner_name, ''), '') ||
      E'\nRefund: £' || to_char(coalesce(new.refund_amount, 0), 'FM999,990.00') ||
      coalesce(E'\nReason: ' || nullif(new.cancel_reason, ''), '') ||
      E'\n\nOpen it in TMC Admin to refund it to their card.',
      '/#admin', 'staff_refund_due', 'refunddue:' || new.id);
  end if;
  return null;
exception when others then return null;  -- an email that fails must never stop a cancellation
end $$;
revoke all on function private.mail_refund_due() from public, anon, authenticated;
drop trigger if exists bookings_refund_due_mail on public.bookings;
create trigger bookings_refund_due_mail after insert or update of refund_status on public.bookings
  for each row execute function private.mail_refund_due();

-- ---------- 3. a business top-up by bank transfer ----------
create or replace function private.mail_topup_bank()
returns trigger language plpgsql security definer set search_path to '' as $$
declare a record;
begin
  if new.method = 'bank' and new.status = 'pending' then
    select name, ref into a from public.business_accounts where id = new.account_id;
    perform private.mail_owners('Bank top-up to check: £' || to_char(coalesce(new.amount, 0), 'FM999,990.00') || ' from ' || coalesce(a.name, 'a business account'),
      coalesce(a.name, 'A business account') || coalesce(' (' || a.ref || ')', '') || E' says it is sending a top-up by bank transfer.\n\nAmount: £' ||
      to_char(coalesce(new.amount, 0), 'FM999,990.00') || coalesce(E'\nPayment reference: ' || nullif(new.ref, ''), '') ||
      E'\n\nWhen the money is in the bank, credit it under Business accounts.',
      '/business.html#staff', 'staff_topup_bank', 'topup:' || new.id);
  end if;
  return null;
exception when others then return null;
end $$;
revoke all on function private.mail_topup_bank() from public, anon, authenticated;
drop trigger if exists business_topups_bank_mail on public.business_topups;
create trigger business_topups_bank_mail after insert on public.business_topups
  for each row execute function private.mail_topup_bank();
