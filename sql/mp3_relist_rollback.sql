-- MP3-5c : retour arriere. Refuse si des remises en vente ont deja ete enregistrees
-- (le stock restitue ne peut pas etre annule par une restauration de fonctions).
BEGIN;
SET LOCAL lock_timeout = '5s';
LOCK TABLE public.orders, public.products, public.product_holds, public.stock_holds IN SHARE ROW EXCLUSIVE MODE;
LOCK TABLE public.order_item_relists IN ACCESS EXCLUSIVE MODE;
DO $$ DECLARE r record; BEGIN
 IF EXISTS (SELECT 1 FROM public.order_item_relists) THEN RAISE EXCEPTION 'MP3_RELIST_HISTORY_PRESENT'; END IF;
 IF (SELECT count(*) FROM mp3_relist_backup.definitions) <> 2 THEN RAISE EXCEPTION 'MP3_BACKUP_INVALID'; END IF;
 FOR r IN SELECT * FROM mp3_relist_backup.definitions LOOP
   IF pg_get_functiondef(r.function_oid) IS DISTINCT FROM r.installed THEN RAISE EXCEPTION 'MP3_DEPENDENT_CHANGES:%', r.signature; END IF;
 END LOOP;
 FOR r IN SELECT * FROM mp3_relist_backup.definitions LOOP EXECUTE r.original; END LOOP;
END $$;
DROP FUNCTION public.admin_relist_status(bigint);
DROP FUNCTION public.admin_relist_items(bigint, jsonb, text);
DROP TABLE public.order_item_relists;
DROP TABLE mp3_relist_backup.definitions;
DROP SCHEMA mp3_relist_backup;
COMMIT;
