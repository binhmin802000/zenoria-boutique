-- O1b : controle apres purge des donnees de test. LECTURE SEULE (un seul SELECT).
-- Resultat attendu : resultat = O1B_PURGE_OK. N'affiche aucune donnee client.
SELECT
  CASE WHEN to_regclass('o1b_backup.orders') IS NOT NULL
        AND NOT EXISTS (SELECT 1 FROM public.orders)
        AND NOT EXISTS (SELECT 1 FROM public.order_items)
        AND NOT EXISTS (SELECT 1 FROM public.order_status_history)
        AND NOT EXISTS (SELECT 1 FROM public.product_holds)
        AND NOT EXISTS (SELECT 1 FROM public.stock_holds)
        AND NOT EXISTS (SELECT 1 FROM public.order_item_relists)
        AND NOT EXISTS (SELECT 1 FROM public.reviews)
        AND NOT EXISTS (SELECT 1 FROM public.data_requests)
        AND pg_sequence_last_value(pg_get_serial_sequence('public.orders', 'id')::regclass) IS NULL
        AND NOT has_schema_privilege('anon', 'o1b_backup', 'USAGE')
        AND NOT has_schema_privilege('authenticated', 'o1b_backup', 'USAGE')
       THEN 'O1B_PURGE_OK' ELSE 'O1B_PURGE_KO' END                         AS resultat,
  (SELECT count(*) FROM o1b_backup.orders)                                 AS commandes_sauvegardees,
  (SELECT count(*) FROM o1b_backup.reviews)                                AS avis_sauvegardes,
  (SELECT count(*) FROM o1b_backup.data_requests)                          AS demandes_rgpd_sauvegardees,
  (SELECT count(*) FROM public.orders)                                     AS commandes_restantes,
  pg_sequence_last_value(pg_get_serial_sequence('public.orders', 'id')::regclass) IS NULL AS numerotation_repart_a_1,
  (SELECT count(*) FROM auth.users)                                        AS comptes_conserves,
  (SELECT count(*) FROM public.customer_favorites)                         AS favoris_conserves,
  (SELECT count(*) FROM public.products)                                   AS produits_conserves;
