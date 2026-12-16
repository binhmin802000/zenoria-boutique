BEGIN;
-- Run only before any application or RPC depends on bank_transfer_test.
DO $$ BEGIN
 IF (SELECT value FROM public.site_settings WHERE key='production_mode') IS DISTINCT FROM '{"enabled":false}'::jsonb OR EXISTS (SELECT 1 FROM public.orders WHERE is_test IS DISTINCT FROM true) THEN RAISE EXCEPTION 'MP7 rollback refused'; END IF;
END $$;
DELETE FROM public.site_settings WHERE key='bank_transfer_test';
ALTER TABLE public.site_settings DROP CONSTRAINT site_settings_bank_transfer_test_valid;
COMMIT;
