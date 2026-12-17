-- B1 : controle apres installation de la fonction du bouton Mode Production / Test. LECTURE SEULE (un seul SELECT).
-- Resultat attendu : resultat = B1_BUTTON_OK. N'affiche ni coordonnees bancaires ni donnees client.
WITH f AS (SELECT to_regprocedure('public.admin_set_production_mode(boolean)') AS oid)
SELECT CASE WHEN f.oid IS NOT NULL
             AND p.prosecdef
             AND coalesce(array_to_string(p.proconfig, ','), '') = 'search_path=""'
             AND NOT has_function_privilege('anon', f.oid, 'EXECUTE')
             AND has_function_privilege('authenticated', f.oid, 'EXECUTE')
             AND EXISTS (SELECT 1 FROM pg_trigger WHERE tgname = 'o3_payment_lock' AND tgrelid = 'public.site_settings'::regclass AND tgenabled = 'O')
            THEN 'B1_BUTTON_OK' ELSE 'B1_BUTTON_KO' END                                 AS resultat,
       f.oid IS NOT NULL                                                              AS fonction_presente,
       coalesce(p.prosecdef, false)                                                   AS droits_proprietaire,
       coalesce(array_to_string(p.proconfig, ','), '') = 'search_path=""'             AS search_path_vide,
       f.oid IS NOT NULL AND NOT has_function_privilege('anon', f.oid, 'EXECUTE')     AS visiteur_sans_acces,
       f.oid IS NOT NULL AND has_function_privilege('authenticated', f.oid, 'EXECUTE') AS compte_connecte_autorise,
       EXISTS (SELECT 1 FROM pg_trigger WHERE tgname = 'o3_payment_lock' AND tgrelid = 'public.site_settings'::regclass AND tgenabled = 'O') AS verrou_carte_actif,
       (SELECT value->>'enabled' FROM public.site_settings WHERE key = 'production_mode') AS mode_production_actuel
  FROM f LEFT JOIN pg_proc p ON p.oid = f.oid;
