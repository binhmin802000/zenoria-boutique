-- MP3-5d : controles apres installation. Aucune ecriture persistante (ROLLBACK).
BEGIN;
DO $test$
DECLARE v_admin uuid; v jsonb;
BEGIN
 IF has_table_privilege('anon', 'public.payment_incidents', 'SELECT')
    OR has_table_privilege('authenticated', 'public.payment_incidents', 'INSERT')
    OR has_table_privilege('authenticated', 'public.payment_incidents', 'UPDATE')
    OR has_table_privilege('authenticated', 'public.payment_incidents', 'DELETE') THEN RAISE EXCEPTION 'T01_TABLE_ACL'; END IF;
 IF NOT (SELECT relrowsecurity FROM pg_class WHERE oid = 'public.payment_incidents'::regclass) THEN RAISE EXCEPTION 'T02_RLS_OFF'; END IF;
 IF has_function_privilege('anon', 'public.admin_open_payment_incident(bigint,numeric,date,text,text)', 'EXECUTE') THEN RAISE EXCEPTION 'T03_FUNCTION_ACL'; END IF;
 IF NOT EXISTS (SELECT 1 FROM pg_trigger WHERE tgname = 'orders_incident_guard' AND tgrelid = 'public.orders'::regclass AND tgenabled = 'O') THEN RAISE EXCEPTION 'T04_GUARD_MISSING'; END IF;
 PERFORM set_config('request.jwt.claim.sub', gen_random_uuid()::text, true);
 BEGIN PERFORM public.admin_payment_incidents('open'); RAISE EXCEPTION 'T05_NON_ADMIN_ACCEPTED';
 EXCEPTION WHEN raise_exception THEN IF SQLERRM <> 'FORBIDDEN' THEN RAISE; END IF; END;
 SELECT user_id INTO v_admin FROM public.admin_users ORDER BY user_id LIMIT 1;
 IF v_admin IS NULL THEN RAISE EXCEPTION 'MP3_ADMIN_REQUIRED'; END IF;
 PERFORM set_config('request.jwt.claim.sub', v_admin::text, true);
 v := public.admin_payment_incidents('open');
 IF jsonb_typeof(v) IS DISTINCT FROM 'array' THEN RAISE EXCEPTION 'T06_SHAPE'; END IF;
 BEGIN PERFORM public.admin_open_payment_incident(-1, 10, (now() AT TIME ZONE 'Europe/Paris')::date, 'other', 'x'); RAISE EXCEPTION 'T07_MISSING_ORDER';
 EXCEPTION WHEN raise_exception THEN IF SQLERRM <> 'ORDER_NOT_FOUND' THEN RAISE; END IF; END;
END
$test$;
SELECT 'MP3_INCIDENT_CORE_OK' AS resultat;
ROLLBACK;
