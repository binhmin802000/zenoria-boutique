BEGIN;
DO $$
DECLARE bad jsonb; rejected boolean; original jsonb;
BEGIN
 SELECT value INTO original FROM public.site_settings WHERE key='bank_transfer';
 IF (SELECT value FROM public.site_settings WHERE key='production_mode') IS DISTINCT FROM '{"enabled":false}'::jsonb THEN RAISE EXCEPTION 'MP7: mode not OFF'; END IF;
 IF (SELECT value FROM public.site_settings WHERE key='bank_transfer_test') IS DISTINCT FROM '{"beneficiary":"ZENORIA TEST","iban":"TEST-NON-UTILISABLE","bic":""}'::jsonb THEN RAISE EXCEPTION 'MP7: fixture incorrect'; END IF;
 FOREACH bad IN ARRAY ARRAY['{}'::jsonb,'null'::jsonb,'{"beneficiary":"ZENORIA TEST","iban":"FR0000000000000000000000000","bic":""}'::jsonb,'{"beneficiary":"ZENORIA TEST","iban":"TEST-NON-UTILISABLE","bic":"X"}'::jsonb,'{"beneficiary":"ZENORIA TEST","iban":"TEST-NON-UTILISABLE","bic":"","extra":true}'::jsonb] LOOP
  rejected:=false;
  BEGIN UPDATE public.site_settings SET value=bad WHERE key='bank_transfer_test'; EXCEPTION WHEN check_violation THEN rejected:=true; END;
  IF NOT rejected THEN RAISE EXCEPTION 'MP7: invalid fixture accepted'; END IF;
 END LOOP;
 IF (SELECT value FROM public.site_settings WHERE key='bank_transfer') IS DISTINCT FROM original THEN RAISE EXCEPTION 'MP7: commercial settings changed'; END IF;
 IF public.site_settings_mask_iban('{"iban":"TEST12345678901234567890"}'::jsonb)->>'iban' IS DISTINCT FROM 'TEST •••• 7890' THEN RAISE EXCEPTION 'MP7: masking failed'; END IF;
END $$;
SET LOCAL ROLE anon;
DO $$ BEGIN
 IF EXISTS (SELECT 1 FROM public.site_settings WHERE key IN ('bank_transfer','bank_transfer_test')) THEN RAISE EXCEPTION 'MP7: anonymous visibility'; END IF;
END $$;
RESET ROLE;
ROLLBACK;
-- Only valid if every preceding statement succeeded.
SELECT 'MP7_CORE_TEST_OK' AS result;
