-- "We have received your application" (owner's live test, 2 Dec 2026): dealers were told to "set your rates and start
-- receiving work". Dealers now read "add your cars and vans" (plus, in sign-up mode, that the free month starts the day
-- we open to the public); other partners read "set your rates" (plus, in sign-up mode, that we email them the day
-- customers can start booking).
do $$ declare d text := pg_get_functiondef('private.mail_partner()'::regprocedure);
  o text := E'E''2. We email you as soon as you are approved.\\n3. You can then log in, set your rates and start receiving work.\\n\\n''';
  n text := E'E''2. We email you as soon as you are approved.\\n'' || case when new.role = ''dealer'' then E''3. You can then log in and add your cars and vans.'' || case when private.signup_mode() then E'' Your free month starts the day we open to the public.'' else '''' end else E''3. You can then log in and set your rates.'' || case when private.signup_mode() then E'' We will email you the day customers can start booking.'' else E'' Then you start receiving work.'' end end || E''\\n\\n''';
begin
  if position('add your cars and vans' in d) > 0 then return; end if;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 'mail_partner: anchor not found once'; end if;
  execute replace(d, o, n);
end $$;
