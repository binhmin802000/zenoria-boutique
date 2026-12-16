-- MP3-4c. Maintenance only. Apply after MP3-4a; coordinate with MP3-1 to MP3-3.
BEGIN;
SET LOCAL search_path = '';
SET LOCAL lock_timeout = '5s';
LOCK TABLE public.orders, public.products, public.product_holds, public.stock_holds IN ACCESS EXCLUSIVE MODE;
LOCK TABLE public.site_settings IN SHARE ROW EXCLUSIVE MODE;
DO $$ BEGIN
 IF (SELECT value FROM public.site_settings WHERE key='production_mode') IS DISTINCT FROM '{"enabled":false}'::jsonb OR (SELECT value FROM public.site_settings WHERE key='payment_methods') IS DISTINCT FROM '{"stripe_enabled":false,"transfer_enabled":false}'::jsonb THEN RAISE EXCEPTION 'MP3_PAYMENTS_NOT_SUSPENDED'; END IF;
 IF EXISTS(SELECT 1 FROM public.orders WHERE is_test IS DISTINCT FROM true OR status IN ('pending','pending_transfer')) OR EXISTS(SELECT 1 FROM public.stock_holds WHERE status='active') OR EXISTS(SELECT 1 FROM public.product_holds WHERE status='active') THEN RAISE EXCEPTION 'MP3_UNSAFE_STATE'; END IF;
END $$;
LOCK TABLE public.promo_codes IN ACCESS EXCLUSIVE MODE;
ALTER TABLE public.products
 ADD CONSTRAINT mp3_price_valid CHECK (price IS NOT NULL AND price BETWEEN 0 AND 999999.99 AND price::numeric = round(price::numeric,2)),
 ADD CONSTRAINT mp3_promo_price_valid CHECK (promo_price IS NULL OR (promo_price BETWEEN 0 AND 999999.99 AND promo_price::numeric = round(promo_price::numeric,2)));
ALTER TABLE public.promo_codes ADD CONSTRAINT mp3_promo_value_valid CHECK (
 type IS NOT NULL AND (type = 'shipping' OR (value IS NOT NULL AND (
 (type = 'percent' AND value BETWEEN 0 AND 100) OR
 (type = 'fixed' AND value BETWEEN 0 AND 90071992547409.91 AND value::numeric = round(value::numeric,2))
 ))));
CREATE FUNCTION public.mp3_assert_financial(p_items jsonb, p_sub numeric, p_disc numeric, p_ship numeric, p_total numeric, p_promo text)
RETURNS void LANGUAGE plpgsql SECURITY INVOKER SET search_path TO '' AS $financial$
DECLARE
 v_cfg jsonb; v_promo record; r record; v_now timestamptz;
 v_sub numeric := 0; v_disc numeric := 0; v_fee numeric; v_threshold numeric; v_price numeric;
 v_discount_cents double precision;
BEGIN
 -- Called after the existing item checks and before any order insert.
 SELECT value INTO v_cfg FROM public.site_settings WHERE key = 'shipping' FOR SHARE;
 IF jsonb_typeof(v_cfg->'enabled') IS DISTINCT FROM 'boolean'
    OR jsonb_typeof(v_cfg->'threshold') IS DISTINCT FROM 'number'
    OR jsonb_typeof(v_cfg->'fee') IS DISTINCT FROM 'number' THEN
   RAISE EXCEPTION 'FINANCIAL_INVALID';
 END IF;
 v_fee := (v_cfg->>'fee')::numeric;
 v_threshold := (v_cfg->>'threshold')::numeric;
 IF v_fee NOT BETWEEN 0.50 AND 50 OR v_fee <> round(v_fee,2)
    OR v_threshold NOT BETWEEN 1 AND 1000 OR v_threshold <> trunc(v_threshold) THEN
   RAISE EXCEPTION 'FINANCIAL_INVALID';
 END IF;

 -- Acquire product locks in the same order as MP3-2. Re-read after locking.
 PERFORM p.id FROM public.products p
 WHERE p.id IN (SELECT (j.item->>'product_id')::bigint FROM jsonb_array_elements(p_items) AS j(item))
 ORDER BY p.id FOR UPDATE;
 FOR r IN
   SELECT j.item,p.id,p.price,p.promo_price,p.active
   FROM jsonb_array_elements(p_items) AS j(item)
   LEFT JOIN public.products p ON p.id = (j.item->>'product_id')::bigint
 LOOP
   IF r.id IS NULL OR r.active IS NOT TRUE THEN RAISE EXCEPTION 'PRODUCT_UNAVAILABLE'; END IF;
   v_price := least(r.price::numeric,coalesce(r.promo_price::numeric,r.price::numeric));
   IF v_price IS DISTINCT FROM (r.item->>'unit_price')::numeric THEN RAISE EXCEPTION 'PRICE_MISMATCH'; END IF;
   v_sub := v_sub + v_price * (r.item->>'qty')::integer;
 END LOOP;

 IF nullif(btrim(p_promo),'') IS NOT NULL THEN
   SELECT type,value,active,starts_at,ends_at INTO v_promo
   FROM public.promo_codes WHERE code = btrim(p_promo) FOR SHARE;
   IF NOT FOUND THEN RAISE EXCEPTION 'PROMO_INVALID'; END IF;
   v_now := clock_timestamp();
   IF v_promo.active IS NOT TRUE OR (v_promo.starts_at IS NOT NULL AND v_promo.starts_at > v_now)
      OR (v_promo.ends_at IS NOT NULL AND v_promo.ends_at <= v_now) THEN
     RAISE EXCEPTION 'PROMO_INVALID';
   END IF;
   CASE v_promo.type
     WHEN 'percent' THEN
       -- Match the shared JS engine's IEEE-754 operation order and Math.round
       -- for nonnegative cents, including values just below a half-cent.
       v_discount_cents := ((v_sub::double precision * v_promo.value::double precision) / 100::double precision) * 100::double precision;
       v_disc := (floor(v_discount_cents)::bigint + CASE WHEN v_discount_cents - floor(v_discount_cents) >= 0.5 THEN 1 ELSE 0 END)::numeric / 100;
     WHEN 'fixed' THEN v_disc := least(v_sub,v_promo.value::numeric);
     WHEN 'shipping' THEN v_disc := 0;
     ELSE RAISE EXCEPTION 'PROMO_INVALID';
   END CASE;
 END IF;
 IF (v_cfg->>'enabled')::boolean AND v_sub >= v_threshold AND v_sub - v_disc >= 0.50 THEN v_fee := 0; END IF;
 IF p_sub IS DISTINCT FROM v_sub OR p_disc IS DISTINCT FROM v_disc OR p_ship IS DISTINCT FROM v_fee
    OR p_total IS DISTINCT FROM v_sub - v_disc + v_fee OR p_total < 0.50 THEN
   RAISE EXCEPTION 'FINANCIAL_CHANGED';
 END IF;
END;
$financial$;
REVOKE ALL ON FUNCTION public.mp3_assert_financial(jsonb,numeric,numeric,numeric,numeric,text) FROM PUBLIC, anon, authenticated, service_role;
CREATE SCHEMA mp3_financial_backup;
REVOKE ALL ON SCHEMA mp3_financial_backup FROM PUBLIC, anon, authenticated, service_role;
CREATE TABLE mp3_financial_backup.definition AS
 SELECT pg_get_functiondef('public.create_transfer_order(uuid,text,jsonb,numeric,numeric,numeric,numeric,text,text,text,text,text,text,text,boolean)'::regprocedure) AS original, NULL::text AS installed;
REVOKE ALL ON TABLE mp3_financial_backup.definition FROM PUBLIC, anon, authenticated, service_role;
DO $patch$
DECLARE d text; owner_oid oid;
        anchor constant text := 'insert into public.orders (';
BEGIN
 SELECT original INTO STRICT d FROM mp3_financial_backup.definition;
 IF position('PERFORM public.mp3_assert_transfer_mode(p_is_test);' IN d) = 0 THEN
   RAISE EXCEPTION 'MP3_4A_REQUIRED';
 END IF;
 IF position('PERFORM public.mp3_assert_financial(' IN d) <> 0
    OR length(d) - length(replace(d,anchor,'')) <> length(anchor) THEN
   RAISE EXCEPTION 'MP3_SOURCE_CHANGED';
 END IF;
 SELECT proowner INTO STRICT owner_oid FROM pg_proc WHERE oid = 'public.create_transfer_order(uuid,text,jsonb,numeric,numeric,numeric,numeric,text,text,text,text,text,text,text,boolean)'::regprocedure;
 IF NOT has_function_privilege(owner_oid,'public.mp3_assert_financial(jsonb,numeric,numeric,numeric,numeric,text)'::regprocedure,'EXECUTE') THEN
   RAISE EXCEPTION 'MP3_FUNCTION_OWNER_MISMATCH';
 END IF;
 EXECUTE replace(d,anchor,'PERFORM public.mp3_assert_financial(p_items,p_subtotal,p_discount,p_shipping,p_total,p_promo_code);' || chr(10) || ' ' || anchor);
 UPDATE mp3_financial_backup.definition SET installed = pg_get_functiondef('public.create_transfer_order(uuid,text,jsonb,numeric,numeric,numeric,numeric,text,text,text,text,text,text,text,boolean)'::regprocedure);
 IF has_function_privilege('anon','public.create_transfer_order(uuid,text,jsonb,numeric,numeric,numeric,numeric,text,text,text,text,text,text,text,boolean)','EXECUTE')
    OR has_function_privilege('authenticated','public.create_transfer_order(uuid,text,jsonb,numeric,numeric,numeric,numeric,text,text,text,text,text,text,text,boolean)','EXECUTE')
    OR NOT has_function_privilege('service_role','public.create_transfer_order(uuid,text,jsonb,numeric,numeric,numeric,numeric,text,text,text,text,text,text,text,boolean)','EXECUTE')
    OR has_function_privilege('anon','public.mp3_assert_financial(jsonb,numeric,numeric,numeric,numeric,text)','EXECUTE')
    OR has_function_privilege('authenticated','public.mp3_assert_financial(jsonb,numeric,numeric,numeric,numeric,text)','EXECUTE')
    OR has_function_privilege('service_role','public.mp3_assert_financial(jsonb,numeric,numeric,numeric,numeric,text)','EXECUTE') THEN
   RAISE EXCEPTION 'MP3_ACL_FAILED';
 END IF;
END;
$patch$;
COMMIT;
