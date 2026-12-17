-- MP3-5b : remboursement integral du montant reellement encaisse.
-- Fenetre de maintenance : mode Production OFF, paiements suspendus, aucune commande en attente.
-- Remplace admin_refund_order ; ajoute le controle au centime dans admin_confirm_transfer.
-- Sauvegarde les definitions exactes pour le retour arriere. Aucune donnee modifiee.
BEGIN;
SET LOCAL lock_timeout = '5s';
LOCK TABLE public.orders IN SHARE ROW EXCLUSIVE MODE;
DO $$ BEGIN
 IF (SELECT value->'enabled' FROM public.site_settings WHERE key='production_mode') IS DISTINCT FROM 'false'::jsonb
    OR (SELECT value->'transfer_enabled' FROM public.site_settings WHERE key='payment_methods') IS DISTINCT FROM 'false'::jsonb
    OR (SELECT value->'stripe_enabled' FROM public.site_settings WHERE key='payment_methods') IS DISTINCT FROM 'false'::jsonb THEN
   RAISE EXCEPTION 'MP3_PAYMENTS_NOT_SUSPENDED';
 END IF;
 IF EXISTS (SELECT 1 FROM public.orders WHERE status IN ('pending','pending_transfer')) THEN RAISE EXCEPTION 'MP3_UNSAFE_STATE'; END IF;
 IF to_regnamespace('mp3_refund_backup') IS NOT NULL THEN RAISE EXCEPTION 'MP3_5B_ALREADY_INSTALLED'; END IF;
END $$;

CREATE SCHEMA mp3_refund_backup;
REVOKE ALL ON SCHEMA mp3_refund_backup FROM PUBLIC, anon, authenticated, service_role;
CREATE TABLE mp3_refund_backup.definitions AS
 SELECT oid::regprocedure::text AS signature, oid AS function_oid, pg_get_functiondef(oid) AS original,
        NULL::text AS installed, proacl AS acl, proowner AS owner_id
 FROM pg_proc
 WHERE oid IN ('public.admin_refund_order(bigint,numeric,date,text)'::regprocedure,
               'public.admin_confirm_transfer(bigint,numeric,date,text)'::regprocedure);
REVOKE ALL ON TABLE mp3_refund_backup.definitions FROM PUBLIC, anon, authenticated, service_role;

-- Controle des sources : on refuse d'ecraser une version differente de celle auditee.
DO $patch$
DECLARE d text; anchor constant text := 'if p_amount is null or p_amount <= 0 or p_amount > 1000000 then';
BEGIN
 IF (SELECT count(*) FROM mp3_refund_backup.definitions) <> 2 THEN RAISE EXCEPTION 'MP3_SOURCE_MISSING'; END IF;
 SELECT original INTO STRICT d FROM mp3_refund_backup.definitions WHERE signature LIKE 'admin_refund_order%';
 IF position('p_amount > v_o.total' IN d) = 0 THEN RAISE EXCEPTION 'MP3_SOURCE_CHANGED:admin_refund_order'; END IF;
 SELECT original INTO STRICT d FROM mp3_refund_backup.definitions WHERE signature LIKE 'admin_confirm_transfer%';
 IF (length(d) - length(replace(d, anchor, ''))) / length(anchor) <> 1 THEN RAISE EXCEPTION 'MP3_SOURCE_CHANGED:admin_confirm_transfer'; END IF;
 -- Encaissement : montant au centime (la verification d'ecart et la note restent inchangees).
 EXECUTE replace(d, anchor, 'if p_amount is null or p_amount <= 0 or p_amount > 1000000 or p_amount <> round(p_amount, 2) then');
END $patch$;

CREATE OR REPLACE FUNCTION public.admin_refund_order(p_order_id bigint, p_amount numeric, p_date date, p_reason text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $function$
DECLARE
 v_o record;
 v_reason text := nullif(btrim(coalesce(p_reason, '')), '');
 v_today date := (now() AT TIME ZONE 'Europe/Paris')::date;
 v_ref numeric;
 v_min date;
 v_at timestamptz;
BEGIN
 IF NOT coalesce(public.is_admin(), false) THEN RAISE EXCEPTION 'FORBIDDEN'; END IF;

 SELECT id, status, total, created_at, payment_method, transfer_received_amount, transfer_received_at, paid_at
   INTO v_o FROM public.orders WHERE id = p_order_id FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'ORDER_NOT_FOUND'; END IF;
 IF v_o.status IS NULL OR v_o.status NOT IN ('paid', 'shipped', 'delivered') THEN RAISE EXCEPTION 'ORDER_STATE'; END IF;

 -- Q-MP3-02 : reference = montant reellement encaisse (virement) ; total pour la carte.
 v_ref := CASE v_o.payment_method
            WHEN 'transfer' THEN v_o.transfer_received_amount
            WHEN 'card' THEN v_o.total
            ELSE NULL END;
 IF v_ref IS NULL OR v_ref <= 0 OR v_ref <> round(v_ref, 2) THEN RAISE EXCEPTION 'AMOUNT_UNKNOWN'; END IF;

 IF p_amount IS NULL OR p_amount <= 0 OR p_amount > 1000000 OR p_amount <> round(p_amount, 2) THEN RAISE EXCEPTION 'INVALID_AMOUNT'; END IF;
 -- Q-MP3-01 : remboursement integral uniquement.
 IF p_amount <> v_ref THEN RAISE EXCEPTION 'REFUND_NOT_FULL'; END IF;

 v_min := (coalesce(CASE WHEN v_o.payment_method = 'transfer' THEN coalesce(v_o.transfer_received_at, v_o.paid_at) ELSE v_o.paid_at END,
                    v_o.created_at) AT TIME ZONE 'Europe/Paris')::date;
 IF p_date IS NULL OR p_date > v_today OR p_date < v_min THEN RAISE EXCEPTION 'INVALID_DATE'; END IF;
 IF v_reason IS NULL OR char_length(v_reason) > 500 THEN RAISE EXCEPTION 'INVALID_REASON'; END IF;

 v_at := least(((p_date::timestamp + interval '12 hours') AT TIME ZONE 'Europe/Paris'), now());

 -- Ni stock, ni facture, ni is_test ne sont modifies. Pas de remise en vente automatique.
 UPDATE public.orders
    SET status = 'refunded', refunded_at = v_at, refunded_amount = p_amount, refund_reason = v_reason
  WHERE id = p_order_id;

 -- Motif administratif : non visible par la cliente.
 INSERT INTO public.order_status_history (order_id, status, note, actor_email, customer_visible)
 VALUES (p_order_id, 'refunded',
         'Marquée remboursée : ' || replace(to_char(p_amount, 'FM999999990.00'), '.', ',') || ' € le ' || to_char(p_date, 'DD/MM/YYYY') || ' — motif : ' || v_reason || '.',
         public.current_actor_email(), false);

 RETURN jsonb_build_object('order_id', p_order_id, 'refunded_amount', p_amount, 'refunded_at', v_at);
END
$function$;

UPDATE mp3_refund_backup.definitions SET installed = pg_get_functiondef(function_oid);
DO $$ BEGIN
 IF EXISTS (SELECT 1 FROM mp3_refund_backup.definitions b JOIN pg_proc p ON p.oid = b.function_oid
            WHERE p.proacl IS DISTINCT FROM b.acl OR p.proowner IS DISTINCT FROM b.owner_id) THEN
   RAISE EXCEPTION 'MP3_ACL_CHANGED';
 END IF;
END $$;
COMMIT;
