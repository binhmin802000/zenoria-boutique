BEGIN;
-- Requires an existing test transfer order; temporarily change status inside rollback.
DO $$
DECLARE oid bigint; uid uuid; other_uid uuid; result jsonb; expected_total numeric; expected_due timestamptz;
BEGIN
 SELECT id,user_id,total,transfer_due_at INTO oid,uid,expected_total,expected_due FROM public.orders WHERE is_test IS TRUE AND payment_method='transfer' AND user_id IS NOT NULL ORDER BY id DESC LIMIT 1;
 IF oid IS NULL THEN RAISE EXCEPTION 'MP7: no suitable test order'; END IF;
 -- Test only using a temporary status change; no reservation or payment operations.
 UPDATE public.orders SET status='pending_transfer' WHERE id=oid;
 PERFORM set_config('request.jwt.claim.sub',uid::text,true);
 result:=public.customer_transfer_instructions(oid);
 IF result->>'state' IS DISTINCT FROM 'ok' OR result->'is_test' IS DISTINCT FROM 'true'::jsonb OR result->>'iban' IS DISTINCT FROM 'TEST-NON-UTILISABLE' OR result->>'beneficiary' IS DISTINCT FROM 'ZENORIA TEST' OR (result->>'total')::numeric IS DISTINCT FROM expected_total OR (result->>'due_at')::timestamptz IS DISTINCT FROM expected_due THEN RAISE EXCEPTION 'MP7: test instructions mismatch'; END IF;
 DELETE FROM public.site_settings WHERE key='bank_transfer_test';
 result:=public.customer_transfer_instructions(oid);
 IF result->>'state' IS DISTINCT FROM 'unavailable' OR result ? 'iban' THEN RAISE EXCEPTION 'MP7: fallback detected'; END IF;
 UPDATE public.orders SET status='cancelled' WHERE id=oid;
 BEGIN PERFORM public.customer_transfer_instructions(oid); RAISE EXCEPTION 'UNEXPECTED_SUCCESS'; EXCEPTION WHEN others THEN IF SQLERRM <> 'ORDER_STATE' THEN RAISE; END IF; END;
END $$;
ROLLBACK;
SELECT 'MP7_INSTRUCTIONS_CORE_OK' AS result;
