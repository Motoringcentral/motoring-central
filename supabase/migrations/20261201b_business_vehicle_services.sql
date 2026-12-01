-- Business accounts: each fleet vehicle has a fuel type and its own list of services it can be booked for (1 Dec 2026)
-- Owner's request: "each vehicle can be set to be able to pick up services, like an EV vehicle can be set so it can make
-- an EV charge booking where a diesel/petrol van can't". The page fills the fuel from the DVLA and ticks the services
-- that suit the vehicle (EV charging only for electric and hybrid); an owner or admin can change the ticks.
-- services null = every service the account allows (vehicles added before today). A booking for a service the vehicle
-- is not set for is refused here, so it also holds for repeat valets and for anyone calling the database directly.
-- 'EV charging' can be saved now, but it is not yet a service a business account can book (only Valet, Alloy wheels, MOT).

alter table public.business_vehicles add column if not exists fuel text;
alter table public.business_vehicles add column if not exists services text[];

create or replace function public.biz_vehicle_save(p_account uuid, p jsonb) returns uuid
language plpgsql security definer set search_path = '' as $$
declare r text := private.biz_need(p_account, 'admin'); rg text := private.biz_reg(p->>'reg'); vid uuid; cls text := coalesce(nullif(p->>'mot_class',''), '4-goods');
  fu text := nullif(btrim(coalesce(p->>'fuel','')), ''); sv text[]; has_sv boolean := p ? 'services'; has_fu boolean := p ? 'fuel';
begin
  if rg is null or rg !~ '^[A-Z0-9]{2,8}$' then raise exception 'bad_reg'; end if;
  if private.mot_max(cls) is null then raise exception 'bad_class'; end if;
  if fu is not null and fu not in ('Petrol','Diesel','Electric','Hybrid') then fu := null; end if;
  if has_sv then
    if jsonb_typeof(p->'services') = 'array' then
      select coalesce(array_agg(distinct x), '{}') into sv from jsonb_array_elements_text(p->'services') x
        where x in ('Valet','Alloy wheels','MOT','EV charging');
    else sv := null; end if;
  end if;
  if (p->>'id') is null and (select count(*) from public.business_vehicles v where v.account_id = p_account and v.active) >= 2000 then raise exception 'too_many_vehicles'; end if;
  if (p->>'id') is not null then
    update public.business_vehicles set reg = rg, nickname = nullif(left(btrim(coalesce(p->>'nickname','')), 60), ''), make = nullif(left(btrim(coalesce(p->>'make','')), 40), ''),
      model = nullif(left(btrim(coalesce(p->>'model','')), 60), ''), colour = nullif(left(btrim(coalesce(p->>'colour','')), 30), ''),
      size = coalesce((p->>'size')::smallint, size), mot_class = cls, mot_due = nullif(p->>'mot_due','')::date, tax_due = nullif(p->>'tax_due','')::date,
      driver = nullif(left(btrim(coalesce(p->>'driver','')), 80), ''),
      fuel = case when has_fu then fu else fuel end, services = case when has_sv then sv else services end
    where id = (p->>'id')::uuid and account_id = p_account and active returning id into vid;
    if vid is null then raise exception 'not_found'; end if;
  else
    insert into public.business_vehicles (account_id, reg, nickname, make, model, colour, size, mot_class, mot_due, tax_due, driver, added_by, fuel, services)
    values (p_account, rg, nullif(left(btrim(coalesce(p->>'nickname','')), 60), ''), nullif(left(btrim(coalesce(p->>'make','')), 40), ''),
      nullif(left(btrim(coalesce(p->>'model','')), 60), ''), nullif(left(btrim(coalesce(p->>'colour','')), 30), ''), coalesce((p->>'size')::smallint, 3), cls,
      nullif(p->>'mot_due','')::date, nullif(p->>'tax_due','')::date, nullif(left(btrim(coalesce(p->>'driver','')), 80), ''), (select auth.uid()), fu, sv)
    returning id into vid;
  end if;
  perform private.biz_log(p_account, case when (p->>'id') is null then 'vehicle_added' else 'vehicle_changed' end, jsonb_build_object('reg', rg));
  return vid;
exception when unique_violation then raise exception 'reg_already_on_fleet';
end $$;
revoke all on function public.biz_vehicle_save(uuid, jsonb) from public, anon;
grant execute on function public.biz_vehicle_save(uuid, jsonb) to authenticated;

-- the account page receives each vehicle's fuel and services
do $$ declare d text := pg_get_functiondef('public.biz_state(uuid)'::regprocedure); o text := '''driver'', v.driver)';
begin
  if position('''services'', v.services' in d) > 0 then return; end if;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 'biz_state: expected one vehicle list'; end if;
  execute replace(d, o, '''driver'', v.driver, ''fuel'', v.fuel, ''services'', v.services)');
end $$;

-- a booking for a fleet vehicle must be for a service that vehicle is set for
do $$ declare d text := pg_get_functiondef('private.biz_book_core(uuid,uuid,jsonb,uuid)'::regprocedure); o text := E'v_reg := v.reg;\n';
begin
  if position('vehicle_service_not_allowed' in d) > 0 then return; end if;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 'biz_book_core: expected one vehicle check'; end if;
  execute replace(d, o, E'v_reg := v.reg;\n    if v.services is not null and not (v_kind = any(v.services)) then raise exception ''vehicle_service_not_allowed''; end if;\n');
end $$;
