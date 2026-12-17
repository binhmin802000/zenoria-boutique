-- O1 : purge des factures de test avant l'ouverture commerciale (decision de Binh, 17/12/2026).
-- Avant MP8, les factures de test etaient numerotees FA-. Tant qu'il en reste pour une annee,
-- issue_invoice_for_order refuse toute facture reelle de cette annee (LEGACY_TEST_INVOICES_PRESENT),
-- ce qui ferait echouer la confirmation d'un vrai virement (admin_confirm_transfer).
-- Ce script supprime TOUTES les factures de test, apres copie integrale dans le schema prive o1_backup.
-- Aucune facture reelle ne peut etre touchee : le script refuse de tourner s'il en existe une.
-- Les commandes de test et les compteurs de factures ne sont pas modifies.
-- Fenetre de maintenance : mode Production OFF, paiements suspendus. Retour arriere : o1_test_invoices_purge_rollback.sql.
BEGIN;
SET LOCAL lock_timeout = '5s';
LOCK TABLE public.orders, public.invoices, public.invoice_counters IN SHARE ROW EXCLUSIVE MODE;
DO $$ BEGIN
 IF (SELECT value FROM public.site_settings WHERE key = 'production_mode') IS DISTINCT FROM '{"enabled":false}'::jsonb THEN
   RAISE EXCEPTION 'O1_MODE_NOT_OFF';
 END IF;
 IF (SELECT value->'transfer_enabled' FROM public.site_settings WHERE key = 'payment_methods') IS DISTINCT FROM 'false'::jsonb
    OR (SELECT value->'stripe_enabled' FROM public.site_settings WHERE key = 'payment_methods') IS DISTINCT FROM 'false'::jsonb THEN
   RAISE EXCEPTION 'O1_PAYMENTS_NOT_SUSPENDED';
 END IF;
 IF EXISTS (SELECT 1 FROM public.orders WHERE is_test IS DISTINCT FROM true) THEN RAISE EXCEPTION 'O1_REAL_ORDERS_PRESENT'; END IF;
 IF EXISTS (SELECT 1 FROM public.invoices WHERE is_test IS DISTINCT FROM true) THEN RAISE EXCEPTION 'O1_REAL_INVOICES_PRESENT'; END IF;
 IF to_regnamespace('o1_backup') IS NOT NULL THEN RAISE EXCEPTION 'O1_ALREADY_APPLIED'; END IF;
END $$;

CREATE SCHEMA o1_backup;
CREATE TABLE o1_backup.invoices AS SELECT * FROM public.invoices ORDER BY id;
CREATE TABLE o1_backup.invoice_counters AS SELECT * FROM public.invoice_counters ORDER BY year, is_test;
REVOKE ALL ON SCHEMA o1_backup FROM PUBLIC;
REVOKE ALL ON ALL TABLES IN SCHEMA o1_backup FROM PUBLIC;
DO $$
DECLARE r text;
BEGIN
 FOREACH r IN ARRAY ARRAY['anon', 'authenticated'] LOOP
   IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = r) THEN
     EXECUTE format('REVOKE ALL ON SCHEMA o1_backup FROM %I', r);
     EXECUTE format('REVOKE ALL ON ALL TABLES IN SCHEMA o1_backup FROM %I', r);
   END IF;
 END LOOP;
END $$;

DO $$
DECLARE v_saved bigint; v_deleted bigint;
BEGIN
 SELECT count(*) INTO v_saved FROM o1_backup.invoices;
 IF v_saved IS DISTINCT FROM (SELECT count(*) FROM public.invoices) THEN RAISE EXCEPTION 'O1_BACKUP_INCOMPLETE'; END IF;
 DELETE FROM public.invoices WHERE is_test;
 GET DIAGNOSTICS v_deleted = ROW_COUNT;
 IF v_deleted IS DISTINCT FROM v_saved THEN RAISE EXCEPTION 'O1_COUNT_MISMATCH'; END IF;
 IF EXISTS (SELECT 1 FROM public.invoices) THEN RAISE EXCEPTION 'O1_INVOICES_REMAIN'; END IF;
 IF EXISTS (SELECT * FROM public.invoice_counters EXCEPT SELECT * FROM o1_backup.invoice_counters) THEN RAISE EXCEPTION 'O1_COUNTERS_CHANGED'; END IF;
END $$;
COMMIT;
