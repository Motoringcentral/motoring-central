-- Exact location on a map for every booking where the partner comes to the customer (owner, 1 Dec 2026: "let the
-- location pick a map, so when our partners are coming over they get to use the location to navigate. Make that a
-- feature for the whole site"). The page sends details.loc = {lat, lng} (a pin the customer dragged, or their phone's
-- location). Here: it is kept only if it is a real place in the UK, rounded to about a metre; the partner's "New job
-- booked" email gets a directions link (pin, else the roadside pick-up point, else the address and postcode); and the
-- pin is carried through every way a booking is made (book_priced and quotes keep the page's details already).

create or replace function private.mc_loc(j jsonb) returns jsonb
language sql immutable set search_path = '' as $$
  select case when jsonb_typeof(j) = 'object' and jsonb_typeof(j->'lat') = 'number' and jsonb_typeof(j->'lng') = 'number'
    and (j->>'lat')::numeric between 49.8 and 60.9 and (j->>'lng')::numeric between -8.7 and 1.9
    then jsonb_build_object('lat', round((j->>'lat')::numeric, 5), 'lng', round((j->>'lng')::numeric, 5)) end
$$;
revoke all on function private.mc_loc(jsonb) from public, anon, authenticated;

-- a link that opens turn-by-turn directions on the partner's phone
create or replace function private.mc_nav(d jsonb) returns text
language sql immutable set search_path = '' as $$
  select case
    when private.mc_loc(d->'loc') is not null then
      'https://www.google.com/maps/dir/?api=1&destination=' || (d->'loc'->>'lat') || ',' || (d->'loc'->>'lng')
    when private.mc_loc(d->'from') is not null then
      'https://www.google.com/maps/dir/?api=1&destination=' || round((d->'from'->>'lat')::numeric, 5) || ',' || round((d->'from'->>'lng')::numeric, 5)
    when coalesce(d->>'where', '') = 'mobile' and coalesce(nullif(btrim(coalesce(d->>'address','')), ''), nullif(btrim(coalesce(d->>'post','')), '')) is not null then
      'https://www.google.com/maps/dir/?api=1&destination=' ||
        replace(replace(replace(replace(btrim(concat_ws(', ', nullif(btrim(coalesce(d->>'address','')), ''), nullif(btrim(coalesce(d->>'post','')), ''))), '%', '%25'), ' ', '+'), '&', '%26'), '#', '%23')
    when nullif(btrim(coalesce(d->>'pickup','')), '') is not null or nullif(btrim(coalesce(d->>'pc','')), '') is not null then
      'https://www.google.com/maps/dir/?api=1&destination=' ||
        replace(replace(replace(replace(btrim(concat_ws(', ', nullif(btrim(coalesce(d->>'pickup','')), ''), nullif(btrim(coalesce(d->>'pc','')), ''))), '%', '%25'), ' ', '+'), '&', '%26'), '#', '%23')
  end
$$;
revoke all on function private.mc_nav(jsonb) from public, anon, authenticated;

-- every new booking and quote request: keep the pin only if it is a real UK place
do $$ declare d text := pg_get_functiondef('private.fill_booking()'::regprocedure); o text := E'  if new.partner_id is not null and not exists';
begin
  if position('mc_loc' in d) > 0 then return; end if;
  if position(o in d) = 0 then raise exception 'fill_booking: anchor not found'; end if;
  execute replace(d, o, E'  if coalesce(new.details, ''{}''::jsonb) ? ''loc'' then\n    new.details := case when private.mc_loc(new.details->''loc'') is null then new.details - ''loc'' else new.details || jsonb_build_object(''loc'', private.mc_loc(new.details->''loc'')) end;\n  end if;\n' || o);
end $$;
do $$ declare d text := pg_get_functiondef('private.quote_job_fill()'::regprocedure); o text := E'  new.status := ''open'';';
begin
  if position('mc_loc' in d) > 0 then return; end if;
  if position(o in d) = 0 then raise exception 'quote_job_fill: anchor not found'; end if;
  execute replace(d, o, E'  if coalesce(new.details, ''{}''::jsonb) ? ''loc'' then\n    new.details := case when private.mc_loc(new.details->''loc'') is null then new.details - ''loc'' else new.details || jsonb_build_object(''loc'', private.mc_loc(new.details->''loc'')) end;\n  end if;\n' || o);
end $$;

-- the partner's "New job booked" email: a directions link
do $$ declare d text := pg_get_functiondef('private.mail_booking()'::regprocedure);
  o text := E'A customer has booked you through The Motoring Central.\\n\\n'' || coalesce(new.summary,'''') ||';
begin
  if position('mc_nav' in d) > 0 then return; end if;
  if position(o in d) = 0 then raise exception 'mail_booking: partner email not found'; end if;
  execute replace(d, o, o || E' coalesce(E''\\n\\nDirections (opens your maps app): '' || private.mc_nav(new.details), '''') ||');
end $$;

-- driving lessons: the pick-up pin
do $$ declare d text := pg_get_functiondef('public.book_lesson(jsonb)'::regprocedure);
  o text := '''pc'', upper(left(coalesce(p->>''pc'',''''), 9)),';
begin
  if position('''loc''' in d) > 0 then return; end if;
  if position(o in d) = 0 then raise exception 'book_lesson: details not found'; end if;
  execute replace(d, o, o || ' ''loc'', private.mc_loc(p->''loc''),');
end $$;

-- business accounts: the pin for mobile valets and alloy repairs, and for quote requests
do $$ declare d text := pg_get_functiondef('private.biz_book_core(uuid,uuid,jsonb,uuid)'::regprocedure);
  o text := '''address'', left(btrim(p->>''address''), 200)';
begin
  if position('mc_loc' in d) > 0 then return; end if;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 'biz_book_core: address not found'; end if;
  execute replace(d, o, o || ', ''loc'', private.mc_loc(p->''loc'')');
end $$;
do $$ declare d text := pg_get_functiondef('private.biz_make_booking(uuid)'::regprocedure);
  o text := '''address'', j.params->>''address'',';
begin
  if position('''loc''' in d) > 0 then return; end if;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 'biz_make_booking: address not found'; end if;
  execute replace(d, o, o || ' ''loc'', j.params->''loc'',');
end $$;
do $$ declare d text := pg_get_functiondef('public.biz_quote_request(uuid,jsonb)'::regprocedure);
  o text := 'jsonb_build_object(''post'', pc, ';
begin
  if position('mc_loc' in d) > 0 then return; end if;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 'biz_quote_request: details not found'; end if;
  execute replace(d, o, o || '''loc'', private.mc_loc(p->''loc''), ');
end $$;
