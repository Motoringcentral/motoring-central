-- Business accounts can book every service (owner, 1 Dec 2026: "business account should be able to book any services")
-- Before: valets, alloy wheel repairs and MOTs only. Added:
--   Recovery and EV charging: priced live by the roadside function (the same prices customers see). The function books
--     them through public.biz_srv_book (service role only), so the price cannot be set from a browser.
--   Bodywork, Mechanic, Auto electrics, Tyres: quote jobs. A member asks 1 to 3 partners for a fixed price
--     (biz_quote_request); partners reply on their dashboard as they do for customers (send_quote); a member accepts a
--     quote with biz_book (kind + offer), and the money comes from the business balance or company card like any job.
-- Every business rule still applies: roles, approval limit, monthly caps, per-person limits, pausing, fleet-only, the
-- services each vehicle is set for, and the booking fee setting (£0 on business jobs since 30 Nov).

-- the services
alter table public.business_jobs drop constraint if exists business_jobs_kind_check;
alter table public.business_jobs add constraint business_jobs_kind_check
  check (kind = any (array['Valet','Alloy wheels','MOT','Recovery','EV charging','Bodywork','Mechanic','Auto electrics','Tyres']));
alter table public.business_accounts alter column services
  set default array['Valet','Alloy wheels','MOT','Recovery','EV charging','Bodywork','Mechanic','Auto electrics','Tyres'];
-- accounts open today get the new services too (the owner can untick any in Settings)
update public.business_accounts set services = (select array_agg(distinct x) from unnest(services ||
  array['Recovery','EV charging','Bodywork','Mechanic','Auto electrics','Tyres']) x);

-- which services an account and a vehicle can be set for
do $$ declare f text; d text; o text := 'x in (''Valet'',''Alloy wheels'',''MOT''';
  n text := 'x in (''Valet'',''Alloy wheels'',''MOT'',''Recovery'',''EV charging'',''Bodywork'',''Mechanic'',''Auto electrics'',''Tyres''';
begin
  foreach f in array array['public.biz_settings_save(uuid,jsonb)', 'public.biz_vehicle_save(uuid,jsonb)'] loop
    d := pg_get_functiondef(f::regprocedure);
    if position(n in d) > 0 then continue; end if;
    if position(o in d) = 0 then raise exception '% : service list not found', f; end if;
    if position(o || ',''EV charging''' in d) > 0 then d := replace(d, o || ',''EV charging''', n); else d := replace(d, o, n); end if;
    execute d;
  end loop;
end $$;

-- partners near a place, for every service
do $$ declare d text := pg_get_functiondef('public.biz_options(uuid,text,double precision,double precision)'::regprocedure);
  o text := 'or (p_kind = ''MOT'' and g.role = ''mechanic''';
begin
  if position('p_kind = ''Tyres''' in d) > 0 then return; end if;
  if position(o in d) = 0 then raise exception 'biz_options: kind list not found'; end if;
  execute replace(d, o, 'or (p_kind = ''Recovery'' and g.role = ''recovery'') or (p_kind = ''EV charging'' and g.role = ''evcharge'')
           or (p_kind = ''Bodywork'' and g.role = ''body'') or (p_kind = ''Tyres'' and g.role = ''tyres'')
           or (p_kind = ''Auto electrics'' and g.role = ''mechanic'' and g.sub = ''autoelec'')
           or (p_kind = ''Mechanic'' and g.role = ''mechanic'' and coalesce(g.sub, '''') <> ''autoelec'')
           ' || o);
end $$;

-- prices
create or replace function private.biz_price(p_kind text, p_partner uuid, p jsonb, p_class text, OUT price numeric, OUT fee numeric,
  OUT total numeric, OUT payout numeric, OUT ours numeric, OUT partner_name text)
language plpgsql stable security definer set search_path = '' as $$
declare g public.partners; r jsonb; k int; n int; col text; vs text; rate numeric := 0.12; o public.quote_offers; qj public.quote_jobs;
begin
  select * into g from public.partners where id = p_partner and status = 'approved';
  if not found then raise exception 'partner_unavailable'; end if;
  partner_name := g.name; r := coalesce(g.rates, '{}'::jsonb); vs := lower(coalesce(g.sub, ''));
  if p_kind = 'Valet' then
    if g.role <> 'valet' then raise exception 'bad_partner'; end if;
    k := (p->>'size')::int; if k is null or k not between 0 and 3 then raise exception 'bad_size'; end if;
    if p->>'where' = 'mobile' and not (vs = '' or vs ~ 'mobile') then raise exception 'not_offered'; end if;
    if p->>'where' = 'shop' and vs !~ '(premises|centre)' then raise exception 'not_offered'; end if;
    if coalesce(p->>'where','') not in ('mobile','shop') then raise exception 'bad_place'; end if;
    price := (r->'p'->>k)::numeric;
    fee := private.biz_setting('fee', 9.99);
  elsif p_kind = 'Alloy wheels' then
    if g.role <> 'body' then raise exception 'bad_partner'; end if;
    n := (p->>'wheels')::int; if n is null or n not between 1 and 5 then raise exception 'bad_wheels'; end if;
    col := case (p->>'finish')::int when 0 then 'wheel' when 1 then 'dcut' when 2 then 'col' when 3 then 'kerb' end;
    if col is null then raise exception 'bad_finish'; end if;
    if coalesce(p->>'where','') not in ('mobile','shop') then raise exception 'bad_place'; end if;
    if col = 'dcut' and p->>'where' = 'mobile' then raise exception 'bad_finish'; end if;
    price := (r->>col)::numeric * n;
    fee := private.biz_setting('fee', 9.99);
  elsif p_kind = 'MOT' then
    if not (g.role = 'mechanic' and g.sub = 'garage') then raise exception 'no_garage'; end if;
    total := private.mot_max(p_class);
    if total is null then raise exception 'bad_class'; end if;
    price := total; fee := 0; payout := private.mot_payout(p_class); ours := total - payout;
    return;
  elsif p_kind in ('Recovery', 'EV charging') then
    -- the price is worked out by the roadside function from the partner's own rates; only it may pass one in
    if coalesce((select auth.role()), '') <> 'service_role' then raise exception 'bad_request'; end if;
    if g.role <> (case p_kind when 'Recovery' then 'recovery' else 'evcharge' end) then raise exception 'bad_partner'; end if;
    price := (p->>'price')::numeric;
    if price is null or price <= 0 or price > 5000 then raise exception 'bad_price'; end if;
    fee := private.biz_setting('fee', 9.99);
  elsif p_kind in ('Bodywork', 'Mechanic', 'Auto electrics', 'Tyres') then
    -- the partner's own fixed price, from a quote they sent to this business
    select * into o from public.quote_offers where id = (p->>'offer')::uuid;
    if not found or o.partner_id <> g.id then raise exception 'quote_closed'; end if;
    select * into qj from public.quote_jobs where id = o.job_id;
    if o.status <> 'sent' or qj.status <> 'open' or not (qj.details ? 'biz') then raise exception 'quote_closed'; end if;
    if qj.kind <> (case p_kind when 'Bodywork' then 'body' when 'Mechanic' then 'mechanic' when 'Auto electrics' then 'autoelec' else 'tyres' end) then raise exception 'bad_kind'; end if;
    price := o.price;
    fee := private.biz_setting('fee', 9.99);
  else raise exception 'bad_kind'; end if;
  if price is null or price <= 0 then raise exception 'not_offered'; end if;
  price := round(price, 2); fee := round(fee, 2);
  total := price + fee; payout := round(price * (1 - rate), 2); ours := total - payout;
end $$;
revoke all on function private.biz_price(text, uuid, jsonb, text) from public, anon, authenticated;

-- booking: what each new service needs, and that a quote belongs to this account and vehicle
do $$ declare d text := pg_get_functiondef('private.biz_book_core(uuid,uuid,jsonb,uuid)'::regprocedure);
  o text := E'  elsif v_kind = ''MOT'' then\n';
begin
  if position('''Recovery'', ''EV charging''' in d) > 0 then return; end if;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 'biz_book_core: MOT branch not found'; end if;
  execute replace(d, o, E'  elsif v_kind in (''Recovery'', ''EV charging'') then
    if coalesce((select auth.role()), '''') <> ''service_role'' then raise exception ''bad_request''; end if;
    if p_schedule is not null then raise exception ''bad_request''; end if;
    q := q || jsonb_build_object(''price'', (p->>''price'')::numeric, ''when'', left(coalesce(p->>''when'', ''now''), 40), ''row'', p->''row'');
  elsif v_kind in (''Bodywork'', ''Mechanic'', ''Auto electrics'', ''Tyres'') then
    if p_schedule is not null then raise exception ''bad_request''; end if;
    if not exists (select 1 from public.quote_offers o join public.quote_jobs qj on qj.id = o.job_id
                   where o.id = (p->>''offer'')::uuid and qj.details->''biz''->>''account'' = p_account::text
                     and private.biz_reg(qj.vehicle->>''reg'') = v_reg) then raise exception ''quote_closed''; end if;
    q := q || jsonb_build_object(''offer'', p->>''offer'', ''time'', left(coalesce(nullif(btrim(p->>''time''), ''''), ''Any time''), 40));
' || o);
end $$;

-- making the booking for the partner
do $$ declare d text := pg_get_functiondef('private.biz_make_booking(uuid)'::regprocedure);
  o text := E'  else\n    select * into pr from private.biz_price(j.kind, g.id, j.params, null);';
begin
  if position('quote_offer' in d) > 0 then return; end if;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 'biz_make_booking: priced branch not found'; end if;
  d := replace(d, 'd date; t text;', 'd date; t text; qo public.quote_offers; qj public.quote_jobs; rw jsonb;');
  execute replace(d, o, E'  elsif j.kind in (''Recovery'', ''EV charging'') then
    -- the job as the roadside function priced it (partner, truck or charge, places, time)
    rw := coalesce(j.params->''row'', ''{}''::jsonb);
    if g.role <> (case j.kind when ''Recovery'' then ''recovery'' else ''evcharge'' end) then raise exception ''bad_partner''; end if;
    insert into public.bookings (customer_id, kind, service, summary, vehicle, status, made_at, partner_id, partner_name,
      price_total, our_share, partner_payout, paid, slot_day, details)
    values (j.booked_by, j.kind, left(coalesce(nullif(rw->>''service'',''''), j.kind), 200),
      left(coalesce(nullif(rw->>''summary'',''''), j.kind || '' for '' || j.reg) || '' Business account: '' || a.name || coalesce('', PO '' || j.po, '''') ||
        ''. Paid from the business account.'' || coalesce('' Note: '' || nullif(j.note,''''), ''''), 2000),
      veh || coalesce(rw->''vehicle'', ''{}''::jsonb) - ''reg'', ''confirmed'', now(), g.id, g.name, j.total, j.total - round(j.price * 0.88, 2), round(j.price * 0.88, 2), true, d,
      coalesce(rw->''details'', ''{}''::jsonb) || jsonb_build_object(''biz'', biz))
    returning id into bid;
  elsif j.kind in (''Bodywork'', ''Mechanic'', ''Auto electrics'', ''Tyres'') then
    select * into pr from private.biz_price(j.kind, g.id, j.params, null);
    if pr.total <> j.total then raise exception ''price_changed''; end if;
    select * into qo from public.quote_offers where id = (j.params->>''offer'')::uuid;
    select * into qj from public.quote_jobs where id = qo.job_id for update;
    t := coalesce(j.params->>''time'', ''Any time'');
    insert into public.bookings (customer_id, kind, service, summary, vehicle, status, made_at, partner_id, partner_name,
      price_total, our_share, partner_payout, paid, slot_day, details)
    values (j.booked_by, j.kind, qj.service,
      left(''Booked: '' || qj.service || '' on '' || j.reg || '' with '' || g.name || '', '' || to_char(d, ''FMDay FMDD FMMonth'') || '' ('' || t || ''). '' ||
        ''Business account: '' || a.name || coalesce('', PO '' || j.po, '''') || ''. Fixed price '' || private.biz_money(pr.price) ||
        case when pr.fee > 0 then '' plus '' || private.biz_money(pr.fee) || '' booking fee'' else '''' end || '', paid from the business account. '' ||
        coalesce(nullif(qj.summary,''''), '''') || coalesce('' Note: '' || nullif(j.note,''''), ''''), 2000),
      coalesce(qj.vehicle, veh), ''confirmed'', now(), g.id, g.name, pr.total, pr.ours, pr.payout, true, d,
      qj.details || jsonb_build_object(''quote_job'', qj.id, ''quote_offer'', qo.id, ''time'', t, ''biz'', biz))
    returning id into bid;
    update public.quote_jobs set status = ''booked'', booking_id = bid where id = qj.id;
    update public.quote_offers set status = case when id = qo.id then ''accepted'' else ''not_chosen'' end where job_id = qj.id and status = ''sent'';
' || o);
end $$;

-- the roadside function books Recovery and EV charging here, for the signed-in member it has checked
create or replace function public.biz_srv_book(p_account uuid, p_by uuid, p jsonb) returns jsonb
language plpgsql security definer set search_path = '' as $$
begin
  if coalesce((select auth.role()), '') <> 'service_role' then raise exception 'not_allowed'; end if;
  if p->>'kind' not in ('Recovery', 'EV charging') then raise exception 'bad_kind'; end if;
  if private.biz_clash(p_account, p) is not null then raise exception 'double_booked'; end if;
  return private.biz_book_core(p_account, p_by, p, null);
end $$;
revoke all on function public.biz_srv_book(uuid, uuid, jsonb) from public, anon, authenticated;
grant execute on function public.biz_srv_book(uuid, uuid, jsonb) to service_role;

-- asking partners for a fixed price
create or replace function public.biz_quote_request(p_account uuid, p jsonb) returns uuid
language plpgsql security definer set search_path = '' as $$
declare r text := private.biz_need(p_account, 'booker'); a public.business_accounts; v public.business_vehicles; k text := p->>'kind';
  rg text; qk text; ids uuid[]; jid uuid; pc text; wh text := coalesce(p->>'where', 'any'); svc text := left(btrim(coalesce(p->>'service','')), 200);
begin
  select * into a from public.business_accounts where id = p_account;
  if a.status <> 'approved' then raise exception 'account_not_approved'; end if;
  if a.frozen then raise exception 'account_frozen'; end if;
  qk := case k when 'Bodywork' then 'body' when 'Mechanic' then 'mechanic' when 'Auto electrics' then 'autoelec' when 'Tyres' then 'tyres' end;
  if qk is null then raise exception 'bad_kind'; end if;
  if not (k = any(a.services)) then raise exception 'service_not_allowed'; end if;
  if p->>'vehicle_id' is not null then
    select * into v from public.business_vehicles where id = (p->>'vehicle_id')::uuid and account_id = p_account and active;
    if not found then raise exception 'bad_vehicle'; end if;
    if v.services is not null and not (k = any(v.services)) then raise exception 'vehicle_service_not_allowed'; end if;
    rg := v.reg;
  else
    if a.fleet_only then raise exception 'fleet_only'; end if;
    rg := private.biz_reg(p->>'reg');
    if rg is null or rg !~ '^[A-Z0-9]{2,8}$' then raise exception 'bad_reg'; end if;
  end if;
  if length(svc) < 3 then raise exception 'say_what'; end if;
  if wh not in ('mobile', 'shop', 'any') then raise exception 'bad_place'; end if;
  pc := private.biz_pc(coalesce(p->>'post', a.postcode));
  if pc is null then raise exception 'bad_address'; end if;
  select array_agg(distinct x::uuid) into ids from jsonb_array_elements_text(coalesce(p->'partners', '[]'::jsonb)) x;
  if (select count(*) from public.quote_jobs q where q.details->'biz'->>'account' = p_account::text and q.created_at > now() - interval '1 hour') >= 20 then
    raise exception 'too_many_requests'; end if;
  insert into public.quote_jobs (kind, service, summary, vehicle, details, partner_ids)
  values (qk, svc, left(btrim(coalesce(p->>'summary','')), 2000),
    jsonb_strip_nulls(jsonb_build_object('reg', rg, 'make', v.make, 'model', v.model, 'colour', v.colour)),
    jsonb_strip_nulls(jsonb_build_object('post', pc, 'where', nullif(wh, 'any'), 'address', nullif(left(btrim(coalesce(p->>'address','')), 200), ''),
      'biz', jsonb_build_object('account', a.id, 'account_ref', a.ref, 'name', a.name, 'vehicle_id', v.id, 'kind', k))),
    ids)
  returning id into jid;
  perform private.biz_log(p_account, 'quote_requested', jsonb_build_object('kind', k, 'reg', rg));
  return jid;
end $$;
revoke all on function public.biz_quote_request(uuid, jsonb) from public, anon;
grant execute on function public.biz_quote_request(uuid, jsonb) to authenticated;

-- the account's quote requests and the prices partners have sent
create or replace function public.biz_quotes(p_account uuid) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare r text := private.biz_need(p_account, 'viewer');
begin
  return (select coalesce(jsonb_agg(x order by x->>'created_at' desc), '[]'::jsonb) from (
    select jsonb_build_object('id', q.id, 'kind', q.details->'biz'->>'kind', 'service', q.service, 'summary', q.summary, 'reg', q.vehicle->>'reg',
      'vehicle_id', q.details->'biz'->>'vehicle_id', 'post', q.details->>'post', 'status', q.status, 'created_at', q.created_at,
      'by', coalesce(m.name, m.email), 'mine', q.customer_id = (select auth.uid()), 'asked', coalesce(array_length(q.partner_ids, 1), 0),
      'offers', (select coalesce(jsonb_agg(jsonb_build_object('id', o.id, 'partner_id', o.partner_id, 'partner', o.partner_name, 'price', o.price,
          'fee', private.biz_setting('fee', 9.99), 'note', o.note, 'days', o.days, 'status', o.status) order by o.price), '[]'::jsonb)
        from public.quote_offers o where o.job_id = q.id and o.status in ('sent', 'accepted'))) x
    from public.quote_jobs q left join public.business_members m on m.account_id = p_account and m.user_id = q.customer_id
    where q.details->'biz'->>'account' = p_account::text and q.created_at > now() - interval '90 days'
    order by q.created_at desc limit 100) s);
end $$;
revoke all on function public.biz_quotes(uuid) from public, anon;
grant execute on function public.biz_quotes(uuid) to authenticated;

-- withdrawing a request nobody has been booked from
create or replace function public.biz_quote_close(p_account uuid, p_job uuid) returns void
language plpgsql security definer set search_path = '' as $$
declare r text := private.biz_need(p_account, 'booker'); q public.quote_jobs;
begin
  select * into q from public.quote_jobs where id = p_job and details->'biz'->>'account' = p_account::text for update;
  if not found then raise exception 'not_found'; end if;
  if r = 'booker' and q.customer_id <> (select auth.uid()) then raise exception 'not_allowed'; end if;
  if q.status <> 'open' then raise exception 'quote_closed'; end if;
  update public.quote_jobs set status = 'closed' where id = q.id;
  perform private.biz_log(p_account, 'quote_closed', jsonb_build_object('service', q.service, 'reg', q.vehicle->>'reg'));
end $$;
revoke all on function public.biz_quote_close(uuid, uuid) from public, anon;
grant execute on function public.biz_quote_close(uuid, uuid) to authenticated;

-- a business quote is accepted on the business page only, never from someone's personal account
do $$ declare d text := pg_get_functiondef('public.accept_quote(uuid,date,text,text)'::regprocedure);
  o text := E'if j.customer_id is distinct from (select auth.uid()) then raise exception ''not_yours''; end if;\n';
begin
  if position('business_quote' in d) > 0 then return; end if;
  if position(o in d) = 0 then raise exception 'accept_quote: owner check not found'; end if;
  execute replace(d, o, o || E'  if j.details ? ''biz'' then raise exception ''business_quote''; end if;\n');
end $$;

-- partners: the business name shows where a customer's first name would, and the email to the business points to
-- the business page
create or replace function public.my_quote_jobs()
 returns table(id uuid, kind text, service text, summary text, vehicle jsonb, photos jsonb, place text, insurer text, first_name text, status text,
   created_at timestamp with time zone, my_price numeric, my_note text, my_days integer, my_status text, chosen boolean)
language sql stable security definer set search_path = '' as $$
  select j.id, j.kind, j.service, j.summary, j.vehicle, coalesce(j.details->'photos','[]'::jsonb),
    case when coalesce(j.details->>'where','') = 'mobile' then 'At the customer’s address' when coalesce(j.details->>'where','') = 'shop' then 'At your premises' else 'Mobile or at your premises' end
      || coalesce(', ' || nullif(split_part(upper(j.details->>'post'),' ',1),''), ''),
    nullif(j.details->>'insurer',''), coalesce(nullif(j.details->'biz'->>'name', '') || ' (business account)', private.first_name(p.name)), j.status, j.created_at,
    o.price, o.note, o.days, o.status, (o.status = 'accepted')
  from public.quote_jobs j left join public.profiles p on p.id = j.customer_id
  left join public.quote_offers o on o.job_id = j.id and o.partner_id = (select auth.uid())
  where (select auth.uid()) = any(j.partner_ids) and j.created_at > now() - interval '60 days'
  order by j.created_at desc limit 100;
$$;

create or replace function public.send_quote(p_job uuid, p_price numeric, p_note text, p_days integer) returns void
language plpgsql security definer set search_path = '' as $$
declare j public.quote_jobs; me public.partners; biz boolean;
begin
  select * into me from public.partners where id = (select auth.uid()) and status = 'approved';
  if not found then raise exception 'not_partner'; end if;
  select * into j from public.quote_jobs where id = p_job;
  if not found or not (me.id = any(j.partner_ids)) then raise exception 'not_yours'; end if;
  if j.status <> 'open' then raise exception 'closed'; end if;
  if p_price is null or p_price <= 0 or p_price >= 20000 then raise exception 'bad_price'; end if;
  biz := j.details ? 'biz';
  insert into public.quote_offers as o (job_id, partner_id, partner_name, price, note, days)
  values (p_job, me.id, me.name, round(p_price, 2), left(nullif(btrim(coalesce(p_note,'')),''), 800), p_days)
  on conflict (job_id, partner_id) do update set price = excluded.price, note = excluded.note, days = excluded.days,
    partner_name = excluded.partner_name, status = 'sent', created_at = now() where o.status in ('sent','withdrawn');
  perform private.mail(private.user_email(j.customer_id), 'customer', 'New quote for your ' || lower(j.service) || ': £' || to_char(round(p_price,2), 'FM999,990.00'),
    'Hello ' || private.first_name((select name from public.profiles where id = j.customer_id)) || E',\n\n' || me.name || ' has sent you a fixed price of £' ||
    to_char(round(p_price,2), 'FM999,990.00') || ' for: ' || j.service || coalesce(' (' || nullif(upper(j.vehicle->>'reg'),'') || ')', '') || '.' ||
    coalesce(E'\nTheir note: ' || nullif(btrim(coalesce(p_note,'')),''), '') ||
    case when biz then E'\n\nOpen the business account page (Book, then Quotes) to compare quotes and book the one you want. Nothing is booked until someone on the account accepts.\n\nThe Motoring Central'
         else E'\n\nOpen My account to compare quotes and book the one you want. Nothing is booked until you accept.\n\nThe Motoring Central' end,
    case when biz then '/business.html' else '/#account' end, 'quote_offer', 'qo:' || p_job || ':' || me.id || ':' || to_char(now(),'YYYYMMDDHH24'));
end $$;

-- a business recovery or EV charge is paid from the business account (held or charged in biz_book_core), so the
-- customer payment taken for roadside bookings does not apply to it
create or replace function private.booking_pay() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if new.paid is true and new.payment_ref is null and new.kind in ('Recovery', 'EV charging') and not (coalesce(new.details, '{}'::jsonb) ? 'biz')
     and coalesce((select auth.jwt()->>'role'), '') = 'service_role' and coalesce(new.price_total, 0) > 0 then
    new.payment_ref := private.pay_booking(new.customer_id, new.details->>'paid', new.price_total, new.kind || ' with ' || coalesce(new.partner_name, 'a partner'));
  end if;
  return new;
end $$;

-- only biz_quote_request can mark a quote request as a business one (customers insert quote_jobs directly)
do $$ declare d text := pg_get_functiondef('private.quote_job_fill()'::regprocedure); o text := E'  new.customer_id := (select auth.uid());\n';
begin
  if position('mc.biz_quote' in d) > 0 then return; end if;
  if position(o in d) = 0 then raise exception 'quote_job_fill: start not found'; end if;
  execute replace(d, o, o || E'  if coalesce(current_setting(''mc.biz_quote'', true), '''') <> ''1'' then new.details := coalesce(new.details, ''{}''::jsonb) - ''biz''; end if;\n');
end $$;
do $$ declare d text := pg_get_functiondef('public.biz_quote_request(uuid,jsonb)'::regprocedure);
  o text := E'  insert into public.quote_jobs (kind, service, summary, vehicle, details, partner_ids)\n';
  o2 text := E'  returning id into jid;\n';
begin
  if position('mc.biz_quote' in d) > 0 then return; end if;
  if position(o in d) = 0 or position(o2 in d) = 0 then raise exception 'biz_quote_request: insert not found'; end if;
  d := replace(d, o, E'  perform set_config(''mc.biz_quote'', ''1'', true);\n' || o);
  d := replace(d, o2, o2 || E'  perform set_config(''mc.biz_quote'', '''', true);\n');
  execute d;
end $$;

-- the job list shows a time for every kind: a quote job's part of the day, a recovery or charge "as soon as possible" or its time
do $$ declare d text := pg_get_functiondef('public.biz_state(uuid)'::regprocedure); o text := '''slot'', coalesce(j.params->>''slot'', ';
begin
  if position('As soon as possible' in d) > 0 then return; end if;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 'biz_state: job slot not found'; end if;
  execute replace(d, o, o || 'j.params->>''time'', case when j.params->>''when'' = ''now'' then ''As soon as possible'' when j.params->>''when'' ~ ''^\d{4}-'' then to_char((j.params->>''when'')::timestamptz at time zone ''Europe/London'', ''FMHH12:MIam'') end, ');
end $$;

-- EV charging is never booked for a petrol or diesel vehicle, even one whose services have not been set
do $$ declare f text; d text; o text := 'if v.services is not null and not (';
begin
  foreach f in array array['private.biz_book_core(uuid,uuid,jsonb,uuid)'] loop
    d := pg_get_functiondef(f::regprocedure);
    if position('v.fuel in (''Petrol'', ''Diesel'')' in d) > 0 then continue; end if;
    if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception '%: vehicle service check not found', f; end if;
    execute replace(d, o, 'if v_kind = ''EV charging'' and v.fuel in (''Petrol'', ''Diesel'') then raise exception ''vehicle_service_not_allowed''; end if;
    ' || o);
  end loop;
end $$;
