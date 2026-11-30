-- 30 Nov 2026. APPLIED. An invoice for each dealer plan payment (monthly, or the yearly plan).
-- Each paid plan payment gets one invoice number, in order, never reused: MC-2026-00001.
-- The dealer lists and prints them from Set-up > Plan and billing. The page prints "VAT invoice" with our VAT number
-- once it is in Company details; until then it prints a receipt that says it is not a VAT invoice.
create sequence if not exists private.dealer_invoice_seq;
create table if not exists private.dealer_invoices (
  payment_id uuid primary key references public.payments(id) on delete restrict,
  invoice_no text not null unique,
  issued_at timestamptz not null default now()
);
revoke all on private.dealer_invoices from public, anon, authenticated;

-- get the payment's invoice number, making it the first time
create or replace function private.dealer_invoice_no(p_payment uuid) returns text
language plpgsql security definer set search_path to '' as $$
declare n text;
begin
  select invoice_no into n from private.dealer_invoices where payment_id = p_payment;
  if n is not null then return n; end if;
  perform pg_advisory_xact_lock(hashtext('dealer_invoice_no'));
  select invoice_no into n from private.dealer_invoices where payment_id = p_payment;
  if n is not null then return n; end if;
  n := 'MC-' || to_char(now() at time zone 'Europe/London', 'YYYY') || '-' || lpad(nextval('private.dealer_invoice_seq')::text, 5, '0');
  insert into private.dealer_invoices (payment_id, invoice_no) values (p_payment, n);
  return n;
end $$;
revoke all on function private.dealer_invoice_no(uuid) from public, anon, authenticated;

-- which payments are dealer plan payments
create or replace function private.dealer_plan_payment(pay public.payments) returns boolean
language sql stable set search_path to '' as $$
  select pay.status = 'paid' and (pay.kind = 'dealer_month'
    or exists (select 1 from public.payment_uses u where u.payment_id = pay.id and u.what like 'Yearly % plan,%'))
$$;

-- the signed-in dealer's invoices, newest first
create or replace function public.my_dealer_invoices() returns jsonb
language plpgsql security definer set search_path to '' as $$
declare p public.partners; r record;
begin
  select * into p from public.partners where id = (select auth.uid()) and role = 'dealer';
  if not found then raise exception 'not_dealer'; end if;
  -- number any that have none yet, oldest first
  for r in select pay.id from public.payments pay where pay.user_id = p.id and private.dealer_plan_payment(pay)
            and not exists (select 1 from private.dealer_invoices i where i.payment_id = pay.id) order by pay.paid_at asc loop
    perform private.dealer_invoice_no(r.id);
  end loop;
  return jsonb_build_object('dealer', jsonb_build_object('name', p.name, 'town', p.town, 'email', p.email),
    'invoices', (select coalesce(jsonb_agg(x order by d desc), '[]'::jsonb) from (
      select pay.paid_at d, jsonb_build_object('invoice_no', i.invoice_no, 'date', pay.paid_at,
        'what', case when pay.kind = 'dealer_month' then coalesce(nullif(pay.descr, ''), 'Dealer plan: one month')
                     else coalesce((select u.what from public.payment_uses u where u.payment_id = pay.id and u.what like 'Yearly % plan,%' limit 1), 'Dealer plan: one year') end,
        'period', pay.used_for, 'total', pay.amount, 'net', round(pay.amount / 1.2, 2), 'vat', pay.amount - round(pay.amount / 1.2, 2),
        'refunded', coalesce(pay.refunded, 0), 'ref', pay.ref) x
      from public.payments pay join private.dealer_invoices i on i.payment_id = pay.id
      where pay.user_id = p.id and private.dealer_plan_payment(pay)) q));
end $$;
revoke all on function public.my_dealer_invoices() from public, anon;
grant execute on function public.my_dealer_invoices() to authenticated;

-- give the number at the moment of payment, so numbers follow the order payments were taken
do $mig$
declare src text; anchor text; n int;
begin
  select pg_get_functiondef(p.oid) into src from pg_proc p join pg_namespace ns on ns.oid = p.pronamespace where ns.nspname = 'public' and p.proname = 'dealer_srv_charge_done';
  if position('dealer_invoice_no' in src) = 0 then
    anchor := E'insert into public.payment_uses (payment_id, amount, what) values (pay.id, pay.amount, ''Dealer plan: one month'');';
    n := (length(src) - length(replace(src, anchor, ''))) / length(anchor);
    if n <> 1 then raise exception 'charge_done anchor found % times', n; end if;
    execute replace(src, anchor, anchor || E'\n  perform private.dealer_invoice_no(pay.id);');
  end if;
  select pg_get_functiondef(p.oid) into src from pg_proc p join pg_namespace ns on ns.oid = p.pronamespace where ns.nspname = 'public' and p.proname = 'dealer_go_annual';
  if position('dealer_invoice_no' in src) = 0 then
    anchor := E'update public.partners set billing = ''annual'', paid_until = pu, cancel_requested_at = null, ends_at = null where id = p.id;';
    n := (length(src) - length(replace(src, anchor, ''))) / length(anchor);
    if n <> 1 then raise exception 'go_annual anchor found % times', n; end if;
    execute replace(src, anchor, anchor || E'\n  perform private.dealer_invoice_no(pay2.id) from public.payments pay2 where pay2.ref = used and pay2.user_id = p.id;');
  end if;
end $mig$;
