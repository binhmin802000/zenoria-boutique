-- O3 : retour du site en mode Test (incident apres l'ouverture). Paiements suspendus obligatoires.
-- Les commandes et factures deja creees gardent leur classement (is_test immuable, factures figees) :
-- une commande reelle reste reelle, avec ses vraies coordonnees bancaires et sa facture FA-.
-- Le verrou carte reste installe : il n'agit qu'en mode Production.
BEGIN;
SET LOCAL lock_timeout = '5s';
LOCK TABLE public.site_settings IN SHARE ROW EXCLUSIVE MODE;
DO $$ BEGIN
 IF (SELECT value FROM public.site_settings WHERE key = 'production_mode') IS DISTINCT FROM '{"enabled":true}'::jsonb THEN
   RAISE EXCEPTION 'O3_MODE_NOT_ON';
 END IF;
 IF (SELECT value FROM public.site_settings WHERE key = 'payment_methods') IS DISTINCT FROM '{"stripe_enabled":false,"transfer_enabled":false}'::jsonb THEN
   RAISE EXCEPTION 'O3_PAYMENTS_NOT_SUSPENDED';
 END IF;
END $$;
UPDATE public.site_settings SET value = '{"enabled":false}'::jsonb WHERE key = 'production_mode';
DO $$ BEGIN
 IF (SELECT value FROM public.site_settings WHERE key = 'production_mode') IS DISTINCT FROM '{"enabled":false}'::jsonb THEN RAISE EXCEPTION 'O3_SWITCH_FAILED'; END IF;
END $$;
COMMIT;
