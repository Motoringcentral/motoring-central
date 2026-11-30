-- ALREADY APPLIED 30 Nov 2026 (owner: "£0 booking fee for business, we will earn on % of jobs").
-- Business accounts: no booking fee on valet and alloy jobs. Our income on a business job is our share of the
-- partner's price. MOTs never had a booking fee. Jobs booked before this keep the fee they were booked with.
update public.app_settings set value = jsonb_set(value, '{fee}', '0'::jsonb) where key = 'business';
