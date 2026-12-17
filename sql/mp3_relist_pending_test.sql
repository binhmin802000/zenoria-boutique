-- MP3-5c partie 2 : controles apres installation. Aucune ecriture (ROLLBACK).
BEGIN;
DO $test$
DECLARE v_admin uuid; v jsonb;
BEGIN
 IF has_function_privilege('anon', 'public.admin_relist_pending()', 'EXECUTE')
    OR NOT has_function_privilege('authenticated', 'public.admin_relist_pending()', 'EXECUTE') THEN RAISE EXCEPTION 'T01_ACL'; END IF;
 PERFORM set_config('request.jwt.claim.sub', gen_random_uuid()::text, true);
 BEGIN PERFORM public.admin_relist_pending(); RAISE EXCEPTION 'T02_NON_ADMIN_ACCEPTED';
 EXCEPTION WHEN raise_exception THEN IF SQLERRM <> 'FORBIDDEN' THEN RAISE; END IF; END;
 SELECT user_id INTO v_admin FROM public.admin_users ORDER BY user_id LIMIT 1;
 IF v_admin IS NULL THEN RAISE EXCEPTION 'MP3_ADMIN_REQUIRED'; END IF;
 PERFORM set_config('request.jwt.claim.sub', v_admin::text, true);
 v := public.admin_relist_pending();
 IF jsonb_typeof(v) IS DISTINCT FROM 'array' THEN RAISE EXCEPTION 'T03_SHAPE'; END IF;
 IF EXISTS (SELECT 1 FROM jsonb_array_elements(v) e WHERE (e->>'remaining')::int < 1) THEN RAISE EXCEPTION 'T04_ZERO_LISTED'; END IF;
END
$test$;
SELECT 'MP3_RELIST_PENDING_OK' AS resultat;
ROLLBACK;
