-- 30 Nov 2026. MOBILE MECHANICS AND TYRE FITTERS ARE BOOKED BY FIXED QUOTE (owner's decision).
-- The pay-now prices for these on the page are sample figures, so no money is taken against them any more. The
-- customer asks up to 3 approved partners for a fixed price (quote_jobs), compares them in My account and pays when
-- accepting one (accept_quote, already checked against the card payment). This widens the quote system, which was
-- bodywork and auto electricians only, to kinds 'mechanic' and 'tyres'.
alter table public.quote_jobs drop constraint if exists quote_jobs_kind_check;
alter table public.quote_jobs add constraint quote_jobs_kind_check check (kind = any (array['body','autoelec','mechanic','tyres']));

create or replace function private.quote_job_fill() returns trigger
language plpgsql security definer set search_path = '' as $fn$
declare n int;
begin
  new.customer_id := (select auth.uid());
  new.status := 'open'; new.booking_id := null;
  new.partner_ids := (select array_agg(distinct x) from unnest(new.partner_ids) x);
  if new.partner_ids is null or array_length(new.partner_ids,1) not between 1 and 3 then raise exception 'pick_1_to_3'; end if;
  select count(*) into n from public.partners p where p.id = any(new.partner_ids) and p.status = 'approved'
    and ((new.kind = 'body' and p.role = 'body')
      or (new.kind = 'autoelec' and p.role = 'mechanic' and p.sub = 'autoelec')
      or (new.kind = 'mechanic' and p.role = 'mechanic' and coalesce(p.sub, '') <> 'autoelec')
      or (new.kind = 'tyres' and p.role = 'tyres'));
  if n <> array_length(new.partner_ids,1) then raise exception 'bad_partner'; end if;
  new.service := left(new.service, 200); new.summary := left(coalesce(new.summary,''), 2000);
  return new;
end $fn$;

-- accept_quote: the booking's kind now follows the quote's kind (the rest is unchanged)
do $do$
declare d text; a text := $a$case when j.kind = 'body' then 'Bodywork' else 'Auto electrics' end$a$;
begin
  d := pg_get_functiondef('public.accept_quote(uuid,date,text,text)'::regprocedure);
  if (length(d) - length(replace(d, a, ''))) / length(a) <> 1 then raise exception 'accept_quote: expected text not found exactly once'; end if;
  execute replace(d, a, $b$case j.kind when 'body' then 'Bodywork' when 'mechanic' then 'Mechanic' when 'tyres' then 'Tyres' else 'Auto electrics' end$b$);
end $do$;
