BEGIN;
SET LOCAL lock_timeout = '5s';
LOCK TABLE public.orders, public.products, public.product_holds, public.stock_holds IN ACCESS EXCLUSIVE MODE;
DO $$ BEGIN
 IF (SELECT value FROM public.site_settings WHERE key='production_mode') IS DISTINCT FROM '{"enabled":false}'::jsonb OR (SELECT value FROM public.site_settings WHERE key='payment_methods') IS DISTINCT FROM '{"stripe_enabled":false,"transfer_enabled":false}'::jsonb THEN RAISE EXCEPTION 'MP3_PAYMENTS_NOT_SUSPENDED'; END IF;
 IF EXISTS(SELECT 1 FROM public.orders WHERE is_test IS DISTINCT FROM true OR status IN ('pending','pending_transfer')) OR EXISTS(SELECT 1 FROM public.stock_holds WHERE status='active') OR EXISTS(SELECT 1 FROM public.product_holds WHERE status='active') THEN RAISE EXCEPTION 'MP3_UNSAFE_STATE'; END IF;
END $$;
DO $$ BEGIN
 IF to_regclass('public.stock_holds_one_live_per_order_product') IS NULL THEN RAISE EXCEPTION 'MP3_1_REQUIRED'; END IF;
 IF position('for update' in lower(pg_get_functiondef('public.reserve_order_items(bigint,timestamp with time zone)'::regprocedure)))=0 THEN RAISE EXCEPTION 'MP3_2_REQUIRED'; END IF;
END $$;
CREATE SCHEMA mp3_consumption_backup;
REVOKE ALL ON SCHEMA mp3_consumption_backup FROM PUBLIC, anon, authenticated, service_role;
CREATE TABLE mp3_consumption_backup.definitions AS
SELECT p.oid::regprocedure::text AS signature, pg_get_functiondef(p.oid) AS definition
FROM pg_proc p WHERE p.oid IN ('public.consume_order_pieces(bigint)'::regprocedure,'public.consume_order_stock(bigint)'::regprocedure,'public.consume_order_items(bigint)'::regprocedure,'public.admin_confirm_transfer(bigint,numeric,date,text)'::regprocedure);
REVOKE ALL ON TABLE mp3_consumption_backup.definitions FROM PUBLIC, anon, authenticated, service_role;
CREATE OR REPLACE FUNCTION public.consume_order_pieces(p_order_id bigint) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $function$
DECLARE v_method text; v_status text; r record; v_done integer:=0; v_conflicts bigint[]:='{}'; v_n integer;
BEGIN
 SELECT payment_method,status INTO v_method,v_status FROM public.orders WHERE id=p_order_id FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'ORDER_NOT_FOUND'; END IF;
 IF v_method IS DISTINCT FROM 'transfer' AND v_method IS DISTINCT FROM 'card' THEN RAISE EXCEPTION 'ORDER_STATE'; END IF;
 IF v_method='transfer' AND v_status IS DISTINCT FROM 'pending_transfer' AND v_status NOT IN ('paid','shipped','delivered') THEN RAISE EXCEPTION 'ORDER_STATE'; END IF;
 IF v_method='card' AND (v_status IS NULL OR v_status NOT IN ('paid','shipped','delivered')) THEN RAISE EXCEPTION 'ORDER_STATE'; END IF;
 PERFORM p.id FROM public.products p WHERE EXISTS(SELECT 1 FROM public.order_items oi WHERE oi.order_id=p_order_id AND oi.product_id=p.id) ORDER BY p.id FOR UPDATE;
 IF v_method='transfer' AND (NOT EXISTS(SELECT 1 FROM public.order_items WHERE order_id=p_order_id) OR EXISTS(SELECT 1 FROM public.order_items oi LEFT JOIN public.products p ON p.id=oi.product_id WHERE oi.order_id=p_order_id AND (p.id IS NULL OR oi.qty IS NULL OR oi.qty<=0))) THEN RAISE EXCEPTION 'RESERVATION_MISSING'; END IF;
 FOR r IN SELECT oi.product_id,sum(oi.qty) AS qty FROM public.order_items oi JOIN public.products p ON p.id=oi.product_id WHERE oi.order_id=p_order_id AND p.is_unique IS TRUE GROUP BY oi.product_id ORDER BY oi.product_id LOOP
 IF r.qty<>1 THEN RAISE EXCEPTION 'UNIQUE_QTY:%',r.product_id; END IF;
 IF EXISTS(SELECT 1 FROM public.product_holds WHERE product_id=r.product_id AND order_id=p_order_id AND status='consumed') THEN v_done:=v_done+1; CONTINUE; END IF;
 IF v_method='transfer' AND v_status<>'pending_transfer' THEN RAISE EXCEPTION 'RESERVATION_MISSING:%',r.product_id; END IF;
 UPDATE public.product_holds SET status='consumed',expires_at=NULL WHERE product_id=r.product_id AND order_id=p_order_id AND status='active' AND (v_method='card' OR expires_at IS NULL);
 GET DIAGNOSTICS v_n=ROW_COUNT;
 IF v_n=1 THEN v_done:=v_done+1; CONTINUE; END IF;
 IF v_method='transfer' THEN RAISE EXCEPTION 'RESERVATION_MISSING:%',r.product_id; END IF;
 BEGIN INSERT INTO public.product_holds(product_id,order_id,status) VALUES(r.product_id,p_order_id,'consumed'); v_done:=v_done+1; EXCEPTION WHEN unique_violation THEN v_conflicts:=v_conflicts||r.product_id; END;
 END LOOP;
 RETURN jsonb_build_object('consumed',v_done,'conflicts',to_jsonb(v_conflicts));
END;
$function$;
CREATE OR REPLACE FUNCTION public.consume_order_stock(p_order_id bigint) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $function$
DECLARE v_method text; v_status text; r record; h record; v_done integer:=0; v_n integer;
BEGIN
 SELECT payment_method,status INTO v_method,v_status FROM public.orders WHERE id=p_order_id FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'ORDER_NOT_FOUND'; END IF;
 IF v_method IS DISTINCT FROM 'transfer' AND v_method IS DISTINCT FROM 'card' THEN RAISE EXCEPTION 'ORDER_STATE'; END IF;
 IF v_method='transfer' AND v_status IS DISTINCT FROM 'pending_transfer' AND v_status NOT IN ('paid','shipped','delivered') THEN RAISE EXCEPTION 'ORDER_STATE'; END IF;
 IF v_method='card' AND (v_status IS NULL OR v_status NOT IN ('paid','shipped','delivered')) THEN RAISE EXCEPTION 'ORDER_STATE'; END IF;
 PERFORM p.id FROM public.products p WHERE EXISTS(SELECT 1 FROM public.order_items oi WHERE oi.order_id=p_order_id AND oi.product_id=p.id) ORDER BY p.id FOR UPDATE;
 IF v_method='transfer' AND (NOT EXISTS(SELECT 1 FROM public.order_items WHERE order_id=p_order_id) OR EXISTS(SELECT 1 FROM public.order_items oi LEFT JOIN public.products p ON p.id=oi.product_id WHERE oi.order_id=p_order_id AND (p.id IS NULL OR oi.qty IS NULL OR oi.qty<=0))) THEN RAISE EXCEPTION 'RESERVATION_MISSING'; END IF;
 FOR r IN SELECT oi.product_id,sum(oi.qty) AS qty FROM public.order_items oi JOIN public.products p ON p.id=oi.product_id WHERE oi.order_id=p_order_id AND p.is_unique IS NOT TRUE GROUP BY oi.product_id ORDER BY oi.product_id LOOP
 SELECT id,qty,status,expires_at INTO h FROM public.stock_holds WHERE order_id=p_order_id AND product_id=r.product_id AND status IN ('active','consumed') FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'RESERVATION_MISSING:%',r.product_id; END IF;
 IF h.qty IS DISTINCT FROM r.qty THEN RAISE EXCEPTION 'RESERVATION_MISMATCH:%',r.product_id; END IF;
 IF h.status='consumed' THEN CONTINUE; END IF;
 IF v_method='transfer' AND (v_status<>'pending_transfer' OR h.expires_at IS NOT NULL) THEN RAISE EXCEPTION 'RESERVATION_MISMATCH:%',r.product_id; END IF;
 UPDATE public.stock_holds SET status='consumed' WHERE id=h.id AND status='active';
 GET DIAGNOSTICS v_n=ROW_COUNT;
 IF v_n<>1 THEN RAISE EXCEPTION 'RESERVATION_MISMATCH:%',r.product_id; END IF;
 UPDATE public.products SET stock=stock-r.qty WHERE id=r.product_id AND stock>=r.qty;
 IF NOT FOUND THEN RAISE EXCEPTION 'STOCK_INSUFFICIENT:%',r.product_id; END IF;
 v_done:=v_done+1;
 END LOOP;
 RETURN jsonb_build_object('consumed',v_done,'alerts','[]'::jsonb);
END;
$function$;
CREATE OR REPLACE FUNCTION public.consume_order_items(p_order_id bigint) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $function$
DECLARE v_method text; v_status text; v_pieces jsonb; v_stock jsonb;
BEGIN
 SELECT payment_method,status INTO v_method,v_status FROM public.orders WHERE id=p_order_id FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'ORDER_NOT_FOUND'; END IF;
 IF v_method IS DISTINCT FROM 'transfer' AND v_method IS DISTINCT FROM 'card' THEN RAISE EXCEPTION 'ORDER_STATE'; END IF;
 IF v_method='transfer' AND v_status IS DISTINCT FROM 'pending_transfer' AND v_status NOT IN ('paid','shipped','delivered') THEN RAISE EXCEPTION 'ORDER_STATE'; END IF;
 IF v_method='card' AND (v_status IS NULL OR v_status NOT IN ('paid','shipped','delivered')) THEN RAISE EXCEPTION 'ORDER_STATE'; END IF;
 PERFORM p.id FROM public.products p WHERE EXISTS(SELECT 1 FROM public.order_items oi WHERE oi.order_id=p_order_id AND oi.product_id=p.id) ORDER BY p.id FOR UPDATE;
 IF v_method='transfer' AND (NOT EXISTS(SELECT 1 FROM public.order_items WHERE order_id=p_order_id) OR EXISTS(SELECT 1 FROM public.order_items oi LEFT JOIN public.products p ON p.id=oi.product_id WHERE oi.order_id=p_order_id AND (p.id IS NULL OR oi.qty IS NULL OR oi.qty<=0))) THEN RAISE EXCEPTION 'RESERVATION_MISSING'; END IF;
 v_pieces:=public.consume_order_pieces(p_order_id);
 IF jsonb_array_length(v_pieces->'conflicts')>0 THEN RAISE EXCEPTION 'PIECE_CONFLICT:%',(v_pieces->'conflicts')::text; END IF;
 v_stock:=public.consume_order_stock(p_order_id);
 RETURN jsonb_build_object('pieces',v_pieces,'stock',v_stock);
END;
$function$;
DO $$ DECLARE d text; n text; BEGIN
 SELECT definition INTO STRICT d FROM mp3_consumption_backup.definitions WHERE signature LIKE '%admin_confirm_transfer(%';
 n:=replace(d,'select id, status, total, created_at into v_o','select id, status, total, created_at, payment_method into v_o');
 IF n=d THEN RAISE EXCEPTION 'MP3_CONFIRM_SOURCE_CHANGED'; END IF;
 d:=n;
 n:=replace(d, 'if v_o.status <> ''pending_transfer'' then', 'if v_o.status IS DISTINCT FROM ''pending_transfer'' OR v_o.payment_method IS DISTINCT FROM ''transfer'' then');
 IF n=d THEN RAISE EXCEPTION 'MP3_CONFIRM_SOURCE_CHANGED'; END IF;
 IF position('public.consume_order_items(p_order_id)' in n)=0 OR position('public.issue_invoice_for_order(p_order_id)' in n)=0 THEN RAISE EXCEPTION 'MP3_CONFIRM_SOURCE_CHANGED'; END IF;
 EXECUTE n;
END $$;
COMMIT;
