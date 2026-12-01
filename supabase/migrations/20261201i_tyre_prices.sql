-- Tyre fitters' full price list (owner, 1 Dec 2026): call-out in working hours and out of hours, budget / mid-range /
-- premium tyre prices for each rim size 14 to 24 inch, per-tyre fitting, balancing, valve and disposal, puncture repair,
-- run-flat surcharge, locking wheel nut removal (on the day only). Kept in partners.rates:
--   {callout, ooh, hfrom, hto, hdays[0..6, 0 = Sunday], fit, bal, valve, disp, punc, rf, lwn, tp:{b|m|p:{"14".."24": price}}}
-- private.tyre_price() is the same sum as MCtyre.price() on the page. New tyres are now booked straight away when the
-- fitter has priced that size (quotes stay for sizes they have not). details.siteLoc is the garage's map pin.

create or replace function private.tyre_price(r jsonb, o jsonb, p_day date) returns numeric
language plpgsql immutable set search_path = '' as $$
declare n int := greatest(1, least(5, coalesce(nullif(o->>'qty','')::int, 1))); t numeric := 0; u numeric;
  hd jsonb := case when jsonb_typeof(r->'hdays') = 'array' and jsonb_array_length(r->'hdays') > 0 then r->'hdays' else '[1,2,3,4,5,6]'::jsonb end;
  st int; hf int; ht int; ins boolean := true; k text;
  num jsonb := '{}';
begin
  if o->>'job' = 'new' then
    if coalesce(o->>'tier','') not in ('b','m','p') or coalesce(o->>'rim','') !~ '^(1[4-9]|2[0-4])$' then return null; end if;
    u := nullif(r->'tp'->(o->>'tier')->>(o->>'rim'), '')::numeric;
    if u is null or u <= 0 then return null; end if;
    t := t + u * n;
    if coalesce((o->>'rf')::boolean, false) then
      if coalesce(nullif(r->>'rf','')::numeric, 0) <= 0 then return null; end if;
      t := t + (r->>'rf')::numeric * n;
    end if;
  end if;
  if o->>'job' in ('new', 'own') then
    foreach k in array array['fit','bal','valve','disp'] loop
      t := t + greatest(0, coalesce(nullif(r->>k,'')::numeric, 0)) * n;
    end loop;
  elsif o->>'job' = 'punc' then
    if coalesce(nullif(r->>'punc','')::numeric, 0) <= 0 then return null; end if;
    t := t + (r->>'punc')::numeric;
  else return null; end if;
  -- working hours: inside them, the normal call-out (mobile) or the garage is open; outside, out of hours
  if p_day is not null and coalesce(o->>'slot','') ~ '^\d{2}:\d{2}$' then
    st := split_part(o->>'slot', ':', 1)::int * 60 + split_part(o->>'slot', ':', 2)::int;
    hf := coalesce(nullif(split_part(coalesce(r->>'hfrom','08:00'), ':', 1),'')::int, 8) * 60 + coalesce(nullif(split_part(coalesce(r->>'hfrom','08:00'), ':', 2),'')::int, 0);
    ht := coalesce(nullif(split_part(coalesce(r->>'hto','18:00'), ':', 1),'')::int, 18) * 60 + coalesce(nullif(split_part(coalesce(r->>'hto','18:00'), ':', 2),'')::int, 0);
    ins := hd @> to_jsonb(extract(dow from p_day)::int) and st >= hf and st < ht;
  end if;
  if o->>'where' = 'shop' then
    if not ins then return null; end if;
  else
    if ins then t := t + greatest(0, coalesce(nullif(r->>'callout','')::numeric, 0));
    else
      if coalesce(nullif(r->>'ooh','')::numeric, 0) <= 0 then return null; end if;
      t := t + (r->>'ooh')::numeric;
    end if;
  end if;
  return case when t > 0 then round(t, 2) end;
end $$;
revoke all on function private.tyre_price(jsonb, jsonb, date) from public, anon, authenticated;

-- the garage's map pin in the public list
create or replace view public.partner_directory as
 select id, role, sub, name, town, rates,
    jsonb_build_object('svcs', details -> 'svcs', 'motOnly', details -> 'motOnly', 'aeWhere', details -> 'aeWhere',
      'bays', details -> 'bays', 'motBays', details -> 'motBays', 'radius', details -> 'radius', 'types', details -> 'types',
      'plugs', details -> 'plugs', 'kit', details -> 'kit', 'online', online_until is not null and online_until > now(),
      'founding', case when role <> 'dealer' then founder_no else null::integer end,
      'ftop', role <> 'dealer' and founder_no is not null and current_date <= coalesce((select nullif(s.value #>> '{}', '')::date
          from public.app_settings s where s.key = 'founding_top_until'), '2999-12-31'::date),
      'tyreAt', case when role = 'tyres' then coalesce(details -> 'tyreAt', '"mobile"'::jsonb) end,
      'siteAddr', case when role = 'tyres' then details -> 'siteAddr' end,
      'siteLoc', case when role = 'tyres' then private.mc_loc(details -> 'siteLoc') end) as info
   from public.partners
  where status = 'approved';

-- the booking uses it
do $$ declare d text := pg_get_functiondef('public.book_priced(text,uuid,jsonb,text,jsonb,date,text)'::regprocedure);
  o1 text := E'    if opts->>''job'' = ''punc'' then\n      price := (r->>''punc'')::numeric; svc := ''Puncture repair'';\n    elsif opts->>''job'' = ''own'' then\n      n := (opts->>''qty'')::int; if n is null or n not between 1 and 5 then raise exception ''bad_qty''; end if;\n      price := (r->>''fit'')::numeric * n; svc := ''Tyre fitting (your own tyres)'';\n    else raise exception ''bad_kind''; end if;\n';
  n1 text := E'    if opts->>''job'' in (''new'',''own'') then n := (opts->>''qty'')::int; if n is null or n not between 1 and 5 then raise exception ''bad_qty''; end if; end if;\n    price := private.tyre_price(r, opts, d);\n    svc := case opts->>''job'' when ''punc'' then ''Puncture repair'' when ''own'' then ''Tyre fitting (your own tyres)'' when ''new'' then ''New tyres fitted'' end;\n    if svc is null then raise exception ''bad_kind''; end if;\n';
  o2 text := E'''site'', nullif(left(btrim(coalesce(g.details->>''siteAddr'','''')), 200), '''')';
  n2 text := E'''site'', nullif(left(btrim(coalesce(g.details->>''siteAddr'','''')), 200), ''''), ''siteLoc'', private.mc_loc(g.details->''siteLoc'')';
begin
  if position('tyre_price' in d) > 0 then return; end if;
  if position(o1 in d) = 0 or position(o2 in d) = 0 then raise exception 'book_priced: tyre branch not found'; end if;
  execute replace(replace(d, o1, n1), o2, n2);
end $$;
