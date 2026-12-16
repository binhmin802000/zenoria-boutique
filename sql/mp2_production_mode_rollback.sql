BEGIN;
-- Only before commercial activation and before payment routes depend on MP2.
DO $$ BEGIN
 IF (SELECT value FROM public.site_settings WHERE key='production_mode') IS DISTINCT FROM '{"enabled":false}'::jsonb THEN RAISE EXCEPTION 'MP2 rollback refused: mode not OFF'; END IF;
 IF EXISTS (SELECT 1 FROM public.orders WHERE is_test IS DISTINCT FROM true) OR EXISTS (SELECT 1 FROM public.invoices WHERE is_test IS DISTINCT FROM true) THEN RAISE EXCEPTION 'MP2 rollback refused: commercial data'; END IF;
END $$;
DROP TRIGGER mp2_orders_is_test_immutable ON public.orders;
DROP FUNCTION public.mp2_orders_is_test_immutable();
ALTER TABLE public.site_settings DROP CONSTRAINT site_settings_production_mode_valid;
DELETE FROM public.site_settings WHERE key='production_mode';
COMMIT;
