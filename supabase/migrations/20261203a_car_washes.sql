-- HAND CAR WASHES join the network (owner, 3 Dec 2026, stage 1 of 3). New partner trade 'carwash': a fixed site with
-- its own price list (rates.w = [{n: wash name, p: [small, medium, large or 4x4, van]}]), a site address and map pin,
-- a worker declaration (details.workers), and an optional Responsible Car Wash Scheme membership (details.rcws).
-- 10 founding places like every other trade. Drivers paying in the app (wash passes) and fleets come in stages 2 and 3.
alter table public.partners drop constraint if exists partners_role_check;
alter table public.partners add constraint partners_role_check
  check (role = any (array['mechanic','recovery','evcharge','body','tyres','valet','dealer','instructor','carwash']));

do $$ declare d text;
begin
  d := pg_get_functiondef('public.handle_new_user()'::regprocedure);
  if position('''carwash''' in d) = 0 then
    if position(E'''valet'',''dealer'',''instructor'')' in d) = 0 then raise exception 'handle_new_user: role list not found'; end if;
    execute replace(d, E'''valet'',''dealer'',''instructor'')', E'''valet'',''dealer'',''instructor'',''carwash'')');
  end if;
  d := pg_get_functiondef('public.founding_places()'::regprocedure);
  if position('''carwash''' in d) = 0 then
    if position(E'''tyres'',''instructor'']' in d) = 0 then raise exception 'founding_places: list not found'; end if;
    execute replace(d, E'''tyres'',''instructor'']', E'''tyres'',''instructor'',''carwash'']');
  end if;
  d := pg_get_functiondef('private.role_label(text,text)'::regprocedure);
  if position('carwash' in d) = 0 then
    execute replace(d, E'    when p_role = ''instructor'' then ''driving instructor''', E'    when p_role = ''instructor'' then ''driving instructor''\n    when p_role = ''carwash'' then ''hand car wash''');
  end if;
  d := pg_get_functiondef('public.set_work_area(jsonb)'::regprocedure);
  if position('''carwash''' in d) = 0 then
    if position(E'role in (''mechanic'',''valet'',''body'',''tyres'')' in d) = 0 then raise exception 'set_work_area: list not found'; end if;
    execute replace(d, E'role in (''mechanic'',''valet'',''body'',''tyres'')', E'role in (''mechanic'',''valet'',''body'',''tyres'',''carwash'')');
  end if;
  d := pg_get_functiondef('public.partners_near(double precision,double precision)'::regprocedure);
  if position('''carwash''' in d) = 0 then
    if position(E'p.role in (''mechanic'',''valet'',''body'',''tyres'')' in d) = 0 then raise exception 'partners_near: list not found'; end if;
    execute replace(d, E'p.role in (''mechanic'',''valet'',''body'',''tyres'')', E'p.role in (''mechanic'',''valet'',''body'',''tyres'',''carwash'')');
  end if;
end $$;

-- the public list of approved partners shows a car wash's site address and pin, and its scheme badge
create or replace view public.partner_directory as
 select id, role, sub, name, town, rates,
    jsonb_build_object('svcs', details -> 'svcs', 'motOnly', details -> 'motOnly', 'aeWhere', details -> 'aeWhere',
      'bays', details -> 'bays', 'motBays', details -> 'motBays', 'radius', details -> 'radius', 'types', details -> 'types',
      'plugs', details -> 'plugs', 'kit', details -> 'kit', 'online', online_until is not null and online_until > now(),
      'founding', case when role <> 'dealer' then founder_no else null::integer end,
      'ftop', role <> 'dealer' and founder_no is not null and current_date <= coalesce((select nullif(s.value #>> '{}', '')::date
          from public.app_settings s where s.key = 'founding_top_until'), '2999-12-31'::date),
      'tyreAt', case when role = 'tyres' then coalesce(details -> 'tyreAt', '"mobile"'::jsonb) end,
      'siteAddr', case when role in ('tyres','carwash') then details -> 'siteAddr' end,
      'siteLoc', case when role in ('tyres','carwash') and jsonb_typeof(details -> 'siteLoc' -> 'lat') = 'number' and jsonb_typeof(details -> 'siteLoc' -> 'lng') = 'number'
          and (details -> 'siteLoc' ->> 'lat')::float8 between 49 and 61 and (details -> 'siteLoc' ->> 'lng')::float8 between -9 and 2
        then jsonb_build_object('lat', round((details -> 'siteLoc' ->> 'lat')::numeric, 5), 'lng', round((details -> 'siteLoc' ->> 'lng')::numeric, 5)) end,
      'hours', case when role = 'carwash' then details -> 'hours' end,
      'rcws', case when role = 'carwash' then details -> 'rcws' end) as info
   from public.partners
  where status = 'approved';
