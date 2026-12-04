-- ALREADY APPLIED (4 Dec 2026). 20261204b first used a regex repeat count of 500, above Postgres's limit of 255, in
-- partner_directory and my_wash_passes_customer; this swapped it for a separate length check. 20261204b in this
-- repository already has the corrected text, so on a fresh database this file changes nothing.
do $$ declare d text := pg_get_viewdef('public.partner_directory'::regclass);
begin
  if position('{1,500}' in d) = 0 then return; end if;
  d := replace(d, '{1,500}$''::text)', '+$''::text) AND (length((details ->> ''logoUrl''::text)) <= 500)');
  if position('{1,500}' in d) > 0 then raise exception 'partner_directory: not replaced'; end if;
  execute 'create or replace view public.partner_directory as ' || d;
end $$;
do $$ declare d text := pg_get_functiondef('public.my_wash_passes_customer()'::regprocedure);
begin
  if position('{1,500}' in d) = 0 then return; end if;
  d := replace(d, '{1,500}$'' then', '+$'' and length(g.details->>''logoUrl'') <= 500 then');
  if position('{1,500}' in d) > 0 then raise exception 'my_wash_passes_customer: not replaced'; end if;
  execute d;
end $$;
