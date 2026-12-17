-- No order writes. Run after apply.
BEGIN;
SET LOCAL TIME ZONE 'UTC';
DO $$ BEGIN
 IF public.mp3_transfer_cancel_at('2027-03-27 22:59:59+00',1) IS DISTINCT FROM '2027-03-28 21:59:59+00'::timestamptz THEN RAISE EXCEPTION 'MP3_DATE_FAILED_0'; END IF;
 IF public.mp3_transfer_cancel_at('2027-10-30 21:59:59+00',1) IS DISTINCT FROM '2027-10-31 22:59:59+00'::timestamptz THEN RAISE EXCEPTION 'MP3_DATE_FAILED_1'; END IF;
 IF public.mp3_transfer_cancel_at('2027-03-27 22:59:59+00',0) IS DISTINCT FROM '2027-03-27 22:59:59+00'::timestamptz THEN RAISE EXCEPTION 'MP3_DATE_FAILED_2'; END IF;
 IF public.mp3_transfer_cancel_at(NULL,2) IS NOT NULL THEN RAISE EXCEPTION 'MP3_NULL_FAILED'; END IF;
 IF (SELECT count(*) FROM mp3_cancel_backup.definitions)<>8 OR EXISTS(SELECT 1 FROM mp3_cancel_backup.definitions b LEFT JOIN pg_proc p ON p.oid=b.function_oid WHERE p.oid IS NULL OR p.proacl IS DISTINCT FROM b.acl OR p.proowner IS DISTINCT FROM b.owner_id OR pg_get_functiondef(p.oid) IS DISTINCT FROM b.installed) THEN RAISE EXCEPTION 'MP3_DEFINITION_OR_ACL_CHANGED'; END IF;
END $$;
SELECT 'MP3_CANCELLATION_CORE_OK' AS result;
ROLLBACK;
