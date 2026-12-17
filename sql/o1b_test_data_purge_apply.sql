-- O1b : purge des donnees de test avant l'ouverture commerciale (decisions de Binh, 17/12/2026).
-- Supprime : toutes les commandes de test et ce qui en depend (articles, historique des statuts,
-- reservations de pieces et de stock, remises en vente, avis), ainsi que les demandes RGPD de test.
-- Puis la numerotation des commandes repart a 1 (la premiere vraie commande portera le n 1).
-- Conserve : comptes clients et administrateurs, favoris, catalogue, stock, reglages, journal des reglages, codes promo.
-- Le stock des bijoux normaux n'est PAS remis : lancer avant o1b_test_data_stock_list.sql et corriger a la main.
-- Prerequis : O1 deja applique (plus aucune facture). Tout est copie au prealable dans le schema prive o1b_backup.
-- Fenetre de maintenance : mode Production OFF, paiements suspendus. Retour arriere : o1b_test_data_purge_rollback.sql.
BEGIN;
SET LOCAL lock_timeout = '5s';
LOCK TABLE public.orders, public.order_items, public.order_status_history, public.product_holds, public.stock_holds,
           public.order_item_relists, public.reviews, public.data_requests, public.invoices, public.payment_incidents
  IN SHARE ROW EXCLUSIVE MODE;
DO $$ BEGIN
 IF (SELECT value FROM public.site_settings WHERE key = 'production_mode') IS DISTINCT FROM '{"enabled":false}'::jsonb THEN
   RAISE EXCEPTION 'O1B_MODE_NOT_OFF';
 END IF;
 IF (SELECT value->'transfer_enabled' FROM public.site_settings WHERE key = 'payment_methods') IS DISTINCT FROM 'false'::jsonb
    OR (SELECT value->'stripe_enabled' FROM public.site_settings WHERE key = 'payment_methods') IS DISTINCT FROM 'false'::jsonb THEN
   RAISE EXCEPTION 'O1B_PAYMENTS_NOT_SUSPENDED';
 END IF;
 IF EXISTS (SELECT 1 FROM public.invoices) THEN RAISE EXCEPTION 'O1B_INVOICES_PRESENT'; END IF;
 IF EXISTS (SELECT 1 FROM public.orders WHERE is_test IS DISTINCT FROM true) THEN RAISE EXCEPTION 'O1B_REAL_ORDERS_PRESENT'; END IF;
 IF EXISTS (SELECT 1 FROM public.reviews WHERE is_test IS DISTINCT FROM true) THEN RAISE EXCEPTION 'O1B_REAL_REVIEWS_PRESENT'; END IF;
 IF EXISTS (SELECT 1 FROM public.payment_incidents) THEN RAISE EXCEPTION 'O1B_INCIDENTS_PRESENT'; END IF;
 IF to_regnamespace('o1b_backup') IS NOT NULL THEN RAISE EXCEPTION 'O1B_ALREADY_APPLIED'; END IF;
END $$;

CREATE SCHEMA o1b_backup;
CREATE TABLE o1b_backup.orders               AS SELECT * FROM public.orders ORDER BY id;
CREATE TABLE o1b_backup.order_items          AS SELECT * FROM public.order_items ORDER BY id;
CREATE TABLE o1b_backup.order_status_history AS SELECT * FROM public.order_status_history ORDER BY id;
CREATE TABLE o1b_backup.product_holds        AS SELECT * FROM public.product_holds ORDER BY id;
CREATE TABLE o1b_backup.stock_holds          AS SELECT * FROM public.stock_holds ORDER BY id;
CREATE TABLE o1b_backup.order_item_relists   AS SELECT * FROM public.order_item_relists ORDER BY id;
CREATE TABLE o1b_backup.reviews              AS SELECT * FROM public.reviews ORDER BY id;
CREATE TABLE o1b_backup.data_requests        AS SELECT * FROM public.data_requests ORDER BY id;
CREATE TABLE o1b_backup.orders_sequence      AS
  SELECT pg_get_serial_sequence('public.orders', 'id') AS sequence_name,
         (SELECT coalesce(max(id), 0) FROM public.orders) AS max_id;
REVOKE ALL ON SCHEMA o1b_backup FROM PUBLIC;
REVOKE ALL ON ALL TABLES IN SCHEMA o1b_backup FROM PUBLIC;
DO $$
DECLARE r text;
BEGIN
 FOREACH r IN ARRAY ARRAY['anon', 'authenticated'] LOOP
   IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = r) THEN
     EXECUTE format('REVOKE ALL ON SCHEMA o1b_backup FROM %I', r);
     EXECUTE format('REVOKE ALL ON ALL TABLES IN SCHEMA o1b_backup FROM %I', r);
   END IF;
 END LOOP;
END $$;

DO $$
DECLARE v_n bigint;
BEGIN
 -- Les donnees rattachees aux commandes partent avec elles (ON DELETE CASCADE).
 DELETE FROM public.orders WHERE is_test;
 GET DIAGNOSTICS v_n = ROW_COUNT;
 IF v_n IS DISTINCT FROM (SELECT count(*) FROM o1b_backup.orders) THEN RAISE EXCEPTION 'O1B_ORDERS_COUNT_MISMATCH'; END IF;
 DELETE FROM public.data_requests;
 GET DIAGNOSTICS v_n = ROW_COUNT;
 IF v_n IS DISTINCT FROM (SELECT count(*) FROM o1b_backup.data_requests) THEN RAISE EXCEPTION 'O1B_REQUESTS_COUNT_MISMATCH'; END IF;
 IF EXISTS (SELECT 1 FROM public.orders) OR EXISTS (SELECT 1 FROM public.order_items) OR EXISTS (SELECT 1 FROM public.order_status_history)
    OR EXISTS (SELECT 1 FROM public.product_holds) OR EXISTS (SELECT 1 FROM public.stock_holds)
    OR EXISTS (SELECT 1 FROM public.order_item_relists) OR EXISTS (SELECT 1 FROM public.reviews) OR EXISTS (SELECT 1 FROM public.data_requests) THEN
   RAISE EXCEPTION 'O1B_DATA_REMAIN';
 END IF;
END $$;

-- Numerotation des commandes : repart a 1 (table vide verifiee ci-dessus).
ALTER TABLE public.orders ALTER COLUMN id RESTART WITH 1;
COMMIT;
