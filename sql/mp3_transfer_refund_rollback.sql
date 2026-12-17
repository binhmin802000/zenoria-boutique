-- MP3-5b : restauration des definitions exactes sauvegardees. Aucune donnee modifiee.
-- Refuse si une des fonctions a ete modifiee depuis l'installation.
BEGIN;
SET LOCAL lock_timeout = '5s';
LOCK TABLE public.orders IN SHARE ROW EXCLUSIVE MODE;
DO $$ DECLARE r record; BEGIN
 IF (SELECT count(*) FROM mp3_refund_backup.definitions) <> 2 THEN RAISE EXCEPTION 'MP3_BACKUP_INVALID'; END IF;
 FOR r IN SELECT * FROM mp3_refund_backup.definitions LOOP
   IF pg_get_functiondef(r.function_oid) IS DISTINCT FROM r.installed THEN RAISE EXCEPTION 'MP3_DEPENDENT_CHANGES:%', r.signature; END IF;
 END LOOP;
 FOR r IN SELECT * FROM mp3_refund_backup.definitions LOOP EXECUTE r.original; END LOOP;
END $$;
DROP TABLE mp3_refund_backup.definitions;
DROP SCHEMA mp3_refund_backup;
COMMIT;
