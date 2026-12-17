-- MP3-5c : controles apres installation. Aucune ecriture persistante (ROLLBACK).
BEGIN;
DO $test$
DECLARE v_admin uuid; v_res jsonb;
BEGIN
 -- Droits : les clientes et visiteurs n'accedent ni au registre ni aux fonctions.
 IF has_table_privilege('anon', 'public.order_item_relists', 'SELECT')
    OR has_table_privilege('authenticated', 'public.order_item_relists', 'INSERT')
    OR has_table_privilege('authenticated', 'public.order_item_relists', 'UPDATE')
    OR has_table_privilege('authenticated', 'public.order_item_relists', 'DELETE') THEN RAISE EXCEPTION 'T01_LEDGER_ACL'; END IF;
 IF NOT (SELECT relrowsecurity FROM pg_class WHERE oid = 'public.order_item_relists'::regclass) THEN RAISE EXCEPTION 'T02_RLS_OFF'; END IF;
 IF has_function_privilege('anon', 'public.admin_relist_items(bigint,jsonb,text)', 'EXECUTE')
    OR NOT has_function_privilege('authenticated', 'public.admin_relist_items(bigint,jsonb,text)', 'EXECUTE') THEN RAISE EXCEPTION 'T03_FUNCTION_ACL'; END IF;
 IF EXISTS (SELECT 1 FROM mp3_relist_backup.definitions b JOIN pg_proc p ON p.oid = b.function_oid
            WHERE p.proacl IS DISTINCT FROM b.acl OR p.proowner IS DISTINCT FROM b.owner_id
               OR pg_get_functiondef(p.oid) IS DISTINCT FROM b.installed) THEN RAISE EXCEPTION 'T04_DEFINITION_OR_ACL'; END IF;
 -- Non administrateur refuse.
 PERFORM set_config('request.jwt.claim.sub', gen_random_uuid()::text, true);
 BEGIN PERFORM public.admin_relist_items(0, NULL, NULL); RAISE EXCEPTION 'T05_NON_ADMIN_ACCEPTED';
 EXCEPTION WHEN raise_exception THEN IF SQLERRM <> 'FORBIDDEN' THEN RAISE; END IF; END;
 -- Administrateur : commande inexistante et lecture d'etat.
 SELECT user_id INTO v_admin FROM public.admin_users ORDER BY user_id LIMIT 1;
 IF v_admin IS NULL THEN RAISE EXCEPTION 'MP3_ADMIN_REQUIRED'; END IF;
 PERFORM set_config('request.jwt.claim.sub', v_admin::text, true);
 BEGIN PERFORM public.admin_relist_items(-1, NULL, NULL); RAISE EXCEPTION 'T06_MISSING_ORDER_ACCEPTED';
 EXCEPTION WHEN raise_exception THEN IF SQLERRM <> 'ORDER_NOT_FOUND' THEN RAISE; END IF; END;
 v_res := public.admin_relist_status((SELECT max(id) FROM public.orders));
 IF jsonb_typeof(v_res->'lines') IS DISTINCT FROM 'array' THEN RAISE EXCEPTION 'T07_STATUS_SHAPE'; END IF;
END
$test$;
SELECT 'MP3_RELIST_CORE_OK' AS resultat;
ROLLBACK;
