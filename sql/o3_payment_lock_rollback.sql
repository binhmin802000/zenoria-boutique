-- O3 : retrait du verrou carte. A N'UTILISER QU'EN CAS D'INCIDENT sur le verrou lui-meme, mode Test obligatoire.
-- Le retrait normal du verrou fera partie du futur chantier « Stripe Production » (cle sk_live, webhook, code carte).
BEGIN;
SET LOCAL lock_timeout = '5s';
LOCK TABLE public.site_settings IN SHARE ROW EXCLUSIVE MODE;
DO $$ BEGIN
 IF (SELECT value FROM public.site_settings WHERE key = 'production_mode') IS DISTINCT FROM '{"enabled":false}'::jsonb THEN
   RAISE EXCEPTION 'O3_MODE_NOT_OFF';
 END IF;
 IF NOT EXISTS (SELECT 1 FROM pg_trigger WHERE tgname = 'o3_payment_lock' AND tgrelid = 'public.site_settings'::regclass) THEN
   RAISE EXCEPTION 'O3_LOCK_MISSING';
 END IF;
END $$;
DROP TRIGGER o3_payment_lock ON public.site_settings;
DROP FUNCTION public.o3_payment_lock();
COMMIT;
