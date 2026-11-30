-- 30 Nov 2026. APPLIED. A weekly payout line remembers whether the partner had agreed to self-billing when it was built.
-- A partner who agreed afterwards still showed "no self-billing agreement" on that line and could not be paid by Stripe.
-- Now agreeing (or withdrawing) also updates that partner's lines that are not yet paid and not being sent.
do $mig$
declare src text; anchor text := 'update public.partners set self_billing = sbj where id = (select auth.uid());'; n int;
begin
  select pg_get_functiondef(p.oid) into src from pg_proc p join pg_namespace ns on ns.oid = p.pronamespace
   where ns.nspname = 'public' and p.proname = 'set_self_billing';
  if position('sb_agreed' in src) > 0 then return; end if;
  n := (length(src) - length(replace(src, anchor, ''))) / length(anchor);
  if n <> 1 then raise exception 'anchor found % times', n; end if;
  execute replace(src, anchor, anchor || E'\n  update public.payouts set sb_agreed = (sbj is not null)\n   where partner_id = (select auth.uid()) and status in (''due'',''held'') and stripe_transfer is null and paying_at is null;');
end $mig$;
