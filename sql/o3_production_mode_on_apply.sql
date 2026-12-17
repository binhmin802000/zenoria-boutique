-- O3 : bascule du site en mode Production (ouverture commerciale, virement seul). Methode A validee par Binh.
-- 1) Verifie toutes les conditions de l'ouverture ; refuse au moindre ecart (aucune modification).
-- 2) Installe le verrou carte (decision de Binh, 17/12/2026) : tant que le mode Production est actif,
--    la base refuse d'activer la carte bancaire (cle Stripe de test), et refuse de passer en Production
--    si la carte est active. Les reglages payment_methods et production_mode ne peuvent plus etre supprimes.
--    Le verrou n'a pas d'echeance : seul le futur chantier « Stripe Production » le retirera.
-- 3) Passe production_mode a {"enabled":true} (journalise automatiquement par site_settings_log).
-- Fenetre de maintenance : paiements suspendus. Prerequis : O1 et O1b appliques.
-- Retour en mode Test : o3_production_mode_off_rollback.sql. Retrait du verrou (incident seulement) : o3_payment_lock_rollback.sql.
BEGIN;
SET LOCAL lock_timeout = '5s';
LOCK TABLE public.site_settings, public.orders, public.invoices IN SHARE ROW EXCLUSIVE MODE;
DO $$
DECLARE v_bank jsonb; v_bill jsonb; v_iban text;
BEGIN
 IF (SELECT value FROM public.site_settings WHERE key = 'production_mode') IS DISTINCT FROM '{"enabled":false}'::jsonb THEN
   RAISE EXCEPTION 'O3_MODE_NOT_OFF';
 END IF;
 IF (SELECT value FROM public.site_settings WHERE key = 'payment_methods') IS DISTINCT FROM '{"stripe_enabled":false,"transfer_enabled":false}'::jsonb THEN
   RAISE EXCEPTION 'O3_PAYMENTS_NOT_SUSPENDED';
 END IF;
 IF EXISTS (SELECT 1 FROM public.orders WHERE status IN ('pending', 'pending_transfer')) THEN RAISE EXCEPTION 'O3_PENDING_ORDERS'; END IF;
 IF EXISTS (SELECT 1 FROM public.invoices WHERE is_test AND number LIKE 'FA-%') THEN RAISE EXCEPTION 'O3_LEGACY_TEST_INVOICES'; END IF;
 SELECT value INTO v_bank FROM public.site_settings WHERE key = 'bank_transfer';
 v_iban := upper(regexp_replace(coalesce(v_bank->>'iban', ''), '\s', '', 'g'));
 IF v_bank IS NULL OR btrim(coalesce(v_bank->>'beneficiary', '')) = '' OR v_iban = 'TEST-NON-UTILISABLE'
    OR NOT coalesce(public.is_valid_iban(v_iban), false)
    OR jsonb_typeof(v_bank->'delay_days') IS DISTINCT FROM 'number'
    OR (v_bank->>'delay_days')::numeric NOT BETWEEN 1 AND 60
    OR (v_bank ? 'grace_days' AND (jsonb_typeof(v_bank->'grace_days') IS DISTINCT FROM 'number' OR (v_bank->>'grace_days')::numeric NOT BETWEEN 0 AND 30)) THEN
   RAISE EXCEPTION 'O3_BANK_NOT_READY';
 END IF;
 IF (SELECT value FROM public.site_settings WHERE key = 'bank_transfer_test') IS DISTINCT FROM '{"beneficiary":"ZENORIA TEST","iban":"TEST-NON-UTILISABLE","bic":""}'::jsonb THEN
   RAISE EXCEPTION 'O3_TEST_BANK_INVALID';
 END IF;
 SELECT value INTO v_bill FROM public.site_settings WHERE key = 'billing';
 IF v_bill IS NULL OR btrim(coalesce(v_bill->>'seller_name', '')) = '' OR btrim(coalesce(v_bill->>'seller_address', '')) = ''
    OR btrim(coalesce(v_bill->>'seller_siret', '')) = '' THEN
   RAISE EXCEPTION 'O3_SELLER_INCOMPLETE';
 END IF;
 IF to_regprocedure('public.mp3_assert_transfer_mode(boolean)') IS NULL
    OR to_regprocedure('public.customer_transfer_instructions(bigint)') IS NULL
    OR NOT EXISTS (SELECT 1 FROM pg_trigger WHERE tgname = 'mp2_orders_is_test_immutable' AND tgrelid = 'public.orders'::regclass AND tgenabled = 'O')
    OR NOT EXISTS (SELECT 1 FROM pg_proc WHERE oid = to_regprocedure('public.issue_invoice_for_order(bigint)') AND prosrc LIKE '%LEGACY_TEST_INVOICES_PRESENT%')
    OR NOT EXISTS (SELECT 1 FROM pg_proc WHERE oid = to_regprocedure('public.create_transfer_order(uuid,text,jsonb,numeric,numeric,numeric,numeric,text,text,text,text,text,text,text,boolean)') AND prosrc LIKE '%mp3_assert_transfer_mode%') THEN
   RAISE EXCEPTION 'O3_PROTECTIONS_MISSING';
 END IF;
END $$;

-- Verrou carte / reglages obligatoires.
CREATE OR REPLACE FUNCTION public.o3_payment_lock()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $function$
DECLARE v jsonb;
BEGIN
 IF TG_OP IN ('UPDATE', 'DELETE') AND OLD.key IN ('payment_methods', 'production_mode')
    AND (TG_OP = 'DELETE' OR NEW.key IS DISTINCT FROM OLD.key) THEN
   RAISE EXCEPTION 'SETTING_REQUIRED';
 END IF;
 IF TG_OP = 'DELETE' THEN RETURN OLD; END IF;
 IF NEW.key = 'payment_methods' AND (NEW.value->>'stripe_enabled') IS DISTINCT FROM 'false' THEN
   SELECT value INTO v FROM public.site_settings WHERE key = 'production_mode' FOR SHARE;
   IF (v->>'enabled') = 'true' THEN RAISE EXCEPTION 'CARD_REQUIRES_STRIPE_PRODUCTION'; END IF;
 ELSIF NEW.key = 'production_mode' AND (NEW.value->>'enabled') = 'true' THEN
   SELECT value INTO v FROM public.site_settings WHERE key = 'payment_methods' FOR SHARE;
   IF v IS NULL OR (v->>'stripe_enabled') IS DISTINCT FROM 'false' THEN RAISE EXCEPTION 'CARD_REQUIRES_STRIPE_PRODUCTION'; END IF;
 END IF;
 RETURN NEW;
END $function$;
REVOKE ALL ON FUNCTION public.o3_payment_lock() FROM PUBLIC;
DO $$
DECLARE r text;
BEGIN
 FOREACH r IN ARRAY ARRAY['anon', 'authenticated'] LOOP
   IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = r) THEN EXECUTE format('REVOKE ALL ON FUNCTION public.o3_payment_lock() FROM %I', r); END IF;
 END LOOP;
END $$;
DROP TRIGGER IF EXISTS o3_payment_lock ON public.site_settings;
CREATE TRIGGER o3_payment_lock BEFORE INSERT OR UPDATE OR DELETE ON public.site_settings
  FOR EACH ROW EXECUTE FUNCTION public.o3_payment_lock();

UPDATE public.site_settings SET value = '{"enabled":true}'::jsonb WHERE key = 'production_mode';

DO $$ BEGIN
 IF (SELECT value FROM public.site_settings WHERE key = 'production_mode') IS DISTINCT FROM '{"enabled":true}'::jsonb THEN RAISE EXCEPTION 'O3_SWITCH_FAILED'; END IF;
END $$;
COMMIT;
