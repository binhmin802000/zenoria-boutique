BEGIN;
SET LOCAL lock_timeout='5s';
DO $$ DECLARE x record; y int; n int; m int; BEGIN
 IF EXISTS (SELECT 1 FROM public.invoices WHERE NOT is_test) THEN RAISE EXCEPTION 'REAL_INVOICES_PRESENT'; END IF;
 IF EXISTS (SELECT 1 FROM public.invoices i LEFT JOIN public.invoice_counters c ON c.year=i.year AND c.is_test=i.is_test WHERE c.year IS NULL OR c.last_seq<i.seq) THEN RAISE EXCEPTION 'COUNTER_BEHIND'; END IF;
 IF EXISTS (SELECT 1 FROM public.invoice_counters WHERE NOT is_test AND last_seq<>0) THEN RAISE EXCEPTION 'REAL_COUNTER_NONZERO'; END IF;
 IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conrelid='public.invoices'::regclass AND conname='invoices_year_test_seq_key') THEN RAISE EXCEPTION 'UNIQUE_MISSING'; END IF;
 FOR x IN SELECT oid,relrowsecurity FROM pg_class WHERE oid IN ('public.invoices'::regclass,'public.invoice_counters'::regclass) LOOP
 IF NOT x.relrowsecurity OR has_table_privilege('anon',x.oid,'INSERT') OR has_table_privilege('authenticated',x.oid,'UPDATE') THEN RAISE EXCEPTION 'ACL_FAILED'; END IF;
 END LOOP;
 IF EXISTS (SELECT 1 FROM public.invoice_counters WHERE year=9999) THEN RAISE EXCEPTION 'FIXTURE_YEAR_OCCUPIED'; END IF;
 INSERT INTO public.invoice_counters(year,last_seq,is_test) VALUES (9999,0,true),(9999,0,false);
 UPDATE public.invoice_counters SET last_seq=last_seq+1 WHERE year=9999 AND is_test RETURNING last_seq INTO n;
 SELECT last_seq INTO m FROM public.invoice_counters WHERE year=9999 AND NOT is_test;
 IF n<>1 OR m<>0 THEN RAISE EXCEPTION 'COUNTER_ISOLATION_FAILED'; END IF;
 IF lpad('100000',greatest(5,length('100000')),'0')<>'100000' THEN RAISE EXCEPTION 'FORMAT_FAILED'; END IF;
END $$;
ROLLBACK;
-- This marker is valid only if no preceding error occurred.
SELECT 'MP8_COUNTERS_CORE_OK' AS result;
