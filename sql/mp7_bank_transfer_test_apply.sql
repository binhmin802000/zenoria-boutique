BEGIN;
DO $$ BEGIN
 IF (SELECT value FROM public.site_settings WHERE key='production_mode') IS DISTINCT FROM '{"enabled":false}'::jsonb THEN RAISE EXCEPTION 'MP7: mode must be OFF'; END IF;
 IF EXISTS (SELECT 1 FROM public.site_settings WHERE key='bank_transfer_test') THEN RAISE EXCEPTION 'MP7: already installed'; END IF;
 IF NOT EXISTS (SELECT 1 FROM public.site_settings WHERE key='bank_transfer') THEN RAISE EXCEPTION 'MP7: missing bank_transfer'; END IF;
END $$;
ALTER TABLE public.site_settings ADD CONSTRAINT site_settings_bank_transfer_test_valid CHECK (key <> 'bank_transfer_test' OR (value IS NOT NULL AND value = '{"beneficiary":"ZENORIA TEST","iban":"TEST-NON-UTILISABLE","bic":""}'::jsonb));
INSERT INTO public.site_settings(key,value) VALUES ('bank_transfer_test','{"beneficiary":"ZENORIA TEST","iban":"TEST-NON-UTILISABLE","bic":""}'::jsonb);
COMMIT;
SELECT key,value FROM public.site_settings WHERE key='bank_transfer_test';
