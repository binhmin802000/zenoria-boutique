BEGIN;
SET LOCAL lock_timeout='5s';
LOCK TABLE public.orders, public.products, public.product_holds, public.stock_holds IN ACCESS EXCLUSIVE MODE;
DO $$ BEGIN
 IF (SELECT value FROM public.site_settings WHERE key='production_mode') IS DISTINCT FROM '{"enabled":false}'::jsonb OR (SELECT value FROM public.site_settings WHERE key='payment_methods') IS DISTINCT FROM '{"stripe_enabled":false,"transfer_enabled":false}'::jsonb THEN RAISE EXCEPTION 'MP3_PAYMENTS_NOT_SUSPENDED'; END IF;
 IF EXISTS(SELECT 1 FROM public.orders WHERE status IN ('pending','pending_transfer') OR is_test IS DISTINCT FROM true) OR EXISTS(SELECT 1 FROM public.product_holds WHERE status='active') OR EXISTS(SELECT 1 FROM public.stock_holds WHERE status='active') THEN RAISE EXCEPTION 'MP3_UNSAFE_STATE'; END IF;
END $$;
-- Restore the exact definitions saved at installation. Only after rollback of dependent lots (MP3-3 first).
DO $$ DECLARE r record; BEGIN
 IF (SELECT count(*) FROM mp3_reservation_backup.definitions)<>3 THEN RAISE EXCEPTION 'MP3_BACKUP_INVALID'; END IF;
 FOR r IN SELECT * FROM mp3_reservation_backup.definitions LOOP
 IF pg_get_functiondef(r.function_oid) IS DISTINCT FROM r.installed THEN RAISE EXCEPTION 'MP3_DEPENDENT_CHANGES:%',r.signature; END IF;
 END LOOP;
 FOR r IN SELECT * FROM mp3_reservation_backup.definitions LOOP EXECUTE r.original; END LOOP;
END $$;
DROP TABLE mp3_reservation_backup.definitions;
DROP SCHEMA mp3_reservation_backup;
COMMIT;
