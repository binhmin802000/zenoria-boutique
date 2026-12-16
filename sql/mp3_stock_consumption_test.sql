-- ONLY on an isolated test database. Fixtures roll back; sequences may advance.
BEGIN;
SET LOCAL lock_timeout='5s';
DO $$ DECLARE pid bigint; uid uuid; a bigint; q integer; r jsonb; h bigint; BEGIN
 IF (SELECT value FROM public.site_settings WHERE key='production_mode') IS DISTINCT FROM '{"enabled":false}'::jsonb OR (SELECT value FROM public.site_settings WHERE key='payment_methods') IS DISTINCT FROM '{"stripe_enabled":false,"transfer_enabled":false}'::jsonb THEN RAISE EXCEPTION 'MP3_UNSAFE_TEST_MODE'; END IF;
 IF EXISTS(SELECT 1 FROM public.orders WHERE is_test IS DISTINCT FROM true OR status IN ('pending','pending_transfer')) OR EXISTS(SELECT 1 FROM public.stock_holds WHERE status='active') OR EXISTS(SELECT 1 FROM public.product_holds WHERE status='active') THEN RAISE EXCEPTION 'MP3_UNSAFE_TEST_STATE'; END IF;
 IF has_function_privilege('anon','public.consume_order_items(bigint)','EXECUTE') OR has_function_privilege('authenticated','public.consume_order_items(bigint)','EXECUTE') OR NOT has_function_privilege('service_role','public.consume_order_items(bigint)','EXECUTE') THEN RAISE EXCEPTION 'MP3_ACL_FAILED'; END IF;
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
 INSERT INTO public.order_items(order_id,product_id,product_name,product_price,qty) SELECT a,id,name,price,2 FROM public.products WHERE id=pid;
 BEGIN PERFORM public.consume_order_items(a); RAISE EXCEPTION 'MISSING_ACCEPTED'; EXCEPTION WHEN raise_exception THEN IF SQLERRM NOT LIKE 'RESERVATION_MISSING:%' THEN RAISE; END IF; END;
 PERFORM public.reserve_order_items(a,NULL);
 SELECT id INTO STRICT h FROM public.stock_holds WHERE order_id=a AND product_id=pid AND status='active';
 BEGIN
 UPDATE public.products SET stock=1 WHERE id=pid;
 PERFORM public.consume_order_items(a);
 RAISE EXCEPTION 'INSUFFICIENT_ACCEPTED';
 EXCEPTION WHEN raise_exception THEN IF SQLERRM NOT LIKE 'STOCK_INSUFFICIENT:%' THEN RAISE; END IF; END;
 IF (SELECT status FROM public.stock_holds WHERE id=h) IS DISTINCT FROM 'active' OR (SELECT stock FROM public.products WHERE id=pid) IS DISTINCT FROM q THEN RAISE EXCEPTION 'MP3_ROLLBACK_FAILED'; END IF;
 r:=public.consume_order_items(a);
 IF (r->'stock'->>'consumed')::integer IS DISTINCT FROM 1 OR (SELECT stock FROM public.products WHERE id=pid) IS DISTINCT FROM q-2 THEN RAISE EXCEPTION 'MP3_CONSUMPTION_FAILED'; END IF;
 r:=public.consume_order_items(a);
 IF (r->'stock'->>'consumed')::integer IS DISTINCT FROM 0 OR (SELECT stock FROM public.products WHERE id=pid) IS DISTINCT FROM q-2 THEN RAISE EXCEPTION 'MP3_DOUBLE_CONSUMPTION'; END IF;
END $$;
SELECT 'MP3_CONSUMPTION_CORE_OK' AS resultat;
ROLLBACK;
