-- 29 Nov 2026: the Admin console's "To do today" list had no line for business accounts, so a new application
-- (or a bank transfer waiting to be matched) could sit unseen under Money > Business accounts.
-- staff_counts() now also returns: business (accounts waiting to be checked) and business_topups (bank transfers
-- waiting to be matched). Everything else is unchanged.
create or replace function public.staff_counts() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
begin
  if not (select private.is_staff()) then raise exception 'not_staff'; end if;
  return jsonb_build_object(
    'refunds', (select count(*) from public.bookings where refund_status = 'due'),
    'refunds_total', (select coalesce(sum(refund_amount), 0) from public.bookings where refund_status = 'due'),
    'messages', (select count(*) from public.contact_messages where kind = 'message' and status in ('new','in_progress','escalated')),
    'complaints', (select count(*) from public.contact_messages where kind = 'complaint' and status in ('new','in_progress','escalated')),
    'complaints_late', (select count(*) from public.contact_messages where kind = 'complaint' and status in ('new','in_progress','escalated') and respond_by < current_date),
    'lessons_unpaid', (select count(*) from public.bookings where kind = 'Driving lesson' and status = 'confirmed' and details->>'unpaid' = 'true'),
    'demos', (select count(*) from public.demo_requests where status = 'new'),
    'business', (select count(*) from public.business_accounts where status = 'pending'),
    'business_topups', (select count(*) from public.business_topups where status = 'pending' and method = 'bank'));
end $$;
