-- Description writer (TMC-UPD-20261204-A): the number of drafts the seller used is saved on the advert record
-- (adverts.data.aiDrafts), copied from ai_drafts (per seller and registration) whenever the advert is saved.
create or replace function private.advert_ai_drafts() returns trigger
language plpgsql security definer set search_path = '' as $$
declare n integer;
begin
  select d.drafts into n from public.ai_drafts d
   where d.user_id = new.owner_id and d.reg = upper(regexp_replace(coalesce(new.data->>'reg', ''), '[^A-Za-z0-9]', '', 'g'));
  if n is not null and n > 0 and (new.data->>'aiDrafts') is distinct from n::text then
    new.data := coalesce(new.data, '{}'::jsonb) || jsonb_build_object('aiDrafts', n);
  end if;
  return new;
end $$;
drop trigger if exists advert_ai_drafts on public.adverts;
create trigger advert_ai_drafts before insert or update of data on public.adverts
  for each row execute function private.advert_ai_drafts();
