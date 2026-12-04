-- Car washes stage 3 (4 Dec 2026): our team's list of wash passes also says which are a business fleet's and has the
-- "after" photo, so a "not washed" claim can be checked.
do $$ declare d text := pg_get_functiondef('public.staff_wash_passes(date)'::regprocedure);
  o text := '''held'', coalesce((b.details->>''held'')::boolean, false),';
  n text := '''held'', coalesce((b.details->>''held'')::boolean, false), ''fleet'', b.details->''biz''->>''name'', ''photo'', exists (select 1 from public.wash_photos ph where ph.booking_id = b.id),';
begin
  if position('wash_photos' in d) > 0 then return; end if;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 'staff_wash_passes anchor not found once'; end if;
  execute replace(d, o, n);
end $$;

create or replace function public.staff_wash_photo(p_booking uuid) returns text
language plpgsql stable security definer set search_path = '' as $$
begin
  if not (select private.is_staff()) then raise exception 'not_staff'; end if;
  return (select img from public.wash_photos where booking_id = p_booking);
end $$;
revoke all on function public.staff_wash_photo(uuid) from public, anon;
grant execute on function public.staff_wash_photo(uuid) to authenticated;
