-- Car washes (owner, 4 Dec 2026): a car wash gives its address and pins it on the map at sign-up, so drivers can
-- navigate to it. Its dashboard ("Your area and working days") can now change the address and the pin too:
-- set_work_area takes siteAddr (8 to 200 characters) and siteLoc {lat, lng} for car washes and tyre fitters with a garage.
do $$ declare d text := pg_get_functiondef('public.set_work_area(jsonb)'::regprocedure);
  o1 text := 'declare uid uuid := (select auth.uid()); me public.partners; o jsonb;';
  n1 text := 'declare uid uuid := (select auth.uid()); me public.partners; o jsonb; ex jsonb := ''{}''::jsonb; sa text;';
  o2 text := '  update public.partners set details = coalesce(details, ''{}''::jsonb) || jsonb_build_object(''area'', o),';
  n2 text := '  if me.role in (''carwash'', ''tyres'') then
    if p ? ''siteAddr'' then
      sa := nullif(left(btrim(coalesce(p->>''siteAddr'', '''')), 200), '''');
      if sa is null or length(sa) < 8 then raise exception ''bad_address''; end if;
      ex := ex || jsonb_build_object(''siteAddr'', sa);
    end if;
    if jsonb_typeof(p->''siteLoc'') = ''object'' then
      if private.mc_loc(p->''siteLoc'') is null then raise exception ''bad_place''; end if;
      ex := ex || jsonb_build_object(''siteLoc'', private.mc_loc(p->''siteLoc''));
    end if;
  end if;
  update public.partners set details = coalesce(details, ''{}''::jsonb) || jsonb_build_object(''area'', o) || ex,';
begin
  if position('siteAddr' in d) > 0 then return; end if;
  if (length(d) - length(replace(d, o1, ''))) / length(o1) <> 1 then raise exception 'set_work_area anchor 1'; end if;
  if (length(d) - length(replace(d, o2, ''))) / length(o2) <> 1 then raise exception 'set_work_area anchor 2'; end if;
  execute replace(replace(d, o1, n1), o2, n2);
end $$;
