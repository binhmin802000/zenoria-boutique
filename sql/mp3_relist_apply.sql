-- MP3-5c : remise en vente individuelle ou globale apres remboursement integral.
-- Fenetre de maintenance : mode Production OFF, paiements suspendus.
-- Ajoute un registre des remises en vente (aucune modification des quantites achetees),
-- la fonction admin_relist_items (individuelle ou globale) et admin_relist_status (lecture CRM).
-- admin_relist_order et admin_relist_piece sont conservees (memes signatures, memes cles de retour)
-- et deleguent a admin_relist_items. Definitions d'origine sauvegardees pour le retour arriere.
BEGIN;
SET LOCAL lock_timeout = '5s';
LOCK TABLE public.orders, public.products, public.product_holds, public.stock_holds IN SHARE ROW EXCLUSIVE MODE;
DO $$ BEGIN
 IF (SELECT value->'enabled' FROM public.site_settings WHERE key='production_mode') IS DISTINCT FROM 'false'::jsonb
    OR (SELECT value->'transfer_enabled' FROM public.site_settings WHERE key='payment_methods') IS DISTINCT FROM 'false'::jsonb
    OR (SELECT value->'stripe_enabled' FROM public.site_settings WHERE key='payment_methods') IS DISTINCT FROM 'false'::jsonb THEN
   RAISE EXCEPTION 'MP3_PAYMENTS_NOT_SUSPENDED';
 END IF;
 IF to_regnamespace('mp3_relist_backup') IS NOT NULL OR to_regclass('public.order_item_relists') IS NOT NULL THEN
   RAISE EXCEPTION 'MP3_5C_ALREADY_INSTALLED';
 END IF;
END $$;

CREATE SCHEMA mp3_relist_backup;
REVOKE ALL ON SCHEMA mp3_relist_backup FROM PUBLIC, anon, authenticated, service_role;
CREATE TABLE mp3_relist_backup.definitions AS
 SELECT oid::regprocedure::text AS signature, oid AS function_oid, pg_get_functiondef(oid) AS original,
        NULL::text AS installed, proacl AS acl, proowner AS owner_id
 FROM pg_proc
 WHERE oid IN ('public.admin_relist_order(bigint)'::regprocedure, 'public.admin_relist_piece(bigint)'::regprocedure);
REVOKE ALL ON TABLE mp3_relist_backup.definitions FROM PUBLIC, anon, authenticated, service_role;
DO $$ BEGIN
 IF (SELECT count(*) FROM mp3_relist_backup.definitions) <> 2
    OR EXISTS (SELECT 1 FROM mp3_relist_backup.definitions WHERE position('admin_relisted' IN original) = 0) THEN
   RAISE EXCEPTION 'MP3_SOURCE_CHANGED';
 END IF;
END $$;

-- Registre : une ligne par remise en vente, rattachee a la reservation consommee d'origine.
CREATE TABLE public.order_item_relists (
 id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
 order_id bigint NOT NULL REFERENCES public.orders(id) ON DELETE CASCADE,
 product_id bigint NOT NULL,
 product_hold_id bigint REFERENCES public.product_holds(id) ON DELETE CASCADE,
 stock_hold_id bigint REFERENCES public.stock_holds(id) ON DELETE CASCADE,
 qty integer NOT NULL CHECK (qty > 0),
 note text CHECK (note IS NULL OR char_length(note) <= 500),
 actor_email text,
 created_at timestamptz NOT NULL DEFAULT now(),
 CONSTRAINT order_item_relists_one_hold CHECK ((product_hold_id IS NULL) <> (stock_hold_id IS NULL)),
 CONSTRAINT order_item_relists_piece_qty CHECK (product_hold_id IS NULL OR qty = 1)
);
CREATE INDEX order_item_relists_order_idx ON public.order_item_relists(order_id);
CREATE INDEX order_item_relists_stock_hold_idx ON public.order_item_relists(stock_hold_id);
CREATE UNIQUE INDEX order_item_relists_one_piece ON public.order_item_relists(product_hold_id) WHERE product_hold_id IS NOT NULL;
ALTER TABLE public.order_item_relists ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE public.order_item_relists FROM PUBLIC, anon, authenticated, service_role;
CREATE POLICY order_item_relists_admin_select ON public.order_item_relists FOR SELECT USING (public.is_admin());

CREATE FUNCTION public.admin_relist_items(p_order_id bigint, p_items jsonb DEFAULT NULL, p_note text DEFAULT NULL)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $function$
DECLARE
 v_status text;
 v_note text := nullif(btrim(coalesce(p_note, '')), '');
 v_req jsonb := '{}'::jsonb;
 e jsonb; r record;
 v_pid bigint; v_qty integer; v_remaining integer; v_n integer;
 v_pieces integer := 0; v_rows integer := 0; v_units integer := 0;
BEGIN
 IF NOT coalesce(public.is_admin(), false) THEN RAISE EXCEPTION 'FORBIDDEN'; END IF;
 IF v_note IS NOT NULL AND char_length(v_note) > 500 THEN RAISE EXCEPTION 'INVALID_NOTE'; END IF;

 SELECT status INTO v_status FROM public.orders WHERE id = p_order_id FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'ORDER_NOT_FOUND'; END IF;
 IF v_status IS DISTINCT FROM 'refunded' THEN RAISE EXCEPTION 'ORDER_STATE'; END IF;

 -- Demande individuelle : [{product_id, qty}], sans doublon. NULL = tout ce qui reste.
 IF p_items IS NOT NULL THEN
   IF jsonb_typeof(p_items) IS DISTINCT FROM 'array' OR jsonb_array_length(p_items) NOT BETWEEN 1 AND 50 THEN
     RAISE EXCEPTION 'INVALID_ITEMS';
   END IF;
   FOR e IN SELECT x FROM jsonb_array_elements(p_items) AS x LOOP
     IF jsonb_typeof(e) IS DISTINCT FROM 'object'
        OR jsonb_typeof(e->'product_id') IS DISTINCT FROM 'number' OR jsonb_typeof(e->'qty') IS DISTINCT FROM 'number'
        OR (e->>'product_id') !~ '^[0-9]{1,18}$' OR (e->>'qty') !~ '^[0-9]{1,4}$' THEN
       RAISE EXCEPTION 'INVALID_ITEMS';
     END IF;
     v_pid := (e->>'product_id')::bigint; v_qty := (e->>'qty')::integer;
     IF v_qty < 1 OR v_req ? v_pid::text THEN RAISE EXCEPTION 'INVALID_ITEMS'; END IF;
     v_req := v_req || jsonb_build_object(v_pid::text, v_qty);
   END LOOP;
 END IF;

 -- Ordre des verrous identique a MP3-2 et MP3-3 : commande, produits par id croissant, reservations.
 PERFORM p.id FROM public.products p
  WHERE p.id IN (SELECT product_id FROM public.product_holds WHERE order_id = p_order_id
                 UNION SELECT product_id FROM public.stock_holds WHERE order_id = p_order_id)
  ORDER BY p.id FOR UPDATE;

 IF p_items IS NOT NULL THEN
   FOR v_pid IN SELECT k::bigint FROM jsonb_object_keys(v_req) AS k ORDER BY 1 LOOP
     IF NOT EXISTS (SELECT 1 FROM public.product_holds WHERE order_id = p_order_id AND product_id = v_pid AND status = 'consumed')
        AND NOT EXISTS (SELECT 1 FROM public.stock_holds WHERE order_id = p_order_id AND product_id = v_pid AND status = 'consumed') THEN
       RAISE EXCEPTION 'NOT_RELISTABLE:%', v_pid;
     END IF;
   END LOOP;
 END IF;

 -- Pieces uniques : liberation de la reservation consommee.
 FOR r IN SELECT h.id, h.product_id FROM public.product_holds h
           WHERE h.order_id = p_order_id AND h.status = 'consumed' AND (p_items IS NULL OR v_req ? h.product_id::text)
           ORDER BY h.product_id, h.id FOR UPDATE LOOP
   IF p_items IS NOT NULL AND (v_req->>r.product_id::text)::integer <> 1 THEN RAISE EXCEPTION 'RELIST_QTY_EXCEEDED:%', r.product_id; END IF;
   UPDATE public.product_holds SET status = 'released', released_at = clock_timestamp(), release_reason = 'admin_relisted'
    WHERE id = r.id AND status = 'consumed';
   GET DIAGNOSTICS v_n = ROW_COUNT;
   IF v_n <> 1 THEN RAISE EXCEPTION 'CONCURRENT_CHANGE'; END IF;
   INSERT INTO public.order_item_relists(order_id, product_id, product_hold_id, qty, note, actor_email)
   VALUES (p_order_id, r.product_id, r.id, 1, v_note, public.current_actor_email());
   v_pieces := v_pieces + 1;
 END LOOP;

 -- Bijoux normaux : restitution de la quantite choisie, jamais plus que la quantite restante.
 FOR r IN SELECT h.id, h.product_id, h.qty FROM public.stock_holds h
           WHERE h.order_id = p_order_id AND h.status = 'consumed' AND (p_items IS NULL OR v_req ? h.product_id::text)
           ORDER BY h.product_id, h.id FOR UPDATE LOOP
   SELECT r.qty - coalesce(sum(l.qty), 0) INTO v_remaining FROM public.order_item_relists l WHERE l.stock_hold_id = r.id;
   IF v_remaining < 1 THEN RAISE EXCEPTION 'RELIST_STATE:%', r.product_id; END IF;
   v_qty := CASE WHEN p_items IS NULL THEN v_remaining ELSE (v_req->>r.product_id::text)::integer END;
   IF v_qty > v_remaining THEN RAISE EXCEPTION 'RELIST_QTY_EXCEEDED:%', r.product_id; END IF;
   UPDATE public.products SET stock = stock + v_qty WHERE id = r.product_id AND stock IS NOT NULL;
   IF NOT FOUND THEN RAISE EXCEPTION 'STOCK_INVALID:%', r.product_id; END IF;
   INSERT INTO public.order_item_relists(order_id, product_id, stock_hold_id, qty, note, actor_email)
   VALUES (p_order_id, r.product_id, r.id, v_qty, v_note, public.current_actor_email());
   IF v_qty = v_remaining THEN
     UPDATE public.stock_holds SET status = 'released', released_at = clock_timestamp(), release_reason = 'admin_relisted'
      WHERE id = r.id AND status = 'consumed';
   END IF;
   v_rows := v_rows + 1; v_units := v_units + v_qty;
 END LOOP;

 IF v_pieces = 0 AND v_rows = 0 THEN RAISE EXCEPTION 'NOTHING_TO_RELIST'; END IF;

 INSERT INTO public.order_status_history (order_id, status, note, actor_email, customer_visible)
 VALUES (p_order_id, 'refunded',
         'Remise en vente : ' || v_pieces || ' pièce(s) unique(s), ' || v_units || ' exemplaire(s) sur ' || v_rows || ' ligne(s)'
         || CASE WHEN v_note IS NOT NULL THEN ' — ' || v_note ELSE '' END || '.',
         public.current_actor_email(), false);

 RETURN jsonb_build_object('order_id', p_order_id, 'pieces_relisted', v_pieces, 'stock_rows_relisted', v_rows, 'stock_qty_relisted', v_units);
END
$function$;

-- Lecture pour le CRM : quantites achetees, deja remises en vente et restantes.
CREATE FUNCTION public.admin_relist_status(p_order_id bigint)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO '' AS $function$
DECLARE v_status text; v_lines jsonb;
BEGIN
 IF NOT coalesce(public.is_admin(), false) THEN RAISE EXCEPTION 'FORBIDDEN'; END IF;
 SELECT status INTO v_status FROM public.orders WHERE id = p_order_id;
 IF NOT FOUND THEN RAISE EXCEPTION 'ORDER_NOT_FOUND'; END IF;
 SELECT coalesce(jsonb_agg(x ORDER BY x->>'product_id'), '[]'::jsonb) INTO v_lines FROM (
   SELECT jsonb_build_object('product_id', h.product_id, 'is_unique', true, 'purchased', 1,
            'relisted', (SELECT count(*) FROM public.order_item_relists l WHERE l.product_hold_id = h.id),
            'remaining', CASE WHEN h.status = 'consumed' THEN 1 ELSE 0 END) AS x
     FROM public.product_holds h WHERE h.order_id = p_order_id AND h.status IN ('consumed', 'released')
      AND (h.status = 'consumed' OR EXISTS (SELECT 1 FROM public.order_item_relists l WHERE l.product_hold_id = h.id))
   UNION ALL
   SELECT jsonb_build_object('product_id', h.product_id, 'is_unique', false, 'purchased', h.qty,
            'relisted', coalesce((SELECT sum(l.qty) FROM public.order_item_relists l WHERE l.stock_hold_id = h.id), 0),
            'remaining', CASE WHEN h.status = 'consumed'
                              THEN h.qty - coalesce((SELECT sum(l.qty) FROM public.order_item_relists l WHERE l.stock_hold_id = h.id), 0)
                              ELSE 0 END)
     FROM public.stock_holds h WHERE h.order_id = p_order_id AND h.status IN ('consumed', 'released')
      AND (h.status = 'consumed' OR EXISTS (SELECT 1 FROM public.order_item_relists l WHERE l.stock_hold_id = h.id))
 ) s;
 RETURN jsonb_build_object('order_id', p_order_id, 'status', v_status, 'relistable', v_status = 'refunded', 'lines', v_lines);
END
$function$;

REVOKE ALL ON FUNCTION public.admin_relist_items(bigint, jsonb, text), public.admin_relist_status(bigint) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.admin_relist_items(bigint, jsonb, text), public.admin_relist_status(bigint) TO authenticated, service_role;

-- Compatibilite : memes signatures, memes cles de retour, delegation au mecanisme commun.
CREATE OR REPLACE FUNCTION public.admin_relist_order(p_order_id bigint)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $function$
BEGIN
 RETURN public.admin_relist_items(p_order_id, NULL, NULL);
END
$function$;

CREATE OR REPLACE FUNCTION public.admin_relist_piece(p_order_id bigint)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $function$
DECLARE v_status text; v_items jsonb; v_res jsonb;
BEGIN
 IF NOT coalesce(public.is_admin(), false) THEN RAISE EXCEPTION 'FORBIDDEN'; END IF;
 SELECT status INTO v_status FROM public.orders WHERE id = p_order_id FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'ORDER_NOT_FOUND'; END IF;
 IF v_status IS DISTINCT FROM 'refunded' THEN RAISE EXCEPTION 'ORDER_STATE'; END IF;
 SELECT jsonb_agg(jsonb_build_object('product_id', product_id, 'qty', 1) ORDER BY product_id) INTO v_items
   FROM public.product_holds WHERE order_id = p_order_id AND status = 'consumed';
 IF v_items IS NULL THEN RAISE EXCEPTION 'NOTHING_TO_RELIST'; END IF;
 v_res := public.admin_relist_items(p_order_id, v_items, NULL);
 RETURN jsonb_build_object('order_id', p_order_id, 'relisted', (v_res->>'pieces_relisted')::integer);
END
$function$;

UPDATE mp3_relist_backup.definitions SET installed = pg_get_functiondef(function_oid);
DO $$ BEGIN
 IF EXISTS (SELECT 1 FROM mp3_relist_backup.definitions b JOIN pg_proc p ON p.oid = b.function_oid
            WHERE p.proacl IS DISTINCT FROM b.acl OR p.proowner IS DISTINCT FROM b.owner_id) THEN
   RAISE EXCEPTION 'MP3_ACL_CHANGED';
 END IF;
END $$;
COMMIT;
