-- 30 Nov 2026. APPLIED.
-- 1. An owner can refund the fee of a job advert that has been taken down (Admin > Job adverts). It is a choice, not
--    automatic: an advert taken down for breaking the rules need not be refunded. Used by the "pay-refund" function
--    with { job: "<id>" }: hold -> Stripe refund -> undo if Stripe says no. One refund per advert.
-- 2. Staff can list dealer invoices (Admin > Card payments) to reprint one for a dealer.
alter table public.job_ads add column if not exists fee_refunded_at timestamptz;
alter table public.job_ads add column if not exists fee_refunded numeric;

create or replace function public.pay_srv_refund_job_hold(p_job uuid, p_staff uuid) returns jsonb
language plpgsql security definer set search_path to '' as $$
declare j public.job_ads; pay public.payments; amt numeric;
begin
  if not exists (select 1 from public.staff s where s.user_id = p_staff and s.level = 'owner') then raise exception 'not_owner'; end if;
  select * into j from public.job_ads where id = p_job for update;
  if not found then raise exception 'job_not_found'; end if;
  if j.status <> 'removed' then raise exception 'job_not_removed'; end if;
  if j.fee_refunded_at is not null then raise exception 'already_refunded'; end if;
  if j.payment_ref is null then raise exception 'no_card_payment'; end if;
  select * into pay from public.payments where ref = j.payment_ref and user_id = j.owner for update;
  if not found then raise exception 'no_card_payment'; end if;
  if pay.status <> 'paid' or pay.stripe_pi is null then raise exception 'payment_not_paid'; end if;
  amt := least(11.99, pay.spent - pay.refunded);
  if amt <= 0 then raise exception 'nothing_left'; end if;
  update public.payments set refunded = refunded + amt,
    used_for = left(concat_ws('; ', nullif(used_for, ''), 'Refunded ' || amt || ' (job advert taken down)'), 400) where id = pay.id;
  insert into public.payment_uses (payment_id, amount, what) values (pay.id, amt, left('Refunded to the card: job advert taken down: ' || j.title, 200));
  update public.job_ads set fee_refunded_at = now(), fee_refunded = amt where id = j.id;
  return jsonb_build_object('id', pay.id, 'ref', pay.ref, 'stripe_pi', pay.stripe_pi, 'amount', amt,
    'refunded_total', pay.refunded + amt, 'livemode', pay.livemode, 'job', j.id, 'title', j.title, 'email', private.user_email(j.owner));
end $$;

create or replace function public.pay_srv_refund_job_undo(p_job uuid, p_ref text, p_amount numeric) returns void
language plpgsql security definer set search_path to '' as $$
declare pay public.payments;
begin
  select * into pay from public.payments where ref = upper(btrim(coalesce(p_ref, ''))) for update;
  if not found or p_amount is null or p_amount <= 0 or pay.refunded < p_amount then return; end if;
  update public.payments set refunded = refunded - p_amount where id = pay.id;
  insert into public.payment_uses (payment_id, amount, what) values (pay.id, -p_amount, 'Refund did not go through: put back');
  update public.job_ads set fee_refunded_at = null, fee_refunded = null where id = p_job;
end $$;

-- tell the partner once the refund has really gone
create or replace function public.pay_srv_refund_job_done(p_job uuid) returns void
language plpgsql security definer set search_path to '' as $$
declare j public.job_ads;
begin
  select * into j from public.job_ads where id = p_job;
  if not found or j.fee_refunded_at is null then return; end if;
  perform private.mail(private.user_email(j.owner), 'partner', 'Refund for your job advert: ' || j.title,
    E'Hello,\n\nWe have refunded the £' || to_char(j.fee_refunded, 'FM990.00') || ' fee for your job advert "' || j.title ||
    E'" to the card you paid with. It usually shows in 5 to 10 working days.\n\nThe Motoring Central',
    '/#jobs', 'job_refunded', 'jobrefund:' || j.id);
end $$;

revoke all on function public.pay_srv_refund_job_hold(uuid, uuid), public.pay_srv_refund_job_undo(uuid, text, numeric), public.pay_srv_refund_job_done(uuid) from public, anon, authenticated;
grant execute on function public.pay_srv_refund_job_hold(uuid, uuid), public.pay_srv_refund_job_undo(uuid, text, numeric), public.pay_srv_refund_job_done(uuid) to service_role;

-- staff_jobs also says whether the fee was refunded
do $mig$
declare src text; anchor text := E'''payment_ref'', j.payment_ref,'; n int;
begin
  select pg_get_functiondef(p.oid) into src from pg_proc p join pg_namespace ns on ns.oid = p.pronamespace where ns.nspname = 'public' and p.proname = 'staff_jobs';
  if position('fee_refunded' in src) > 0 then return; end if;
  n := (length(src) - length(replace(src, anchor, ''))) / length(anchor);
  if n <> 1 then raise exception 'staff_jobs anchor found % times', n; end if;
  execute replace(src, anchor, anchor || E' ''fee_refunded'', j.fee_refunded, ''fee_refunded_at'', j.fee_refunded_at,');
end $mig$;

-- dealer invoices for staff, newest first
create or replace function public.staff_dealer_invoices() returns jsonb
language plpgsql stable security definer set search_path to '' as $$
begin
  if not (select private.is_staff()) then raise exception 'not_staff'; end if;
  return (select coalesce(jsonb_agg(x order by d desc), '[]'::jsonb) from (
    select pay.paid_at d, jsonb_build_object('invoice_no', i.invoice_no, 'date', pay.paid_at,
      'what', case when pay.kind = 'dealer_month' then coalesce(nullif(pay.descr, ''), 'Dealer plan: one month')
                   else coalesce((select u.what from public.payment_uses u where u.payment_id = pay.id and u.what like 'Yearly % plan,%' limit 1), 'Dealer plan: one year') end,
      'period', pay.used_for, 'total', pay.amount, 'net', round(pay.amount / 1.2, 2), 'vat', pay.amount - round(pay.amount / 1.2, 2),
      'refunded', coalesce(pay.refunded, 0), 'ref', pay.ref,
      'dealer', jsonb_build_object('name', p.name, 'town', p.town, 'email', p.email)) x
    from private.dealer_invoices i join public.payments pay on pay.id = i.payment_id join public.partners p on p.id = pay.user_id
    order by pay.paid_at desc limit 300) q);
end $$;
revoke all on function public.staff_dealer_invoices() from public, anon;
grant execute on function public.staff_dealer_invoices() to authenticated;
