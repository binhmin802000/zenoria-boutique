-- O1b : retour arriere de la purge des donnees de test.
-- Reinsere a l'identique (memes id) les donnees sauvegardees dans o1b_backup, remet la numerotation
-- des commandes apres le plus grand numero restaure, puis supprime o1b_backup.
-- Refuse de tourner si une commande a ete creee depuis la purge (ses numeros entreraient en conflit).
-- Le stock des produits n'est pas modifie : a reverifier apres un retour arriere.
-- O1 (factures) a son propre retour arriere, a lancer APRES celui-ci si besoin.
BEGIN;
SET LOCAL lock_timeout = '5s';
LOCK TABLE public.orders, public.order_items, public.order_status_history, public.product_holds, public.stock_holds,
           public.order_item_relists, public.reviews, public.data_requests
  IN SHARE ROW EXCLUSIVE MODE;
DO $$ BEGIN
 IF to_regclass('o1b_backup.orders') IS NULL THEN RAISE EXCEPTION 'O1B_BACKUP_MISSING'; END IF;
 IF EXISTS (SELECT 1 FROM public.orders) THEN RAISE EXCEPTION 'O1B_ROLLBACK_NEW_ORDERS'; END IF;
 IF EXISTS (SELECT 1 FROM public.data_requests p JOIN o1b_backup.data_requests b ON b.id = p.id) THEN RAISE EXCEPTION 'O1B_ROLLBACK_CONFLICT'; END IF;
 IF EXISTS (SELECT 1 FROM o1b_backup.reviews b WHERE NOT EXISTS (SELECT 1 FROM auth.users u WHERE u.id = b.user_id))
    OR EXISTS (SELECT 1 FROM o1b_backup.data_requests b WHERE NOT EXISTS (SELECT 1 FROM auth.users u WHERE u.id = b.user_id)) THEN
   RAISE EXCEPTION 'O1B_ROLLBACK_ACCOUNT_MISSING';
 END IF;
END $$;

INSERT INTO public.orders               OVERRIDING SYSTEM VALUE SELECT * FROM o1b_backup.orders ORDER BY id;
INSERT INTO public.order_items          OVERRIDING SYSTEM VALUE SELECT * FROM o1b_backup.order_items ORDER BY id;
INSERT INTO public.order_status_history OVERRIDING SYSTEM VALUE SELECT * FROM o1b_backup.order_status_history ORDER BY id;
INSERT INTO public.product_holds        OVERRIDING SYSTEM VALUE SELECT * FROM o1b_backup.product_holds ORDER BY id;
INSERT INTO public.stock_holds          OVERRIDING SYSTEM VALUE SELECT * FROM o1b_backup.stock_holds ORDER BY id;
INSERT INTO public.order_item_relists   OVERRIDING SYSTEM VALUE SELECT * FROM o1b_backup.order_item_relists ORDER BY id;
INSERT INTO public.reviews              OVERRIDING SYSTEM VALUE SELECT * FROM o1b_backup.reviews ORDER BY id;
INSERT INTO public.data_requests        OVERRIDING SYSTEM VALUE SELECT * FROM o1b_backup.data_requests ORDER BY id;

DO $$
DECLARE v_max bigint;
BEGIN
 IF EXISTS (SELECT * FROM o1b_backup.orders EXCEPT SELECT * FROM public.orders)
    OR EXISTS (SELECT * FROM o1b_backup.order_items EXCEPT SELECT * FROM public.order_items)
    OR EXISTS (SELECT * FROM o1b_backup.order_status_history EXCEPT SELECT * FROM public.order_status_history)
    OR EXISTS (SELECT * FROM o1b_backup.product_holds EXCEPT SELECT * FROM public.product_holds)
    OR EXISTS (SELECT * FROM o1b_backup.stock_holds EXCEPT SELECT * FROM public.stock_holds)
    OR EXISTS (SELECT * FROM o1b_backup.order_item_relists EXCEPT SELECT * FROM public.order_item_relists)
    OR EXISTS (SELECT * FROM o1b_backup.reviews EXCEPT SELECT * FROM public.reviews)
    OR EXISTS (SELECT * FROM o1b_backup.data_requests EXCEPT SELECT * FROM public.data_requests) THEN
   RAISE EXCEPTION 'O1B_ROLLBACK_INCOMPLETE';
 END IF;
 SELECT max_id INTO v_max FROM o1b_backup.orders_sequence;
 EXECUTE format('ALTER TABLE public.orders ALTER COLUMN id RESTART WITH %s', greatest(v_max, (SELECT coalesce(max(id), 0) FROM public.orders)) + 1);
END $$;
DROP SCHEMA o1b_backup CASCADE;
COMMIT;
