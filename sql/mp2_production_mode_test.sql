BEGIN;
DO $$
DECLARE v_id bigint; v jsonb; rejected boolean; n integer;
BEGIN
 SELECT value INTO v FROM public.site_settings WHERE key='production_mode';
 IF v IS DISTINCT FROM '{"enabled":false}'::jsonb THEN RAISE EXCEPTION 'MP2: expected OFF'; END IF;
 FOREACH v IN ARRAY ARRAY['{}'::jsonb,'null'::jsonb,'{"enabled":"true"}'::jsonb,'{"enabled":1}'::jsonb,'{"enabled":false,"extra":true}'::jsonb] LOOP
  rejected:=false;
  BEGIN UPDATE public.site_settings SET value=v WHERE key='production_mode'; EXCEPTION WHEN check_violation THEN rejected:=true; END;
  IF NOT rejected THEN RAISE EXCEPTION 'MP2: invalid value accepted: %',v; END IF;
 END LOOP;
 UPDATE public.site_settings SET value='{"enabled":true}' WHERE key='production_mode';
 UPDATE public.site_settings SET value='{"enabled":false}' WHERE key='production_mode';
 SELECT id INTO v_id FROM public.orders WHERE is_test IS TRUE ORDER BY id LIMIT 1;
 IF v_id IS NULL THEN RAISE EXCEPTION 'MP2: no test order'; END IF;
 rejected:=false;
 BEGIN UPDATE public.orders SET is_test=false WHERE id=v_id; EXCEPTION WHEN check_violation THEN IF SQLERRM='IS_TEST_IMMUTABLE' THEN rejected:=true; ELSE RAISE; END IF; END;
 IF NOT rejected THEN RAISE EXCEPTION 'MP2: mutation accepted'; END IF;
 UPDATE public.orders SET is_test=is_test WHERE id=v_id;
 GET DIAGNOSTICS n=ROW_COUNT;
 IF n<>1 THEN RAISE EXCEPTION 'MP2: unchanged flag update failed'; END IF;
 -- Synthetic temporary table exercises both directions without inserting commercial orders.
 CREATE TEMP TABLE mp2_probe(is_test boolean) ON COMMIT DROP;
 CREATE TRIGGER mp2_probe_guard BEFORE UPDATE ON mp2_probe FOR EACH ROW EXECUTE FUNCTION public.mp2_orders_is_test_immutable();
 INSERT INTO mp2_probe VALUES(false);
 rejected:=false;
 BEGIN UPDATE mp2_probe SET is_test=true; EXCEPTION WHEN check_violation THEN IF SQLERRM='IS_TEST_IMMUTABLE' THEN rejected:=true; ELSE RAISE; END IF; END;
 IF NOT rejected THEN RAISE EXCEPTION 'MP2: reverse mutation accepted'; END IF;
 rejected:=false;
 BEGIN UPDATE mp2_probe SET is_test=null; EXCEPTION WHEN check_violation THEN IF SQLERRM='IS_TEST_IMMUTABLE' THEN rejected:=true; ELSE RAISE; END IF; END;
 IF NOT rejected THEN RAISE EXCEPTION 'MP2: null mutation accepted'; END IF;
END $$;
-- Inspect policy definitions and journal trigger; effective user tests remain separate.
SELECT policyname,cmd,roles,qual,with_check FROM pg_policies WHERE schemaname='public' AND tablename='site_settings';
SELECT tgname,tgenabled FROM pg_trigger WHERE tgrelid='public.site_settings'::regclass AND NOT tgisinternal;
ROLLBACK;
SELECT 'MP2_CORE_TEST_OK' AS result;
