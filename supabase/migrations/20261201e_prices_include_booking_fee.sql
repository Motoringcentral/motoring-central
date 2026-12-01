-- Owner, 1 Dec 2026: "all booking fee needs to be included in price shown to customer". The pages now show every price
-- with the £9.99 booking fee already in it. Here: an accepted quote's booking summary (the customer's confirmation and
-- the partner's job) leads with the total, and keeps the split so the partner sees their own price.
do $$ declare d text := pg_get_functiondef('public.accept_quote(uuid,date,text,text)'::regprocedure);
  o text := '). Fixed price £'' || to_char(o.price, ''FM999,990.00'') || '' plus £9.99 booking fee. ''';
  n text := '). Total £'' || to_char(o.price + fee, ''FM999,990.00'') || '', including our £9.99 booking fee (the partner''''s fixed price is £'' || to_char(o.price, ''FM999,990.00'') || ''). ''';
begin
  if position('including our £9.99 booking fee' in d) > 0 then return; end if;
  if position(o in d) = 0 then raise exception 'accept_quote: price text not found'; end if;
  execute replace(d, o, n);
end $$;
