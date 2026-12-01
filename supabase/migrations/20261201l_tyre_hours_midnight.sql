-- Working hours ending at 00:00 (or any time at or before the start) mean "until midnight" (a fitter set 08:00 to 00:00
-- on 1 Dec 2026 and every job counted as out of hours). Same rule as MCtyre.inHours on the page.
do $$ declare d text := pg_get_functiondef('private.tyre_price(jsonb,jsonb,date)'::regprocedure);
  o1 text := E'    ins := hd @> to_jsonb(extract(dow from p_day)::int) and st >= hf and st < ht;';
  n1 text := E'    if ht <= hf then ht := 1440; end if;\n    ins := hd @> to_jsonb(extract(dow from p_day)::int) and st >= hf and st < ht;';
begin
  if position('ht := 1440' in d) > 0 then return; end if;
  if position(o1 in d) = 0 then raise exception 'tyre_price: anchor not found'; end if;
  execute replace(d, o1, n1);
end $$;
