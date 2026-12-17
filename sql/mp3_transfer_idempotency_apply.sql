-- MP3-4d. Isolated recipe first. Apply after MP3-4c. Suspend checkout traffic for cutover.
BEGIN;
SET LOCAL search_path='';
SET LOCAL lock_timeout='5s';
DO $$ BEGIN
 IF to_regclass('mp3_financial_backup.definition') IS NULL THEN RAISE EXCEPTION 'MP3_4C_REQUIRED'; END IF;
 IF NOT EXISTS (SELECT 1 FROM mp3_financial_backup.definition WHERE installed=pg_get_functiondef('public.create_transfer_order(uuid,text,jsonb,numeric,numeric,numeric,numeric,text,text,text,text,text,text,text,boolean)'::regprocedure)) THEN RAISE EXCEPTION 'MP3_4C_SOURCE_CHANGED'; END IF;
 IF (SELECT value->'enabled' FROM public.site_settings WHERE key='production_mode') IS DISTINCT FROM 'false'::jsonb OR (SELECT value->'transfer_enabled' FROM public.site_settings WHERE key='payment_methods') IS DISTINCT FROM 'false'::jsonb OR (SELECT value->'stripe_enabled' FROM public.site_settings WHERE key='payment_methods') IS DISTINCT FROM 'false'::jsonb THEN RAISE EXCEPTION 'MP3_PAYMENTS_NOT_SUSPENDED'; END IF;
END $$;
CREATE SCHEMA mp3_transfer_idem;
REVOKE ALL ON SCHEMA mp3_transfer_idem FROM PUBLIC,anon,authenticated,service_role;
CREATE TABLE mp3_transfer_idem.attempts (
 user_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
 request_key uuid NOT NULL,
 fingerprint text,
 order_id bigint UNIQUE REFERENCES public.orders(id) ON DELETE CASCADE,
 PRIMARY KEY(user_id,request_key),
 CHECK ((order_id IS NULL AND fingerprint IS NULL) OR (order_id IS NOT NULL AND fingerprint IS NOT NULL AND fingerprint ~ '^[0-9a-f]{64}$'))
);
REVOKE ALL ON mp3_transfer_idem.attempts FROM PUBLIC,anon,authenticated,service_role;
CREATE FUNCTION public.mp3_transfer_attempt(p_user_id uuid,p_key uuid,p_retire boolean)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE v record;
BEGIN
 IF p_user_id IS NULL OR p_key IS NULL OR p_retire IS NULL THEN RAISE EXCEPTION 'INVALID_IDEMPOTENCY_KEY'; END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended('zenoria:transfer:' || p_user_id::text || ':' || p_key::text,0));
 SELECT a.fingerprint,a.order_id,o.total,o.transfer_due_at,o.status,o.is_test,o.user_id AS owner_id,o.payment_method INTO v
 FROM mp3_transfer_idem.attempts a LEFT JOIN public.orders o ON o.id=a.order_id
 WHERE a.user_id=p_user_id AND a.request_key=p_key;
 IF FOUND THEN
   IF v.order_id IS NULL THEN RETURN jsonb_build_object('state','retired'); END IF;
   IF v.owner_id IS DISTINCT FROM p_user_id OR v.payment_method IS DISTINCT FROM 'transfer' THEN RAISE EXCEPTION 'IDEMPOTENCY_INTEGRITY'; END IF;
   RETURN jsonb_build_object('state','found','fingerprint',v.fingerprint,'order_id',v.order_id,'total',v.total,'due_at',v.transfer_due_at,'status',v.status,'is_test',v.is_test);
 END IF;
 IF p_retire THEN
   INSERT INTO mp3_transfer_idem.attempts(user_id,request_key) VALUES(p_user_id,p_key);
   RETURN jsonb_build_object('state','retired');
 END IF;
 RETURN jsonb_build_object('state','missing');
END $$;
CREATE FUNCTION public.mp3_create_transfer_once(p_user_id uuid,p_key uuid,p_fingerprint text,p_email text,p_items jsonb,p_subtotal numeric,p_discount numeric,p_shipping numeric,p_total numeric,p_promo_code text,p_ship_name text,p_ship_line1 text,p_ship_line2 text,p_ship_postal text,p_ship_city text,p_ship_phone text,p_is_test boolean)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE v jsonb; created jsonb; oid bigint;
BEGIN
 IF p_fingerprint IS NULL OR p_fingerprint !~ '^[0-9a-f]{64}$' THEN RAISE EXCEPTION 'INVALID_IDEMPOTENCY_KEY'; END IF;
 -- The lookup acquires the same transaction lock used by recovery and retains it through commit.
 v:=public.mp3_transfer_attempt(p_user_id,p_key,false);
 IF v->>'state'='retired' THEN RAISE EXCEPTION 'IDEMPOTENCY_RETIRED'; END IF;
 IF v->>'state'='found' THEN
   IF v->>'fingerprint' IS DISTINCT FROM p_fingerprint THEN RAISE EXCEPTION 'IDEMPOTENCY_CONFLICT'; END IF;
   RETURN (v-'fingerprint') || jsonb_build_object('replayed',true);
 END IF;
 SELECT to_jsonb(x) INTO STRICT created FROM public.create_transfer_order(p_user_id,p_email,p_items,p_subtotal,p_discount,p_shipping,p_total,p_promo_code,p_ship_name,p_ship_line1,p_ship_line2,p_ship_postal,p_ship_city,p_ship_phone,p_is_test) AS x;
 oid:=coalesce(created->>'order_id',created->'create_transfer_order'->>'order_id')::bigint;
 IF NOT EXISTS (SELECT 1 FROM public.orders WHERE id=oid AND user_id=p_user_id AND payment_method='transfer') THEN RAISE EXCEPTION 'IDEMPOTENCY_INTEGRITY'; END IF;
 INSERT INTO mp3_transfer_idem.attempts VALUES(p_user_id,p_key,p_fingerprint,oid);
 RETURN (public.mp3_transfer_attempt(p_user_id,p_key,false)-'fingerprint') || jsonb_build_object('replayed',false);
END $$;
REVOKE ALL ON FUNCTION public.mp3_transfer_attempt(uuid,uuid,boolean),public.mp3_create_transfer_once(uuid,uuid,text,text,jsonb,numeric,numeric,numeric,numeric,text,text,text,text,text,text,text,boolean) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.mp3_transfer_attempt(uuid,uuid,boolean),public.mp3_create_transfer_once(uuid,uuid,text,text,jsonb,numeric,numeric,numeric,numeric,text,text,text,text,text,text,text,boolean) TO service_role;
NOTIFY pgrst, 'reload schema';
COMMIT;
