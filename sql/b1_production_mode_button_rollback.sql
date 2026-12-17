-- B1 : retour arriere. Supprime la fonction du bouton Mode Production / Test.
-- Le mode Production actuel, les reglages, le verrou carte O3 et les droits existants ne sont PAS modifies.
-- Apres ce script, le bouton de l'ecran echoue (fonction absente) : la bascule se fait de nouveau par les scripts O3.
BEGIN;
SET LOCAL lock_timeout = '5s';
DO $$ BEGIN
 IF to_regprocedure('public.admin_set_production_mode(boolean)') IS NULL THEN RAISE EXCEPTION 'B1_NOT_APPLIED'; END IF;
END $$;
DROP FUNCTION public.admin_set_production_mode(boolean);
DO $$ BEGIN
 IF to_regprocedure('public.admin_set_production_mode(boolean)') IS NOT NULL THEN RAISE EXCEPTION 'B1_ROLLBACK_FAILED'; END IF;
END $$;
COMMIT;
