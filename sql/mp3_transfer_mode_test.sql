BEGIN;
SET LOCAL lock_timeout = '5s';
LOCK TABLE public.orders, public.products, public.product_holds, public.stock_holds IN ACCESS EXCLUSIVE MODE;
LOCK TABLE public.site_settings IN SHARE ROW EXCLUSIVE MODE;
DO $$ BEGIN
 IF (SELECT value FROM public.site_settings WHERE key='production_mode') IS DISTINCT FROM '{"enabled":false}'::jsonb OR (SELECT value FROM public.site_settings WHERE key='payment_methods') IS DISTINCT FROM '{"stripe_enabled":false,"transfer_enabled":false}'::jsonb THEN RAISE EXCEPTION 'MP3_PAYMENTS_NOT_SUSPENDED'; END IF;
 IF EXISTS(SELECT 1 FROM public.orders WHERE is_test IS DISTINCT FROM true OR status IN ('pending','pending_transfer')) OR EXISTS(SELECT 1 FROM public.stock_holds WHERE status='active') OR EXISTS(SELECT 1 FROM public.product_holds WHERE status='active') THEN RAISE EXCEPTION 'MP3_UNSAFE_STATE'; END IF;
END $$;
-- ISOLATED DATABASE ONLY. Settings triggers may fire; all transactional writes roll back.
DO $$ DECLARE c record; err text; BEGIN
 IF has_function_privilege('anon','public.create_transfer_order(uuid,text,jsonb,numeric,numeric,numeric,numeric,text,text,text,text,text,text,text,boolean)','EXECUTE') OR has_function_privilege('authenticated','public.create_transfer_order(uuid,text,jsonb,numeric,numeric,numeric,numeric,text,text,text,text,text,text,text,boolean)','EXECUTE') OR NOT has_function_privilege('service_role','public.create_transfer_order(uuid,text,jsonb,numeric,numeric,numeric,numeric,text,text,text,text,text,text,text,boolean)','EXECUTE') THEN RAISE EXCEPTION 'MP3_ACL_FAILED'; END IF;
 IF has_function_privilege('anon','public.mp3_assert_transfer_mode(boolean)','EXECUTE') OR has_function_privilege('authenticated','public.mp3_assert_transfer_mode(boolean)','EXECUTE') OR has_function_privilege('service_role','public.mp3_assert_transfer_mode(boolean)','EXECUTE') THEN RAISE EXCEPTION 'MP3_HELPER_ACL_FAILED'; END IF;
 IF position('PERFORM public.mp3_assert_transfer_mode(p_is_test);' in pg_get_functiondef('public.create_transfer_order(uuid,text,jsonb,numeric,numeric,numeric,numeric,text,text,text,text,text,text,text,boolean)'::regprocedure))=0 THEN RAISE EXCEPTION 'MP3_GUARD_NOT_CONNECTED'; END IF;
 FOR c IN SELECT * FROM (VALUES
 ('off_test', '{"enabled":false}'::jsonb, true, true, NULL::text),
 ('off_real', '{"enabled":false}'::jsonb, true, false, 'PRODUCTION_MODE_CHANGED'),
 ('on_real', '{"enabled":true}'::jsonb, true, false, NULL),
 ('on_test', '{"enabled":true}'::jsonb, true, true, 'PRODUCTION_MODE_CHANGED'),
 ('null_flag', '{"enabled":false}'::jsonb, true, NULL, 'INVALID_ITEMS'),
 ('disabled', '{"enabled":false}'::jsonb, false, true, 'TRANSFER_DISABLED')
 ) AS x(label,mode,enabled,flag,expected) LOOP
 UPDATE public.site_settings SET value=c.mode WHERE key='production_mode';
 UPDATE public.site_settings SET value=jsonb_build_object('stripe_enabled',false,'transfer_enabled',c.enabled) WHERE key='payment_methods';
 err:=NULL;
 BEGIN PERFORM public.mp3_assert_transfer_mode(c.flag); EXCEPTION WHEN raise_exception THEN err:=SQLERRM; END;
 IF err IS DISTINCT FROM c.expected THEN RAISE EXCEPTION 'MP3_CASE_FAILED:% expected % got %',c.label,c.expected,err; END IF;
 END LOOP;
 -- Test missing/invalid settings only in rolled-back subtransactions. Existing constraints may reject invalid values before guard runs.
 BEGIN
 DELETE FROM public.site_settings WHERE key='production_mode';
 BEGIN PERFORM public.mp3_assert_transfer_mode(true); RAISE EXCEPTION 'MP3_MISSING_ACCEPTED'; EXCEPTION WHEN raise_exception THEN IF SQLERRM<>'PRODUCTION_MODE_INVALID' THEN RAISE; END IF; END;
 RAISE EXCEPTION 'MP3_PROBE_ROLLBACK';
 EXCEPTION WHEN raise_exception THEN IF SQLERRM<>'MP3_PROBE_ROLLBACK' THEN RAISE; END IF; END;
END $$;
SELECT 'MP3_TRANSFER_MODE_CORE_OK' AS resultat;
ROLLBACK;
