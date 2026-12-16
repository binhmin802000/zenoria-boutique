-- MP3-4c. Maintenance only. Apply after MP3-4a; coordinate with MP3-1 to MP3-3.
BEGIN;
SET LOCAL search_path = '';
SET LOCAL lock_timeout = '5s';
LOCK TABLE public.orders, public.products, public.product_holds, public.stock_holds IN ACCESS EXCLUSIVE MODE;
LOCK TABLE public.site_settings IN SHARE ROW EXCLUSIVE MODE;
DO $$ BEGIN
 IF (SELECT value FROM public.site_settings WHERE key='production_mode') IS DISTINCT FROM '{"enabled":false}'::jsonb OR (SELECT value FROM public.site_settings WHERE key='payment_methods') IS DISTINCT FROM '{"stripe_enabled":false,"transfer_enabled":false}'::jsonb THEN RAISE EXCEPTION 'MP3_PAYMENTS_NOT_SUSPENDED'; END IF;
 IF EXISTS(SELECT 1 FROM public.orders WHERE is_test IS DISTINCT FROM true OR status IN ('pending','pending_transfer')) OR EXISTS(SELECT 1 FROM public.stock_holds WHERE status='active') OR EXISTS(SELECT 1 FROM public.product_holds WHERE status='active') THEN RAISE EXCEPTION 'MP3_UNSAFE_STATE'; END IF;
END $$;
LOCK TABLE public.promo_codes IN ACCESS EXCLUSIVE MODE;
-- Restore only after dependent lots have been rolled back.
DO $restore$
DECLARE d record;
BEGIN
 SELECT * INTO STRICT d FROM mp3_financial_backup.definition;
 IF pg_get_functiondef('public.create_transfer_order(uuid,text,jsonb,numeric,numeric,numeric,numeric,text,text,text,text,text,text,text,boolean)'::regprocedure) IS DISTINCT FROM d.installed THEN
   RAISE EXCEPTION 'MP3_ROLLBACK_DEPENDENT_CHANGES';
 END IF;
 EXECUTE d.original;
END;
$restore$;
DROP FUNCTION public.mp3_assert_financial(jsonb,numeric,numeric,numeric,numeric,text);
ALTER TABLE public.products DROP CONSTRAINT mp3_price_valid, DROP CONSTRAINT mp3_promo_price_valid;
ALTER TABLE public.promo_codes DROP CONSTRAINT mp3_promo_value_valid;
DROP TABLE mp3_financial_backup.definition;
DROP SCHEMA mp3_financial_backup;
COMMIT;
