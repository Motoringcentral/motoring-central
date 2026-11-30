-- 30 Nov 2026. APPLIED. A job advert cannot be posted, or edited to, with pay below the legal minimum wage.
-- The rates change every 1 April: update private.job_pay_floor here AND the same figures in index.html (jobFloor).
-- From 1 April 2026: 21 and over £12.71 an hour; 18 to 20 £10.85; under 18 and apprentices £8.00.
-- We cannot know the applicant's age, so the floor is the lowest rate that is legal for anyone, £8.00 an hour.
-- Self-employed work has no minimum wage, so it is not checked. The bottom of the pay range is what is checked.
create or replace function private.job_pay_floor(p_per text, p_hours text) returns numeric
language sql immutable set search_path to '' as $$
  select case
    when p_hours = 'Self-employed' then 0
    when p_per = 'hour' then 8.00
    when p_per = 'day'  then case when p_hours in ('Full time','Apprenticeship') then 60.00 else 32.00 end   -- 7.5 hours, or 4 hours
    when p_per = 'year' then case when p_hours in ('Full time','Apprenticeship') then 15600 else 0 end       -- 37.5 hours x 52 weeks
    else 0 end
$$;

do $mig$
declare src text; anchor text; fn text; n int; lov text; hrs text;
begin
  foreach fn in array array['job_post','job_edit'] loop
    select pg_get_functiondef(p.oid) into src from pg_proc p join pg_namespace ns on ns.oid = p.pronamespace where ns.nspname = 'public' and p.proname = fn;
    if position('pay_too_low' in src) > 0 then continue; end if;
    anchor := E'or greatest(lo, hi) > 1000000 then raise exception ''bad_pay''; end if;';
    n := (length(src) - length(replace(src, anchor, ''))) / length(anchor);
    if n <> 1 then raise exception '% anchor found % times', fn, n; end if;
    execute replace(src, anchor, anchor || E'\n  if (case when lo > 0 then lo else hi end) < private.job_pay_floor(per, left(coalesce(nullif(p->>''h'',''''),''Full time''), 40)) then\n    raise exception ''pay_too_low:%'', private.job_pay_floor(per, left(coalesce(nullif(p->>''h'',''''),''Full time''), 40)); end if;');
  end loop;
end $mig$;
