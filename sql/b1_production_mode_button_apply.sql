-- B1 : fonction du bouton « Mode Production / Test » de l'administration (decisions de Binh, 17/12/2026).
-- Cree public.admin_set_production_mode(p_enabled boolean), seul chemin prevu pour l'ecran :
--  - reservee aux administrateurs (is_admin) ;
--  - carte ET virement doivent etre coupes avant toute bascule, dans les deux sens ;
--  - vers Production : memes conditions que O3 (aucune commande en attente, aucune ancienne facture de test FA-,
--    coordonnees reelles et fictives valides, vendeur complet, protections MP2/MP3/MP8 et verrou carte O3 actifs) ;
--  - vers Test : autorise meme si de vraies commandes attendent leur virement (elles gardent leur nature) ;
--  - le changement est journalise par site_settings_log (declencheur existant).
-- Ne modifie AUCUN reglage et AUCUN droit existant (le droit direct des admins sur production_mode est conserve,
-- decision de Binh : traite avec H2). Prerequis : O3 installe (verrou o3_payment_lock).
-- Retour arriere : b1_production_mode_button_rollback.sql (supprime la fonction ; le mode reste tel quel).
BEGIN;
SET LOCAL lock_timeout = '5s';
DO $$ BEGIN
 IF to_regprocedure('public.o3_payment_lock()') IS NULL
    OR NOT EXISTS (SELECT 1 FROM pg_trigger WHERE tgname = 'o3_payment_lock' AND tgrelid = 'public.site_settings'::regclass AND tgenabled = 'O') THEN
   RAISE EXCEPTION 'B1_O3_MISSING';
 END IF;
 IF to_regprocedure('public.admin_set_production_mode(boolean)') IS NOT NULL THEN RAISE EXCEPTION 'B1_ALREADY_APPLIED'; END IF;
 IF to_regprocedure('public.is_admin()') IS NULL THEN RAISE EXCEPTION 'B1_IS_ADMIN_MISSING'; END IF;
END $$;

CREATE FUNCTION public.admin_set_production_mode(p_enabled boolean) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $fn$
DECLARE v_mode jsonb; v_pay jsonb; v_bank jsonb; v_bill jsonb; v_iban text;
BEGIN
 IF NOT coalesce(public.is_admin(), false) THEN RAISE EXCEPTION 'MODE_FORBIDDEN'; END IF;
 IF p_enabled IS NULL THEN RAISE EXCEPTION 'MODE_INVALID'; END IF;
 -- Meme ordre de verrouillage que mp3_assert_transfer_mode (cle triee) : une commande en cours de creation
 -- termine avant la bascule, ou voit le nouveau mode.
 PERFORM 1 FROM public.site_settings WHERE key IN ('payment_methods', 'production_mode') ORDER BY key FOR UPDATE;
 SELECT value INTO v_mode FROM public.site_settings WHERE key = 'production_mode';
 SELECT value INTO v_pay FROM public.site_settings WHERE key = 'payment_methods';
 IF jsonb_typeof(v_mode) IS DISTINCT FROM 'object' OR jsonb_typeof(v_mode->'enabled') IS DISTINCT FROM 'boolean' THEN
   RAISE EXCEPTION 'MODE_SETTING_INVALID';
 END IF;
 IF (v_mode->>'enabled')::boolean = p_enabled THEN RAISE EXCEPTION 'MODE_UNCHANGED'; END IF;
 IF v_pay->'stripe_enabled' IS DISTINCT FROM 'false'::jsonb OR v_pay->'transfer_enabled' IS DISTINCT FROM 'false'::jsonb THEN
   RAISE EXCEPTION 'MODE_PAYMENTS_NOT_SUSPENDED';
 END IF;
 IF p_enabled THEN
   IF EXISTS (SELECT 1 FROM public.orders WHERE status IN ('pending', 'pending_transfer')) THEN RAISE EXCEPTION 'MODE_PENDING_ORDERS'; END IF;
   IF EXISTS (SELECT 1 FROM public.invoices WHERE is_test AND number LIKE 'FA-%') THEN RAISE EXCEPTION 'MODE_LEGACY_TEST_INVOICES'; END IF;
   SELECT value INTO v_bank FROM public.site_settings WHERE key = 'bank_transfer';
   v_iban := upper(regexp_replace(coalesce(v_bank->>'iban', ''), '\s', '', 'g'));
   IF v_bank IS NULL OR btrim(coalesce(v_bank->>'beneficiary', '')) = '' OR v_iban = 'TEST-NON-UTILISABLE'
      OR NOT coalesce(public.is_valid_iban(v_iban), false)
      OR jsonb_typeof(v_bank->'delay_days') IS DISTINCT FROM 'number'
      OR (v_bank->>'delay_days')::numeric NOT BETWEEN 1 AND 60
      OR (v_bank ? 'grace_days' AND (jsonb_typeof(v_bank->'grace_days') IS DISTINCT FROM 'number' OR (v_bank->>'grace_days')::numeric NOT BETWEEN 0 AND 30)) THEN
     RAISE EXCEPTION 'MODE_BANK_NOT_READY';
   END IF;
   IF (SELECT value FROM public.site_settings WHERE key = 'bank_transfer_test') IS DISTINCT FROM '{"beneficiary":"ZENORIA TEST","iban":"TEST-NON-UTILISABLE","bic":""}'::jsonb THEN
     RAISE EXCEPTION 'MODE_TEST_BANK_INVALID';
   END IF;
   SELECT value INTO v_bill FROM public.site_settings WHERE key = 'billing';
   IF v_bill IS NULL OR btrim(coalesce(v_bill->>'seller_name', '')) = '' OR btrim(coalesce(v_bill->>'seller_address', '')) = ''
      OR btrim(coalesce(v_bill->>'seller_siret', '')) = '' THEN
     RAISE EXCEPTION 'MODE_SELLER_INCOMPLETE';
   END IF;
   IF to_regprocedure('public.mp3_assert_transfer_mode(boolean)') IS NULL
      OR to_regprocedure('public.customer_transfer_instructions(bigint)') IS NULL
      OR NOT EXISTS (SELECT 1 FROM pg_trigger WHERE tgname = 'mp2_orders_is_test_immutable' AND tgrelid = 'public.orders'::regclass AND tgenabled = 'O')
      OR NOT EXISTS (SELECT 1 FROM pg_trigger WHERE tgname = 'o3_payment_lock' AND tgrelid = 'public.site_settings'::regclass AND tgenabled = 'O')
      OR NOT EXISTS (SELECT 1 FROM pg_proc WHERE oid = to_regprocedure('public.issue_invoice_for_order(bigint)') AND prosrc LIKE '%LEGACY_TEST_INVOICES_PRESENT%')
      OR NOT EXISTS (SELECT 1 FROM pg_proc WHERE oid = to_regprocedure('public.create_transfer_order(uuid,text,jsonb,numeric,numeric,numeric,numeric,text,text,text,text,text,text,text,boolean)') AND prosrc LIKE '%mp3_assert_transfer_mode%') THEN
     RAISE EXCEPTION 'MODE_PROTECTIONS_MISSING';
   END IF;
 END IF;
 UPDATE public.site_settings SET value = jsonb_build_object('enabled', p_enabled) WHERE key = 'production_mode';
 IF NOT FOUND THEN RAISE EXCEPTION 'MODE_SETTING_INVALID'; END IF;
 RETURN jsonb_build_object('enabled', p_enabled);
END;
$fn$;
REVOKE ALL ON FUNCTION public.admin_set_production_mode(boolean) FROM PUBLIC;
DO $$
DECLARE r text;
BEGIN
 FOREACH r IN ARRAY ARRAY['anon', 'service_role'] LOOP
   IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = r) THEN
     EXECUTE format('REVOKE ALL ON FUNCTION public.admin_set_production_mode(boolean) FROM %I', r);
   END IF;
 END LOOP;
 IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'authenticated') THEN
   GRANT EXECUTE ON FUNCTION public.admin_set_production_mode(boolean) TO authenticated;
 END IF;
END $$;
COMMIT;
