BEGIN;
SET LOCAL lock_timeout = '5s';
LOCK TABLE public.orders, public.products, public.product_holds, public.stock_holds IN ACCESS EXCLUSIVE MODE;
LOCK TABLE public.site_settings IN SHARE ROW EXCLUSIVE MODE;
DO $$ BEGIN
 IF (SELECT value FROM public.site_settings WHERE key='production_mode') IS DISTINCT FROM '{"enabled":false}'::jsonb OR (SELECT value FROM public.site_settings WHERE key='payment_methods') IS DISTINCT FROM '{"stripe_enabled":false,"transfer_enabled":false}'::jsonb THEN RAISE EXCEPTION 'MP3_PAYMENTS_NOT_SUSPENDED'; END IF;
 IF EXISTS(SELECT 1 FROM public.orders WHERE is_test IS DISTINCT FROM true OR status IN ('pending','pending_transfer')) OR EXISTS(SELECT 1 FROM public.stock_holds WHERE status='active') OR EXISTS(SELECT 1 FROM public.product_holds WHERE status='active') THEN RAISE EXCEPTION 'MP3_UNSAFE_STATE'; END IF;
END $$;
DO $$ DECLARE d record; BEGIN
 SELECT * INTO STRICT d FROM mp3_transfer_mode_backup.definition;
 IF pg_get_functiondef('public.create_transfer_order(uuid,text,jsonb,numeric,numeric,numeric,numeric,text,text,text,text,text,text,text,boolean)'::regprocedure) IS DISTINCT FROM d.installed THEN RAISE EXCEPTION 'MP3_ROLLBACK_DEPENDENT_CHANGES'; END IF;
 EXECUTE d.original;
END $$;
DROP FUNCTION public.mp3_assert_transfer_mode(boolean);
DROP TABLE mp3_transfer_mode_backup.definition;
DROP SCHEMA mp3_transfer_mode_backup;
COMMIT;
