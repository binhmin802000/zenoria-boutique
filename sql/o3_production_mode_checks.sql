-- O3 : controle apres bascule en mode Production. LECTURE SEULE (un seul SELECT).
-- Resultat attendu : resultat = O3_PRODUCTION_OK. N'affiche ni IBAN, ni BIC, ni beneficiaire, ni SIRET : uniquement oui / non.
WITH s AS (
  SELECT (SELECT value FROM public.site_settings WHERE key = 'production_mode')   AS mode,
         (SELECT value FROM public.site_settings WHERE key = 'payment_methods')   AS pay,
         (SELECT value FROM public.site_settings WHERE key = 'bank_transfer')     AS bank,
         (SELECT value FROM public.site_settings WHERE key = 'bank_transfer_test') AS test_bank,
         (SELECT value FROM public.site_settings WHERE key = 'billing')           AS bill
), c AS (
  SELECT (mode = '{"enabled":true}'::jsonb)                                                        AS mode_production,
         ((pay->>'stripe_enabled') = 'false')                                                      AS carte_coupee,
         coalesce((pay->>'transfer_enabled')::boolean, false)                                      AS virement_actif,
         EXISTS (SELECT 1 FROM pg_trigger WHERE tgname = 'o3_payment_lock' AND tgrelid = 'public.site_settings'::regclass AND tgenabled = 'O') AS verrou_carte_actif,
         (btrim(coalesce(bank->>'beneficiary', '')) <> ''
          AND coalesce(public.is_valid_iban(upper(regexp_replace(coalesce(bank->>'iban', ''), '\s', '', 'g'))), false)
          AND upper(regexp_replace(coalesce(bank->>'iban', ''), '\s', '', 'g')) <> 'TEST-NON-UTILISABLE') AS coordonnees_reelles_valides,
         (test_bank = '{"beneficiary":"ZENORIA TEST","iban":"TEST-NON-UTILISABLE","bic":""}'::jsonb) AS coordonnees_test_conformes,
         (btrim(coalesce(bill->>'seller_name', '')) <> '' AND btrim(coalesce(bill->>'seller_address', '')) <> ''
          AND btrim(coalesce(bill->>'seller_siret', '')) <> '')                                   AS vendeur_complet,
         NOT EXISTS (SELECT 1 FROM public.invoices WHERE is_test AND number LIKE 'FA-%')           AS facturation_reelle_debloquee
    FROM s
)
SELECT CASE WHEN mode_production AND carte_coupee AND verrou_carte_actif AND coordonnees_reelles_valides
             AND coordonnees_test_conformes AND vendeur_complet AND facturation_reelle_debloquee
            THEN 'O3_PRODUCTION_OK' ELSE 'O3_PRODUCTION_KO' END AS resultat,
       mode_production, carte_coupee, virement_actif, verrou_carte_actif, coordonnees_reelles_valides,
       coordonnees_test_conformes, vendeur_complet, facturation_reelle_debloquee
  FROM c;
