-- Isolated database only, after apply. Uses an existing recipe account. No orders created.
BEGIN;
SET LOCAL search_path='';
DO $$ DECLARE u uuid; k uuid:=gen_random_uuid(); BEGIN
 IF (SELECT value->'enabled' FROM public.site_settings WHERE key='production_mode') IS DISTINCT FROM 'false'::jsonb OR (SELECT value->'transfer_enabled' FROM public.site_settings WHERE key='payment_methods') IS DISTINCT FROM 'false'::jsonb THEN RAISE EXCEPTION 'MP3_UNSAFE_TEST_MODE'; END IF;
 SELECT id INTO u FROM auth.users ORDER BY id LIMIT 1;
 IF u IS NULL THEN RAISE EXCEPTION 'MP3_TEST_ACCOUNT_REQUIRED'; END IF;
 IF has_function_privilege('anon','public.mp3_transfer_attempt(uuid,uuid,boolean)','EXECUTE') OR has_function_privilege('authenticated','public.mp3_create_transfer_once(uuid,uuid,text,text,jsonb,numeric,numeric,numeric,numeric,text,text,text,text,text,text,text,boolean)','EXECUTE') OR NOT has_function_privilege('service_role','public.mp3_create_transfer_once(uuid,uuid,text,text,jsonb,numeric,numeric,numeric,numeric,text,text,text,text,text,text,text,boolean)','EXECUTE') THEN RAISE EXCEPTION 'MP3_ACL_FAILED'; END IF;
 IF public.mp3_transfer_attempt(u,k,false)->>'state' IS DISTINCT FROM 'missing' THEN RAISE EXCEPTION 'MP3_LOOKUP_FAILED'; END IF;
 IF public.mp3_transfer_attempt(u,k,true)->>'state' IS DISTINCT FROM 'retired' OR public.mp3_transfer_attempt(u,k,false)->>'state' IS DISTINCT FROM 'retired' THEN RAISE EXCEPTION 'MP3_RETIRE_FAILED'; END IF;
 BEGIN
   PERFORM public.mp3_create_transfer_once(u,k,repeat('a',64),NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,true);
   RAISE EXCEPTION 'MP3_RETIRED_KEY_ACCEPTED';
 EXCEPTION WHEN raise_exception THEN IF SQLERRM <> 'IDEMPOTENCY_RETIRED' THEN RAISE; END IF; END;
END $$;
SELECT 'MP3_IDEMPOTENCY_CORE_OK' AS result;
ROLLBACK;
