-- MP3-5b : recette fonctionnelle, apres installation. Tout est annule par ROLLBACK.
-- Utilise une commande de TEST payee par virement (montant encaisse connu) et un compte administrateur.
BEGIN;
SET LOCAL lock_timeout = '5s';
DO $test$
DECLARE
 v_admin uuid; v_o record; v_ref numeric; v_day date; v_stock bigint; v_inv bigint; r jsonb;
BEGIN
 SELECT user_id INTO v_admin FROM public.admin_users ORDER BY user_id LIMIT 1;
 IF v_admin IS NULL THEN RAISE EXCEPTION 'MP3_ADMIN_REQUIRED'; END IF;
 PERFORM set_config('request.jwt.claim.sub', v_admin::text, true);
 IF NOT coalesce(public.is_admin(), false) THEN RAISE EXCEPTION 'MP3_ADMIN_IDENTITY_FAILED'; END IF;

 SELECT id, transfer_received_amount, transfer_received_at, paid_at, created_at, is_test INTO v_o
   FROM public.orders
  WHERE is_test IS TRUE AND payment_method = 'transfer' AND status IN ('paid','shipped','delivered')
    AND transfer_received_amount > 0
  ORDER BY id DESC LIMIT 1;
 IF NOT FOUND THEN RAISE EXCEPTION 'MP3_FIXTURE_MISSING : aucune commande de test payee par virement'; END IF;
 v_ref := v_o.transfer_received_amount;
 v_day := (now() AT TIME ZONE 'Europe/Paris')::date;
 SELECT coalesce(sum(stock),0) INTO v_stock FROM public.products;
 SELECT count(*) INTO v_inv FROM public.invoices;

 -- T01 remboursement partiel refuse
 BEGIN PERFORM public.admin_refund_order(v_o.id, round(v_ref/2, 2), v_day, 'recette');
   RAISE EXCEPTION 'T01_PARTIAL_ACCEPTED';
 EXCEPTION WHEN raise_exception THEN IF SQLERRM NOT IN ('REFUND_NOT_FULL','INVALID_AMOUNT') THEN RAISE; END IF; END;
 -- T02 montant superieur au recu refuse
 BEGIN PERFORM public.admin_refund_order(v_o.id, v_ref + 1, v_day, 'recette');
   RAISE EXCEPTION 'T02_OVER_ACCEPTED';
 EXCEPTION WHEN raise_exception THEN IF SQLERRM <> 'REFUND_NOT_FULL' THEN RAISE; END IF; END;
 -- T03 montant au millieme refuse
 BEGIN PERFORM public.admin_refund_order(v_o.id, v_ref + 0.001, v_day, 'recette');
   RAISE EXCEPTION 'T03_PRECISION_ACCEPTED';
 EXCEPTION WHEN raise_exception THEN IF SQLERRM <> 'INVALID_AMOUNT' THEN RAISE; END IF; END;
 -- T04 date future refusee
 BEGIN PERFORM public.admin_refund_order(v_o.id, v_ref, v_day + 1, 'recette');
   RAISE EXCEPTION 'T04_FUTURE_ACCEPTED';
 EXCEPTION WHEN raise_exception THEN IF SQLERRM <> 'INVALID_DATE' THEN RAISE; END IF; END;
 -- T05 date avant l'encaissement refusee
 BEGIN PERFORM public.admin_refund_order(v_o.id, v_ref,
     (coalesce(v_o.transfer_received_at, v_o.paid_at, v_o.created_at) AT TIME ZONE 'Europe/Paris')::date - 1, 'recette');
   RAISE EXCEPTION 'T05_BEFORE_PAYMENT_ACCEPTED';
 EXCEPTION WHEN raise_exception THEN IF SQLERRM <> 'INVALID_DATE' THEN RAISE; END IF; END;
 -- T06 motif absent refuse
 BEGIN PERFORM public.admin_refund_order(v_o.id, v_ref, v_day, '   ');
   RAISE EXCEPTION 'T06_EMPTY_REASON_ACCEPTED';
 EXCEPTION WHEN raise_exception THEN IF SQLERRM <> 'INVALID_REASON' THEN RAISE; END IF; END;
 -- T07 remboursement integral accepte
 r := public.admin_refund_order(v_o.id, v_ref, v_day, 'recette MP3-5b');
 IF (r->>'refunded_amount')::numeric IS DISTINCT FROM v_ref THEN RAISE EXCEPTION 'T07_AMOUNT_FAILED'; END IF;
 IF NOT EXISTS (SELECT 1 FROM public.orders WHERE id = v_o.id AND status = 'refunded' AND refunded_amount = v_ref AND is_test IS TRUE) THEN RAISE EXCEPTION 'T07_STATE_FAILED'; END IF;
 -- T08 second remboursement refuse
 BEGIN PERFORM public.admin_refund_order(v_o.id, v_ref, v_day, 'recette');
   RAISE EXCEPTION 'T08_DOUBLE_ACCEPTED';
 EXCEPTION WHEN raise_exception THEN IF SQLERRM <> 'ORDER_STATE' THEN RAISE; END IF; END;
 -- T09 stock et factures inchanges, motif non visible par la cliente
 IF (SELECT coalesce(sum(stock),0) FROM public.products) IS DISTINCT FROM v_stock THEN RAISE EXCEPTION 'T09_STOCK_CHANGED'; END IF;
 IF (SELECT count(*) FROM public.invoices) IS DISTINCT FROM v_inv THEN RAISE EXCEPTION 'T09_INVOICES_CHANGED'; END IF;
 IF (SELECT customer_visible FROM public.order_status_history WHERE order_id = v_o.id AND status = 'refunded' ORDER BY id DESC LIMIT 1) IS DISTINCT FROM false THEN RAISE EXCEPTION 'T09_REASON_VISIBLE'; END IF;
 -- T10 non administrateur refuse
 PERFORM set_config('request.jwt.claim.sub', gen_random_uuid()::text, true);
 BEGIN PERFORM public.admin_refund_order(v_o.id, v_ref, v_day, 'recette');
   RAISE EXCEPTION 'T10_NON_ADMIN_ACCEPTED';
 EXCEPTION WHEN raise_exception THEN IF SQLERRM <> 'FORBIDDEN' THEN RAISE; END IF; END;
 -- T11 droits inchanges
 IF EXISTS (SELECT 1 FROM mp3_refund_backup.definitions b JOIN pg_proc p ON p.oid = b.function_oid
            WHERE p.proacl IS DISTINCT FROM b.acl OR p.proowner IS DISTINCT FROM b.owner_id
               OR pg_get_functiondef(p.oid) IS DISTINCT FROM b.installed) THEN RAISE EXCEPTION 'T11_DEFINITION_OR_ACL'; END IF;
 IF position('p_amount <> round(p_amount, 2)' IN pg_get_functiondef('public.admin_confirm_transfer(bigint,numeric,date,text)'::regprocedure)) = 0 THEN RAISE EXCEPTION 'T11_CONFIRM_PRECISION_MISSING'; END IF;
END
$test$;
SELECT 'MP3_REFUND_CORE_OK' AS resultat;
ROLLBACK;
