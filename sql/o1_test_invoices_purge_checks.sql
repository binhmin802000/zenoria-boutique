-- O1 : controle apres purge des factures de test. LECTURE SEULE (un seul SELECT).
-- Resultat attendu : resultat = O1_PURGE_OK. N'affiche aucune donnee client ni bancaire.
SELECT
  CASE WHEN to_regclass('o1_backup.invoices') IS NOT NULL
        AND NOT EXISTS (SELECT 1 FROM public.invoices WHERE is_test AND number LIKE 'FA-%')
        AND NOT EXISTS (SELECT 1 FROM public.invoices WHERE NOT is_test)
        AND NOT EXISTS (SELECT 1 FROM public.orders WHERE NOT is_test)
        AND NOT has_schema_privilege('anon', 'o1_backup', 'USAGE')
        AND NOT has_schema_privilege('authenticated', 'o1_backup', 'USAGE')
       THEN 'O1_PURGE_OK' ELSE 'O1_PURGE_KO' END                                             AS resultat,
  (SELECT count(*) FROM o1_backup.invoices)                                                  AS factures_sauvegardees,
  (SELECT count(*) FROM public.invoices)                                                     AS factures_restantes,
  (SELECT count(*) FROM public.invoices WHERE is_test AND number LIKE 'FA-%')                AS anciennes_fa_test,
  (SELECT string_agg(year || CASE WHEN is_test THEN ' test=' ELSE ' reel=' END || last_seq, ', '
                     ORDER BY year, is_test) FROM public.invoice_counters)                  AS compteurs;
