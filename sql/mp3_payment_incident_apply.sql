-- MP3-5d : incidents d'encaissement (Q-MP3-05 B, Q-MP3-06 C, Q-MP3-12 B).
-- Un virement recu qui ne peut pas etre confirme est enregistre dans un incident, sans facture
-- et sans marquer la commande payee. Tant qu'un incident est ouvert, la commande ne peut ni etre
-- annulee (manuellement ou automatiquement) ni confirmee hors resolution de l'incident.
-- Resolution : remboursement du virement, ou encaissement apres nouvelle verification du stock
-- (avec reactivation manuelle d'une commande annulee si tous les bijoux sont disponibles).
-- Fenetre de maintenance : mode Production OFF, paiements suspendus. Aucune donnee existante modifiee.
BEGIN;
SET LOCAL lock_timeout = '5s';
LOCK TABLE public.orders IN SHARE ROW EXCLUSIVE MODE;
DO $$ BEGIN
 IF (SELECT value->'enabled' FROM public.site_settings WHERE key='production_mode') IS DISTINCT FROM 'false'::jsonb
    OR (SELECT value->'transfer_enabled' FROM public.site_settings WHERE key='payment_methods') IS DISTINCT FROM 'false'::jsonb
    OR (SELECT value->'stripe_enabled' FROM public.site_settings WHERE key='payment_methods') IS DISTINCT FROM 'false'::jsonb THEN
   RAISE EXCEPTION 'MP3_PAYMENTS_NOT_SUSPENDED';
 END IF;
 IF to_regclass('public.payment_incidents') IS NOT NULL THEN RAISE EXCEPTION 'MP3_5D_ALREADY_INSTALLED'; END IF;
 IF to_regprocedure('public.admin_confirm_transfer(bigint,numeric,date,text)') IS NULL
    OR to_regprocedure('public.reserve_order_items(bigint,timestamp with time zone)') IS NULL
    OR to_regprocedure('public.release_order_items(bigint,text)') IS NULL THEN
   RAISE EXCEPTION 'MP3_DEPENDENCY_MISSING';
 END IF;
END $$;

CREATE TABLE public.payment_incidents (
 id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
 order_id bigint NOT NULL REFERENCES public.orders(id) ON DELETE RESTRICT,
 amount numeric NOT NULL CHECK (amount > 0 AND amount <= 1000000 AND amount = round(amount, 2)),
 received_on date NOT NULL,
 reason text NOT NULL CHECK (reason IN ('order_cancelled', 'stock_unavailable', 'piece_unavailable', 'other')),
 note text CHECK (note IS NULL OR char_length(note) <= 500),
 status text NOT NULL DEFAULT 'open' CHECK (status IN ('open', 'resolved')),
 resolution text CHECK (resolution IN ('refunded', 'confirmed')),
 refund_date date,
 refund_reason text CHECK (refund_reason IS NULL OR char_length(refund_reason) <= 500),
 created_at timestamptz NOT NULL DEFAULT now(),
 created_by text,
 resolved_at timestamptz,
 resolved_by text,
 CONSTRAINT payment_incidents_resolution_consistent CHECK (
   (status = 'open' AND resolution IS NULL AND resolved_at IS NULL)
   OR (status = 'resolved' AND resolution IS NOT NULL AND resolved_at IS NOT NULL)),
 CONSTRAINT payment_incidents_refund_consistent CHECK (
   (resolution = 'refunded') = (refund_date IS NOT NULL AND refund_reason IS NOT NULL))
);
CREATE UNIQUE INDEX payment_incidents_one_open_per_order ON public.payment_incidents(order_id) WHERE status = 'open';
CREATE INDEX payment_incidents_status_idx ON public.payment_incidents(status);
ALTER TABLE public.payment_incidents ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE public.payment_incidents FROM PUBLIC, anon, authenticated, service_role;
CREATE POLICY payment_incidents_admin_select ON public.payment_incidents FOR SELECT USING (public.is_admin());

-- Garde-fou unique, valable pour toutes les fonctions existantes (annulation automatique,
-- annulation par la cliente ou l'administration, confirmation normale, prolongation de l'echeance).
CREATE FUNCTION public.mp3_orders_incident_guard() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
BEGIN
 IF (NEW.status IS DISTINCT FROM OLD.status OR NEW.transfer_due_at IS DISTINCT FROM OLD.transfer_due_at) -- L6 : prolongation aussi gelee
    AND EXISTS (SELECT 1 FROM public.payment_incidents WHERE order_id = OLD.id AND status = 'open') THEN
   RAISE EXCEPTION 'INCIDENT_OPEN';
 END IF;
 RETURN NEW;
END $$;
CREATE TRIGGER orders_incident_guard BEFORE UPDATE OF status, transfer_due_at ON public.orders
 FOR EACH ROW EXECUTE FUNCTION public.mp3_orders_incident_guard();

CREATE FUNCTION public.admin_open_payment_incident(p_order_id bigint, p_amount numeric, p_received_on date, p_reason text, p_note text DEFAULT NULL)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $function$
DECLARE v_o record; v_note text := nullif(btrim(coalesce(p_note, '')), ''); v_id bigint;
 v_today date := (now() AT TIME ZONE 'Europe/Paris')::date;
BEGIN
 IF NOT coalesce(public.is_admin(), false) THEN RAISE EXCEPTION 'FORBIDDEN'; END IF;
 SELECT id, status, payment_method, created_at INTO v_o FROM public.orders WHERE id = p_order_id FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'ORDER_NOT_FOUND'; END IF;
 IF v_o.payment_method IS DISTINCT FROM 'transfer' OR v_o.status NOT IN ('pending_transfer', 'cancelled') THEN RAISE EXCEPTION 'ORDER_STATE'; END IF;
 IF p_amount IS NULL OR p_amount <= 0 OR p_amount > 1000000 OR p_amount <> round(p_amount, 2) THEN RAISE EXCEPTION 'INVALID_AMOUNT'; END IF;
 IF p_received_on IS NULL OR p_received_on > v_today OR p_received_on < (v_o.created_at AT TIME ZONE 'Europe/Paris')::date THEN RAISE EXCEPTION 'INVALID_DATE'; END IF;
 IF p_reason IS NULL OR p_reason NOT IN ('order_cancelled', 'stock_unavailable', 'piece_unavailable', 'other')
    OR (p_reason = 'order_cancelled') <> (v_o.status = 'cancelled') THEN RAISE EXCEPTION 'INVALID_REASON'; END IF;
 IF v_note IS NOT NULL AND char_length(v_note) > 500 THEN RAISE EXCEPTION 'INVALID_NOTE'; END IF;
 IF p_reason = 'other' AND v_note IS NULL THEN RAISE EXCEPTION 'NOTE_REQUIRED'; END IF;
 IF EXISTS (SELECT 1 FROM public.payment_incidents WHERE order_id = p_order_id AND status = 'open') THEN RAISE EXCEPTION 'INCIDENT_OPEN'; END IF;
 INSERT INTO public.payment_incidents(order_id, amount, received_on, reason, note, created_by)
 VALUES (p_order_id, p_amount, p_received_on, p_reason, v_note, public.current_actor_email()) RETURNING id INTO v_id;
 INSERT INTO public.order_status_history(order_id, status, note, actor_email, customer_visible)
 VALUES (p_order_id, v_o.status, 'Incident d''encaissement : virement de ' || replace(to_char(p_amount, 'FM999999990.00'), '.', ',')
   || ' € reçu le ' || to_char(p_received_on, 'DD/MM/YYYY') || ' (' || p_reason || ').', public.current_actor_email(), false);
 RETURN jsonb_build_object('incident_id', v_id, 'order_id', p_order_id, 'status', 'open');
END $function$;

CREATE FUNCTION public.admin_resolve_incident_refund(p_incident_id bigint, p_date date, p_reason text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $function$
DECLARE v_i record; v_o record; v_reason text := nullif(btrim(coalesce(p_reason, '')), '');
 v_today date := (now() AT TIME ZONE 'Europe/Paris')::date;
BEGIN
 IF NOT coalesce(public.is_admin(), false) THEN RAISE EXCEPTION 'FORBIDDEN'; END IF;
 SELECT order_id INTO v_i FROM public.payment_incidents WHERE id = p_incident_id;
 IF NOT FOUND THEN RAISE EXCEPTION 'INCIDENT_NOT_FOUND'; END IF;
 -- Ordre des verrous : commande, puis incident.
 SELECT id, status INTO v_o FROM public.orders WHERE id = v_i.order_id FOR UPDATE;
 SELECT * INTO v_i FROM public.payment_incidents WHERE id = p_incident_id FOR UPDATE;
 IF v_i.status <> 'open' THEN RAISE EXCEPTION 'INCIDENT_STATE'; END IF;
 IF p_date IS NULL OR p_date > v_today OR p_date < v_i.received_on THEN RAISE EXCEPTION 'INVALID_DATE'; END IF;
 IF v_reason IS NULL OR char_length(v_reason) > 500 THEN RAISE EXCEPTION 'INVALID_REASON'; END IF;
 UPDATE public.payment_incidents SET status = 'resolved', resolution = 'refunded', refund_date = p_date, refund_reason = v_reason,
   resolved_at = clock_timestamp(), resolved_by = public.current_actor_email() WHERE id = p_incident_id;
 -- Une commande encore en attente est annulee et ses bijoux liberes (aucun bijou vendu).
 IF v_o.status = 'pending_transfer' THEN
   UPDATE public.orders SET status = 'cancelled', cancelled_by = 'admin', cancelled_at = clock_timestamp() WHERE id = v_o.id;
   PERFORM public.release_order_items(v_o.id, 'admin_cancelled');
 END IF;
 INSERT INTO public.order_status_history(order_id, status, note, actor_email, customer_visible)
 VALUES (v_o.id, 'cancelled', 'Virement reçu remboursé (' || replace(to_char(v_i.amount, 'FM999999990.00'), '.', ',') || ' €) le '
   || to_char(p_date, 'DD/MM/YYYY') || '.', public.current_actor_email(), true);
 RETURN jsonb_build_object('incident_id', p_incident_id, 'order_id', v_o.id, 'resolution', 'refunded');
END $function$;

CREATE FUNCTION public.admin_resolve_incident_confirm(p_incident_id bigint)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $function$
DECLARE v_i record; v_o record; v_res jsonb; v_reactivated boolean := false;
 v_due timestamptz := (((now() AT TIME ZONE 'Europe/Paris')::date)::timestamp + interval '23 hours 59 minutes 59 seconds') AT TIME ZONE 'Europe/Paris';
BEGIN
 IF NOT coalesce(public.is_admin(), false) THEN RAISE EXCEPTION 'FORBIDDEN'; END IF;
 SELECT order_id INTO v_i FROM public.payment_incidents WHERE id = p_incident_id;
 IF NOT FOUND THEN RAISE EXCEPTION 'INCIDENT_NOT_FOUND'; END IF;
 SELECT id, status, total INTO v_o FROM public.orders WHERE id = v_i.order_id FOR UPDATE;
 SELECT * INTO v_i FROM public.payment_incidents WHERE id = p_incident_id FOR UPDATE;
 IF v_i.status <> 'open' THEN RAISE EXCEPTION 'INCIDENT_STATE'; END IF;
 IF v_o.status NOT IN ('pending_transfer', 'cancelled') THEN RAISE EXCEPTION 'ORDER_STATE'; END IF;
 -- L'incident est clos en premier : si une etape echoue, tout est annule et il reste ouvert.
 UPDATE public.payment_incidents SET status = 'resolved', resolution = 'confirmed',
   resolved_at = clock_timestamp(), resolved_by = public.current_actor_email() WHERE id = p_incident_id;
 IF v_o.status = 'cancelled' THEN
   -- Q-MP3-12 B : reactivation manuelle, nouvelle reservation sous verrous (refus si indisponible).
   UPDATE public.orders SET status = 'pending_transfer', cancelled_by = NULL, cancelled_at = NULL, transfer_due_at = v_due WHERE id = v_o.id;
   PERFORM public.reserve_order_items(v_o.id, NULL);
   v_reactivated := true;
   INSERT INTO public.order_status_history(order_id, status, note, actor_email, customer_visible)
   VALUES (v_o.id, 'pending_transfer', 'Commande réactivée après réception du virement.', public.current_actor_email(), true);
 END IF;
 v_res := public.admin_confirm_transfer(v_o.id, v_i.amount, v_i.received_on,
   coalesce(v_i.note, 'Encaissement après incident n° ' || p_incident_id));
 RETURN jsonb_build_object('incident_id', p_incident_id, 'order_id', v_o.id, 'resolution', 'confirmed', 'reactivated', v_reactivated,
   'invoice_number', v_res->>'invoice_number');
END $function$;

CREATE FUNCTION public.admin_payment_incidents(p_status text DEFAULT 'open')
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO '' AS $function$
BEGIN
 IF NOT coalesce(public.is_admin(), false) THEN RAISE EXCEPTION 'FORBIDDEN'; END IF;
 IF p_status IS NOT NULL AND p_status NOT IN ('open', 'resolved') THEN RAISE EXCEPTION 'INVALID_STATUS'; END IF;
 RETURN coalesce((SELECT jsonb_agg(to_jsonb(i) ORDER BY i.created_at DESC, i.id DESC) FROM public.payment_incidents i
   WHERE p_status IS NULL OR i.status = p_status), '[]'::jsonb);
END $function$;

REVOKE ALL ON FUNCTION public.admin_open_payment_incident(bigint,numeric,date,text,text), public.admin_resolve_incident_refund(bigint,date,text),
 public.admin_resolve_incident_confirm(bigint), public.admin_payment_incidents(text), public.mp3_orders_incident_guard() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.admin_open_payment_incident(bigint,numeric,date,text,text), public.admin_resolve_incident_refund(bigint,date,text),
 public.admin_resolve_incident_confirm(bigint), public.admin_payment_incidents(text) TO authenticated, service_role;
COMMIT;
