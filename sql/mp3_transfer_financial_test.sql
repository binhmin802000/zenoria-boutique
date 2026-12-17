-- ISOLATED ZENORIA DATABASE ONLY. After apply. No orders or persistent writes.
BEGIN;
SET LOCAL search_path = '';
SET LOCAL lock_timeout = '5s';
DO $test$
DECLARE r record; cfg jsonb; items jsonb; changed_items jsonb; a numeric; f numeric; expired_code text;
BEGIN
 IF (SELECT value FROM public.site_settings WHERE key='production_mode') IS DISTINCT FROM '{"enabled":false}'::jsonb
    OR (SELECT value FROM public.site_settings WHERE key='payment_methods') IS DISTINCT FROM '{"stripe_enabled":false,"transfer_enabled":false}'::jsonb THEN
   RAISE EXCEPTION 'MP3_UNSAFE_TEST_MODE';
 END IF;
 IF position('PERFORM public.mp3_assert_financial(' IN pg_get_functiondef('public.create_transfer_order(uuid,text,jsonb,numeric,numeric,numeric,numeric,text,text,text,text,text,text,text,boolean)'::regprocedure)) = 0 THEN RAISE EXCEPTION 'MP3_GUARD_NOT_CONNECTED'; END IF;
 IF (SELECT count(*) FROM pg_constraint WHERE convalidated AND
    ((conrelid='public.products'::regclass AND conname IN ('mp3_price_valid','mp3_promo_price_valid'))
    OR (conrelid='public.promo_codes'::regclass AND conname='mp3_promo_value_valid'))) <> 3 THEN
   RAISE EXCEPTION 'MP3_CONSTRAINTS_MISSING';
 END IF;
 IF has_function_privilege('anon','public.mp3_assert_financial(jsonb,numeric,numeric,numeric,numeric,text)','EXECUTE') OR has_function_privilege('authenticated','public.mp3_assert_financial(jsonb,numeric,numeric,numeric,numeric,text)','EXECUTE')
    OR has_function_privilege('service_role','public.mp3_assert_financial(jsonb,numeric,numeric,numeric,numeric,text)','EXECUTE') THEN RAISE EXCEPTION 'MP3_HELPER_ACL_FAILED'; END IF;
 SELECT id,least(price,coalesce(promo_price,price))::numeric AS price INTO r
 FROM public.products WHERE active IS TRUE ORDER BY id LIMIT 1;
 IF NOT FOUND THEN RAISE EXCEPTION 'MP3_FIXTURE_MISSING'; END IF;
 SELECT value INTO STRICT cfg FROM public.site_settings WHERE key='shipping';
 a:=r.price;
 f:=CASE WHEN (cfg->>'enabled')::boolean AND a >= (cfg->>'threshold')::numeric AND a>=0.50 THEN 0 ELSE (cfg->>'fee')::numeric END;
 items:=jsonb_build_array(jsonb_build_object('product_id',r.id,'qty',1,'unit_price',a));
 changed_items:=jsonb_set(items,'{0,unit_price}',to_jsonb(a+0.01));
 PERFORM public.mp3_assert_financial(items,a,0,f,a+f,NULL);
 BEGIN
   PERFORM public.mp3_assert_financial(changed_items,a,0,f,a+f,NULL);
   RAISE EXCEPTION 'MP3_CHANGED_PRICE_ACCEPTED';
 EXCEPTION WHEN raise_exception THEN IF SQLERRM <> 'PRICE_MISMATCH' THEN RAISE; END IF; END;
 BEGIN
   PERFORM public.mp3_assert_financial(items,a,0,f,a+f+0.01,NULL);
   RAISE EXCEPTION 'MP3_WRONG_TOTAL_ACCEPTED';
 EXCEPTION WHEN raise_exception THEN IF SQLERRM <> 'FINANCIAL_CHANGED' THEN RAISE; END IF; END;
 BEGIN
   PERFORM public.mp3_assert_financial(items,a,0,f+0.01,a+f+0.01,NULL);
   RAISE EXCEPTION 'MP3_WRONG_SHIPPING_ACCEPTED';
 EXCEPTION WHEN raise_exception THEN IF SQLERRM <> 'FINANCIAL_CHANGED' THEN RAISE; END IF; END;
 SELECT code INTO expired_code FROM public.promo_codes WHERE active IS TRUE AND ends_at <= clock_timestamp() ORDER BY code LIMIT 1;
 IF expired_code IS NOT NULL THEN
   BEGIN
     PERFORM public.mp3_assert_financial(items,a,0,f,a+f,expired_code);
     RAISE EXCEPTION 'MP3_EXPIRED_PROMO_ACCEPTED';
   EXCEPTION WHEN raise_exception THEN IF SQLERRM <> 'PROMO_INVALID' THEN RAISE; END IF; END;
 ELSE
   RAISE NOTICE 'MP3_EXPIRED_PROMO_FIXTURE_ABSENT: scenario not run';
 END IF;
END;
$test$;
SELECT 'MP3_FINANCIAL_CORE_OK' AS resultat;
ROLLBACK;
