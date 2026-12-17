-- O1 : retour arriere de la purge des factures de test.
-- Reinsere les factures sauvegardees dans o1_backup.invoices (memes id, numeros et contenus), puis supprime o1_backup.
-- Refuse de tourner si une facture creee depuis la purge entre en conflit (meme id, numero, commande ou sequence).
-- Les compteurs ne sont jamais diminues : aucun numero deja attribue ne peut etre reutilise.
BEGIN;
SET LOCAL lock_timeout = '5s';
LOCK TABLE public.orders, public.invoices, public.invoice_counters IN SHARE ROW EXCLUSIVE MODE;
DO $$ BEGIN
 IF to_regclass('o1_backup.invoices') IS NULL THEN RAISE EXCEPTION 'O1_BACKUP_MISSING'; END IF;
 IF EXISTS (SELECT 1 FROM o1_backup.invoices b WHERE NOT EXISTS (SELECT 1 FROM public.orders o WHERE o.id = b.order_id)) THEN
   RAISE EXCEPTION 'O1_ROLLBACK_ORDER_MISSING';
 END IF;
 IF EXISTS (SELECT 1 FROM public.invoices p JOIN o1_backup.invoices b
              ON p.id = b.id OR p.number = b.number OR p.order_id = b.order_id
              OR (p.year = b.year AND p.is_test = b.is_test AND p.seq = b.seq)) THEN
   RAISE EXCEPTION 'O1_ROLLBACK_CONFLICT';
 END IF;
END $$;

INSERT INTO public.invoices OVERRIDING SYSTEM VALUE SELECT * FROM o1_backup.invoices ORDER BY id;

DO $$ BEGIN
 IF EXISTS (SELECT * FROM o1_backup.invoices EXCEPT SELECT * FROM public.invoices) THEN RAISE EXCEPTION 'O1_ROLLBACK_INCOMPLETE'; END IF;
 IF EXISTS (SELECT 1 FROM public.invoice_counters c
             WHERE c.last_seq < coalesce((SELECT max(i.seq) FROM public.invoices i WHERE i.year = c.year AND i.is_test = c.is_test), 0)) THEN
   RAISE EXCEPTION 'O1_ROLLBACK_COUNTER_BEHIND';
 END IF;
END $$;
DROP SCHEMA o1_backup CASCADE;
COMMIT;
