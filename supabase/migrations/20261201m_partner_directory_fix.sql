-- FIX (1 Dec 2026, 18:35): 20261201i called private.mc_loc() inside public.partner_directory. Visitors cannot run
-- functions in the private schema, so from 17:21 the whole partner list was refused (HTTP 403) and the site showed only
-- the sample partners, for every trade. The garage pin is now checked inline, with nothing visitors cannot run.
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
      'siteLoc', case when role = 'tyres' and jsonb_typeof(details -> 'siteLoc' -> 'lat') = 'number' and jsonb_typeof(details -> 'siteLoc' -> 'lng') = 'number'
          and (details -> 'siteLoc' ->> 'lat')::float8 between 49 and 61 and (details -> 'siteLoc' ->> 'lng')::float8 between -9 and 2
        then jsonb_build_object('lat', round((details -> 'siteLoc' ->> 'lat')::numeric, 5), 'lng', round((details -> 'siteLoc' ->> 'lng')::numeric, 5)) end) as info
   from public.partners
  where status = 'approved';
