-- Run ONLY on an isolated Zenoria database with MP3-1/2 installed.
-- Borrows an existing product (no live hold) as a normal product with stock 5; rolled back.
BEGIN;
SET LOCAL lock_timeout='5s';
DO $$ DECLARE n text; f oid; BEGIN
 FOREACH n IN ARRAY ARRAY['hold_order_pieces_internal','hold_order_stock_internal','reserve_order_items'] LOOP
 f:=to_regprocedure('public.'||n||'(bigint,timestamp with time zone)');
 IF f IS NULL OR has_function_privilege('anon',f,'EXECUTE') OR has_function_privilege('authenticated',f,'EXECUTE') THEN RAISE EXCEPTION 'MP3_ACL_FAILED:%',n; END IF;
 IF position('for update' in lower(pg_get_functiondef(f)))=0 THEN RAISE EXCEPTION 'MP3_LOCK_MISSING:%',n; END IF;
 END LOOP;
 IF NOT has_function_privilege('service_role','public.reserve_order_items(bigint,timestamp with time zone)','EXECUTE') THEN RAISE EXCEPTION 'MP3_SERVICE_ACL_FAILED'; END IF;
END $$;
-- Functional fixture: select an existing normal product with stock >= 2.
-- Payments must remain off: orders below are SQL fixtures, not real checkout calls.
DO $$ DECLARE pid bigint; uid uuid; a bigint; b bigint; q integer; result jsonb; before_qty bigint; BEGIN
 IF (SELECT value FROM public.site_settings WHERE key='production_mode') IS DISTINCT FROM '{"enabled":false}'::jsonb OR (SELECT value FROM public.site_settings WHERE key='payment_methods') IS DISTINCT FROM '{"stripe_enabled":false,"transfer_enabled":false}'::jsonb THEN RAISE EXCEPTION 'MP3_UNSAFE_TEST_MODE'; END IF;
 IF EXISTS(SELECT 1 FROM public.orders WHERE is_test IS DISTINCT FROM true OR status IN ('pending','pending_transfer')) OR EXISTS(SELECT 1 FROM public.stock_holds WHERE status='active') OR EXISTS(SELECT 1 FROM public.product_holds WHERE status='active') THEN RAISE EXCEPTION 'MP3_UNSAFE_TEST_STATE'; END IF;
 -- Bijou emprunte pour le test (aucune piece reservee ou vendue), tout est annule par le ROLLBACK final.
 SELECT p.id INTO pid FROM public.products p
  WHERE NOT EXISTS (SELECT 1 FROM public.product_holds h WHERE h.product_id = p.id AND h.status IN ('active','consumed'))
    AND NOT EXISTS (SELECT 1 FROM public.stock_holds s WHERE s.product_id = p.id AND s.status = 'active')
  ORDER BY (p.is_unique IS NOT TRUE AND p.active IS TRUE) DESC, (p.is_unique IS NOT TRUE) DESC, p.id LIMIT 1;
 IF pid IS NULL THEN RAISE EXCEPTION 'MP3_NO_FREE_PRODUCT'; END IF;
 UPDATE public.products SET is_unique = false, active = true, stock = 5 WHERE id = pid;
 SELECT id INTO uid FROM auth.users ORDER BY id LIMIT 1;
 IF uid IS NULL THEN RAISE EXCEPTION 'MP3_NO_USER_ACCOUNT'; END IF;
 SELECT stock INTO q FROM public.products WHERE id=pid FOR UPDATE;
 INSERT INTO public.orders(user_id,guest_email,status,payment_method,is_test,subtotal,discount,shipping,total,transfer_due_at,shipping_full_name,shipping_address_line1,shipping_postal_code,shipping_city,shipping_country) VALUES(uid,'mp3-test@example.invalid','pending_transfer','transfer',true,0,0,0,0,now()+interval '1 day','MP3 TEST','Test','75001','Paris','FR') RETURNING id INTO a;
 INSERT INTO public.orders(user_id,guest_email,status,payment_method,is_test,subtotal,discount,shipping,total,transfer_due_at,shipping_full_name,shipping_address_line1,shipping_postal_code,shipping_city,shipping_country) VALUES(uid,'mp3-test@example.invalid','pending_transfer','transfer',true,0,0,0,0,now()+interval '1 day','MP3 TEST','Test','75001','Paris','FR') RETURNING id INTO b;
 INSERT INTO public.order_items(order_id,product_id,product_name,product_price,qty) SELECT a,id,name,price,q FROM public.products WHERE id=pid;
 INSERT INTO public.order_items(order_id,product_id,product_name,product_price,qty) SELECT b,id,name,price,1 FROM public.products WHERE id=pid;
 result:=public.reserve_order_items(a,null);
 IF (result->>'stock_held')::int IS DISTINCT FROM 1 THEN RAISE EXCEPTION 'MP3_RESERVE_FAILED'; END IF;
 PERFORM public.reserve_order_items(a,null);
 SELECT count(*) INTO before_qty FROM public.stock_holds WHERE order_id=a AND status='active' AND qty=q AND expires_at IS NULL;
 IF before_qty<>1 THEN RAISE EXCEPTION 'MP3_IDEMPOTENCE_FAILED'; END IF;
 BEGIN PERFORM public.reserve_order_items(b,null); RAISE EXCEPTION 'MP3_OVERBOOK_ACCEPTED'; EXCEPTION WHEN raise_exception THEN IF SQLERRM NOT LIKE 'STOCK_UNAVAILABLE:%' THEN RAISE; END IF; END;
 IF EXISTS(SELECT 1 FROM public.stock_holds WHERE order_id=b) THEN RAISE EXCEPTION 'MP3_PARTIAL_HOLD'; END IF;
 IF (SELECT stock FROM public.products WHERE id=pid) IS DISTINCT FROM q THEN RAISE EXCEPTION 'MP3_STOCK_CHANGED'; END IF;
END $$;
SELECT 'MP3_RESERVATION_CORE_OK' AS resultat;
ROLLBACK;
