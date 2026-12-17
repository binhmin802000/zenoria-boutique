-- Restore the prior application first, with checkout suspended. Never erase used keys.
BEGIN;
SET LOCAL search_path='';
SET LOCAL lock_timeout='5s';
LOCK TABLE mp3_transfer_idem.attempts IN ACCESS EXCLUSIVE MODE;
DO $$ BEGIN
 IF (SELECT value->'transfer_enabled' FROM public.site_settings WHERE key='payment_methods') IS DISTINCT FROM 'false'::jsonb THEN RAISE EXCEPTION 'MP3_PAYMENTS_NOT_SUSPENDED'; END IF;
 IF EXISTS(SELECT 1 FROM mp3_transfer_idem.attempts) THEN RAISE EXCEPTION 'MP3_IDEMPOTENCY_HISTORY_PRESENT'; END IF;
END $$;
DROP FUNCTION public.mp3_create_transfer_once(uuid,uuid,text,text,jsonb,numeric,numeric,numeric,numeric,text,text,text,text,text,text,text,boolean);
DROP FUNCTION public.mp3_transfer_attempt(uuid,uuid,boolean);
DROP TABLE mp3_transfer_idem.attempts;
DROP SCHEMA mp3_transfer_idem;
NOTIFY pgrst, 'reload schema';
COMMIT;
