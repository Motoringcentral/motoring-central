-- 29 Nov 2026: a business could book the same vehicle twice for the same day and time (BJ-000001 and BJ-000002 in testing).
-- A booking made by a person is now refused ('double_booked') when that vehicle already has, on that day, either the same
-- service or anything at the same time. A different service at a different time on the same day is still allowed (the
-- page asks "book this as well?"). Cancelled, declined, failed and run-out bookings do not count. Repeat valets (booked by
-- the schedule, not through biz_book) are not affected.
create or replace function private.biz_clash(p_account uuid, p jsonb) returns text
language plpgsql stable security definer set search_path = '' as $$
declare v_reg text; v_day text := p->>'day'; v_time text := coalesce(p->>'slot', p->>'start');
  v_idem text := left(btrim(coalesce(p->>'idem','')), 80); r text;
begin
  if p->>'vehicle_id' is not null then
    select reg into v_reg from public.business_vehicles where id = (p->>'vehicle_id')::uuid and account_id = p_account;
  else
    v_reg := private.biz_reg(p->>'reg');
  end if;
  if v_reg is null or v_day is null then return null; end if;
  select j.ref into r
  from public.business_jobs j left join public.bookings b on b.id = j.booking_id
  where j.account_id = p_account and j.reg = v_reg and j.params->>'day' = v_day
    and j.status in ('booked','awaiting_approval','awaiting_card')
    and (j.status <> 'awaiting_card' or j.card_until is null or j.card_until > now())
    and coalesce(b.status, '') <> 'cancelled'
    and j.idem is distinct from v_idem
    and (j.kind = p->>'kind' or coalesce(j.params->>'slot', j.params->>'start') = v_time)
  order by j.created_at limit 1;
  return r;
end $$;
revoke all on function private.biz_clash(uuid, jsonb) from public, anon, authenticated;

create or replace function public.biz_book(p_account uuid, p jsonb) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare uid uuid := (select auth.uid());
begin
  if uid is null then raise exception 'not_logged_in'; end if;
  perform private.biz_need(p_account, 'booker');
  if private.biz_clash(p_account, p) is not null then raise exception 'double_booked'; end if;
  return private.biz_book_core(p_account, uid, p, null);
end $$;
