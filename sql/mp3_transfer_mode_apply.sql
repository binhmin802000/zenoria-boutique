BEGIN;
SET LOCAL lock_timeout = '5s';
LOCK TABLE public.orders, public.products, public.product_holds, public.stock_holds IN ACCESS EXCLUSIVE MODE;
LOCK TABLE public.site_settings IN SHARE ROW EXCLUSIVE MODE;
DO $$ BEGIN
 IF (SELECT value FROM public.site_settings WHERE key='production_mode') IS DISTINCT FROM '{"enabled":false}'::jsonb OR (SELECT value FROM public.site_settings WHERE key='payment_methods') IS DISTINCT FROM '{"stripe_enabled":false,"transfer_enabled":false}'::jsonb THEN RAISE EXCEPTION 'MP3_PAYMENTS_NOT_SUSPENDED'; END IF;
 IF EXISTS(SELECT 1 FROM public.orders WHERE is_test IS DISTINCT FROM true OR status IN ('pending','pending_transfer')) OR EXISTS(SELECT 1 FROM public.stock_holds WHERE status='active') OR EXISTS(SELECT 1 FROM public.product_holds WHERE status='active') THEN RAISE EXCEPTION 'MP3_UNSAFE_STATE'; END IF;
END $$;
CREATE SCHEMA mp3_transfer_mode_backup;
REVOKE ALL ON SCHEMA mp3_transfer_mode_backup FROM PUBLIC, anon, authenticated, service_role;
CREATE TABLE mp3_transfer_mode_backup.definition AS SELECT pg_get_functiondef('public.create_transfer_order(uuid,text,jsonb,numeric,numeric,numeric,numeric,text,text,text,text,text,text,text,boolean)'::regprocedure) AS original, NULL::text AS installed;
REVOKE ALL ON TABLE mp3_transfer_mode_backup.definition FROM PUBLIC, anon, authenticated, service_role;
CREATE FUNCTION public.mp3_assert_transfer_mode(p_is_test boolean) RETURNS void
LANGUAGE plpgsql SECURITY INVOKER SET search_path TO '' AS $guard$
DECLARE v_mode jsonb; v_payment jsonb;
BEGIN
 IF p_is_test IS NULL THEN RAISE EXCEPTION 'INVALID_ITEMS'; END IF;
 PERFORM key FROM public.site_settings WHERE key IN ('production_mode','payment_methods') ORDER BY key FOR SHARE;
 SELECT value INTO v_mode FROM public.site_settings WHERE key='production_mode';
 SELECT value INTO v_payment FROM public.site_settings WHERE key='payment_methods';
 IF jsonb_typeof(v_mode) IS DISTINCT FROM 'object' OR jsonb_typeof(v_mode->'enabled') IS DISTINCT FROM 'boolean' THEN RAISE EXCEPTION 'PRODUCTION_MODE_INVALID'; END IF;
 IF jsonb_typeof(v_payment) IS DISTINCT FROM 'object' OR jsonb_typeof(v_payment->'transfer_enabled') IS DISTINCT FROM 'boolean' OR jsonb_typeof(v_payment->'stripe_enabled') IS DISTINCT FROM 'boolean' THEN RAISE EXCEPTION 'PAYMENT_CONFIG_INVALID'; END IF;
 IF v_payment->'transfer_enabled' IS DISTINCT FROM 'true'::jsonb THEN RAISE EXCEPTION 'TRANSFER_DISABLED'; END IF;
 IF p_is_test IS DISTINCT FROM NOT ((v_mode->>'enabled')::boolean) THEN RAISE EXCEPTION 'PRODUCTION_MODE_CHANGED'; END IF;
END;
$guard$;
REVOKE ALL ON FUNCTION public.mp3_assert_transfer_mode(boolean) FROM PUBLIC, anon, authenticated, service_role;
DO $patch$ DECLARE d text; n text; pat text := $regex$if\s+p_is_test\s+is\s+null\s+then\s+raise\s+exception\s+'INVALID_ITEMS';\s*end\s+if;\s*select\s+value\s+into\s+v_settings\s+from\s+public\.site_settings\s+where\s+key\s*=\s*'payment_methods';\s*if\s+coalesce\(v_settings\s*->>\s*'transfer_enabled',\s*'false'\)\s*<>\s*'true'\s+then\s+raise\s+exception\s+'TRANSFER_DISABLED';\s*end\s+if;$regex$; BEGIN
 SELECT original INTO STRICT d FROM mp3_transfer_mode_backup.definition;
 IF (SELECT count(*) FROM regexp_matches(d,pat,'g')) <> 1 THEN RAISE EXCEPTION 'MP3_SOURCE_CHANGED'; END IF;
 n:=regexp_replace(d,pat,'PERFORM public.mp3_assert_transfer_mode(p_is_test);');
 EXECUTE n;
 UPDATE mp3_transfer_mode_backup.definition SET installed=pg_get_functiondef('public.create_transfer_order(uuid,text,jsonb,numeric,numeric,numeric,numeric,text,text,text,text,text,text,text,boolean)'::regprocedure);
 IF has_function_privilege('anon','public.create_transfer_order(uuid,text,jsonb,numeric,numeric,numeric,numeric,text,text,text,text,text,text,text,boolean)','EXECUTE') OR has_function_privilege('authenticated','public.create_transfer_order(uuid,text,jsonb,numeric,numeric,numeric,numeric,text,text,text,text,text,text,text,boolean)','EXECUTE') OR NOT has_function_privilege('service_role','public.create_transfer_order(uuid,text,jsonb,numeric,numeric,numeric,numeric,text,text,text,text,text,text,text,boolean)','EXECUTE') THEN RAISE EXCEPTION 'MP3_ACL_FAILED'; END IF;
END $patch$;
COMMIT;
