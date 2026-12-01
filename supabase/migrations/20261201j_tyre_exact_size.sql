-- New tyres are booked by the exact tyre size (owner, 1 Dec 2026: "we need to go by exact tyre size"), e.g.
-- "205/55 R16" or "205/55 R16 91V". The fitter's price is still set per rim size (14 to 24 inch), so the rim in the
-- size must be the rim the price was worked out for. The size is kept in the booking's details for the fitter.
do $$ declare d text := pg_get_functiondef('public.book_priced(text,uuid,jsonb,text,jsonb,date,text)'::regprocedure);
  o1 text := E'    price := private.tyre_price(r, opts, d);\n';
  n1 text := E'    if opts->>''job'' = ''new'' and (coalesce(opts->>''size'','''') !~ ''^[0-9]{3}/[0-9]{2} R(1[4-9]|2[0-4])( [0-9]{2,3}[A-Z]{1,2})?$''\n      or substring(opts->>''size'' from '' R([0-9]{2})'') is distinct from opts->>''rim'') then raise exception ''bad_tyre_size''; end if;\n    price := private.tyre_price(r, opts, d);\n';
begin
  if position('bad_tyre_size' in d) > 0 then return; end if;
  if (length(d) - length(replace(d, o1, ''))) / length(o1) <> 1 then raise exception 'book_priced: anchor not found once'; end if;
  execute replace(d, o1, n1);
end $$;
