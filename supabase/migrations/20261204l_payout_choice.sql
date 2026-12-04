-- Partners choose how they are paid (owner, 4 Dec 2026): automatically through Stripe, or by bank transfer from us.
-- Before this, a partner who had not set up Stripe was paid by bank transfer, but there was nowhere to give us the
-- bank details. Now the "Getting paid" card offers both:
--   - Stripe: as before (Stripe's own form; we never see the bank details).
--   - Bank transfer: the partner gives account name, sort code and account number. They are kept in a private table
--     that nobody can read directly. The partner sees only the last 4 digits back. An owner sees them in Admin >
--     Money > Weekly payouts, after typing their password again, then pays by bank and taps Mark paid as before.
-- A partner who chose bank transfer is never paid through Stripe (private.partner_stripe_ready says no), so the
-- automatic Monday run and "Pay with Stripe" leave them out. Every change of bank details is emailed to the partner
-- and to the owners, so a change nobody asked for is noticed.

create table if not exists private.partner_bank (
  partner_id uuid primary key references public.partners(id) on delete cascade,
  method text not null default 'bank' check (method in ('bank', 'stripe')),
  account_name text,
  sort_code text,
  account_number text,
  updated_at timestamptz not null default now(),
  changes int not null default 0
);
revoke all on private.partner_bank from public, anon, authenticated;

-- bank transfer chosen: never paid through Stripe
create or replace function private.partner_stripe_ready(p_partner uuid)
returns boolean language sql stable security definer set search_path to '' as $$
  select coalesce((select s.account_id is not null and s.payouts_enabled and s.transfers_active
                     from private.partner_stripe s where s.partner_id = p_partner), false)
     and not exists (select 1 from private.partner_bank b where b.partner_id = p_partner and b.method = 'bank')
$$;

-- what the partner sees on their "Getting paid" card
create or replace function public.my_payout_account()
returns jsonb language plpgsql stable security definer set search_path to '' as $$
declare p public.partners; s private.partner_stripe; b private.partner_bank;
begin
  select * into p from public.partners where id = (select auth.uid());
  if not found then raise exception 'not_partner'; end if;
  select * into s from private.partner_stripe where partner_id = p.id;
  select * into b from private.partner_bank where partner_id = p.id;
  return jsonb_build_object('applies', p.role <> 'dealer' and p.status = 'approved', 'started', s.account_id is not null,
    'submitted', coalesce(s.details_submitted, false), 'ready', private.partner_stripe_ready(p.id),
    'bank_last4', s.bank_last4, 'needs', s.needs, 'checked_at', s.checked_at,
    'method', coalesce(b.method, 'stripe'),
    'transfer', case when b.account_number is not null then jsonb_build_object(
       'name', b.account_name, 'last4', right(b.account_number, 4), 'updated_at', b.updated_at) end);
end $$;

-- the partner chooses: 'bank' with their details, or 'stripe'
create or replace function public.set_payout_method(p_method text, p_name text default null, p_sort text default null, p_account text default null)
returns jsonb language plpgsql volatile security definer set search_path to '' as $$
declare p public.partners; b private.partner_bank; nm text; sc text; ac text; changed boolean;
begin
  select * into p from public.partners where id = (select auth.uid());
  if not found then raise exception 'not_partner'; end if;
  if p.role = 'dealer' then raise exception 'not_for_dealers'; end if;
  if p_method not in ('bank', 'stripe') then raise exception 'bad_method'; end if;
  select * into b from private.partner_bank where partner_id = p.id;
  if b.partner_id is not null and b.updated_at > now() - interval '1 day' and b.changes >= 5 then raise exception 'too_many'; end if;

  if p_method = 'stripe' then
    if b.partner_id is null then return jsonb_build_object('ok', true); end if;
    update private.partner_bank set method = 'stripe', updated_at = now(),
      changes = case when updated_at > now() - interval '1 day' then changes + 1 else 1 end where partner_id = p.id;
    perform private.mail(p.email, 'partner', 'You will be paid through Stripe',
      E'Hello,\n\nYou chose to be paid through Stripe, our payment provider. Your weekly payouts will go to the bank account you gave Stripe.' ||
      E'\n\nIf you did not make this change, reply to this email straight away.\n\nThe Motoring Central', '/#dashboard', 'payout_method', 'paymethod:' || p.id || ':' || extract(epoch from now())::bigint);
    perform private.mail_owners('Payout choice changed: ' || coalesce(p.name, 'a partner') || ' now Stripe',
      coalesce(p.name, 'A partner') || ' (' || coalesce(p.email, '') || E') chose to be paid through Stripe instead of bank transfer.',
      '/#admin', 'staff_payout_method', 'paymethod:' || p.id || ':' || extract(epoch from now())::bigint);
    return jsonb_build_object('ok', true);
  end if;

  nm := left(btrim(coalesce(p_name, '')), 70);
  sc := regexp_replace(coalesce(p_sort, ''), '[^0-9]', '', 'g');
  ac := regexp_replace(coalesce(p_account, ''), '[^0-9]', '', 'g');
  if length(nm) < 2 then raise exception 'bad_name'; end if;
  if length(sc) <> 6 then raise exception 'bad_sort'; end if;
  if length(ac) <> 8 then raise exception 'bad_account'; end if;
  changed := b.partner_id is null or b.method <> 'bank' or b.account_number is distinct from ac or b.sort_code is distinct from sc or b.account_name is distinct from nm;
  insert into private.partner_bank as x (partner_id, method, account_name, sort_code, account_number, updated_at, changes)
  values (p.id, 'bank', nm, sc, ac, now(), 1)
  on conflict (partner_id) do update set method = 'bank', account_name = nm, sort_code = sc, account_number = ac, updated_at = now(),
    changes = case when x.updated_at > now() - interval '1 day' then x.changes + 1 else 1 end;
  if changed then
    perform private.mail(p.email, 'partner', 'Your bank details for payouts were saved',
      E'Hello,\n\nYou chose to be paid by bank transfer. We saved the account ending ' || right(ac, 4) || ' (' || nm || E').\nWe pay you each week for the week before.' ||
      E'\n\nIf you did not make this change, reply to this email straight away.\n\nThe Motoring Central', '/#dashboard', 'payout_method', 'paymethod:' || p.id || ':' || extract(epoch from now())::bigint);
    perform private.mail_owners('Bank details changed: ' || coalesce(p.name, 'a partner'),
      coalesce(p.name, 'A partner') || ' (' || coalesce(p.email, '') || E') will be paid by bank transfer, to the account ending ' || right(ac, 4) || '.' ||
      case when b.account_number is not null and b.account_number <> ac then E'\n\nThis REPLACES the account ending ' || right(b.account_number, 4) || E'. If this looks wrong, check with the partner by phone before paying.' else '' end,
      '/#admin', 'staff_payout_method', 'paymethod:' || p.id || ':' || extract(epoch from now())::bigint);
  end if;
  return jsonb_build_object('ok', true, 'last4', right(ac, 4));
end $$;
revoke all on function public.set_payout_method(text, text, text, text) from public, anon;
grant execute on function public.set_payout_method(text, text, text, text) to authenticated;

-- an owner sees the full details to pay by bank (password again first)
create or replace function public.staff_payout_bank(p_partner uuid)
returns jsonb language plpgsql volatile security definer set search_path to '' as $$
declare b private.partner_bank;
begin
  if not (select private.is_owner()) then raise exception 'not_owner'; end if;
  perform private.need_recheck();
  select * into b from private.partner_bank where partner_id = p_partner;
  if b.partner_id is null or b.method <> 'bank' or b.account_number is null then return jsonb_build_object('method', coalesce(b.method, 'none')); end if;
  return jsonb_build_object('method', 'bank', 'name', b.account_name,
    'sort', substr(b.sort_code, 1, 2) || '-' || substr(b.sort_code, 3, 2) || '-' || substr(b.sort_code, 5, 2),
    'account', b.account_number, 'updated_at', b.updated_at);
end $$;
revoke all on function public.staff_payout_bank(uuid) from public, anon;
grant execute on function public.staff_payout_bank(uuid) to authenticated;
