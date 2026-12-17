BEGIN;
SET LOCAL lock_timeout='5s';
-- Test actual deployed constraint expressions and index predicate on isolated temporary tables.
-- No persistent product, order, hold or invoice is written.
DO $$ DECLARE c1 text; c2 text; pred text; BEGIN
 SELECT pg_get_constraintdef(oid) INTO STRICT c1 FROM pg_constraint WHERE conrelid='public.products'::regclass AND conname='products_stock_non_negative' AND convalidated AND contype='c';
 SELECT pg_get_constraintdef(oid) INTO STRICT c2 FROM pg_constraint WHERE conrelid='public.products'::regclass AND conname='products_normal_stock_required' AND convalidated AND contype='c';
 SELECT pg_get_expr(i.indpred,i.indrelid) INTO STRICT pred FROM pg_index i JOIN pg_class c ON c.oid=i.indexrelid WHERE i.indrelid='public.stock_holds'::regclass AND c.relname='stock_holds_one_live_per_order_product' AND i.indisunique AND i.indisvalid AND i.indisready AND i.indnkeyatts=2 AND pg_get_indexdef(i.indexrelid,1,true)='order_id' AND pg_get_indexdef(i.indexrelid,2,true)='product_id';
 IF NOT EXISTS (SELECT 1 FROM pg_index i JOIN pg_class c ON c.oid=i.indexrelid WHERE i.indrelid='public.product_holds'::regclass AND c.relname='product_holds_one_live_per_product' AND i.indisunique AND i.indisvalid AND i.indpred IS NOT NULL) THEN RAISE EXCEPTION 'MP3_PIECE_INDEX_MISSING'; END IF;
 CREATE TEMP TABLE mp3_probe_products(stock integer,is_unique boolean) ON COMMIT DROP;
 EXECUTE 'ALTER TABLE pg_temp.mp3_probe_products ADD CONSTRAINT probe_nonnegative '||c1;
 EXECUTE 'ALTER TABLE pg_temp.mp3_probe_products ADD CONSTRAINT probe_required '||c2;
 CREATE TEMP TABLE mp3_probe_holds(order_id bigint,product_id bigint,status text) ON COMMIT DROP;
 EXECUTE 'CREATE UNIQUE INDEX mp3_probe_live ON pg_temp.mp3_probe_holds(order_id,product_id) WHERE '||pred;
END $$;
DO $$ DECLARE err_constraint text; BEGIN
 INSERT INTO pg_temp.mp3_probe_products VALUES (5,false),(0,false),(NULL,true);
 BEGIN INSERT INTO pg_temp.mp3_probe_products VALUES (-1,false); RAISE EXCEPTION 'NEGATIVE_ACCEPTED'; EXCEPTION WHEN check_violation THEN GET STACKED DIAGNOSTICS err_constraint=CONSTRAINT_NAME; IF err_constraint<>'probe_nonnegative' THEN RAISE; END IF; END;
 BEGIN INSERT INTO pg_temp.mp3_probe_products VALUES (NULL,false); RAISE EXCEPTION 'NULL_ACCEPTED'; EXCEPTION WHEN check_violation THEN GET STACKED DIAGNOSTICS err_constraint=CONSTRAINT_NAME; IF err_constraint<>'probe_required' THEN RAISE; END IF; END;
 BEGIN INSERT INTO pg_temp.mp3_probe_products VALUES (NULL,NULL); RAISE EXCEPTION 'UNKNOWN_TYPE_ACCEPTED'; EXCEPTION WHEN check_violation THEN GET STACKED DIAGNOSTICS err_constraint=CONSTRAINT_NAME; IF err_constraint<>'probe_required' THEN RAISE; END IF; END;
 INSERT INTO pg_temp.mp3_probe_holds VALUES (1,1,'active'),(2,1,'active'),(1,2,'active');
 BEGIN INSERT INTO pg_temp.mp3_probe_holds VALUES (1,1,'active'); RAISE EXCEPTION 'DUPLICATE_ACTIVE_ACCEPTED'; EXCEPTION WHEN unique_violation THEN NULL; END;
 UPDATE pg_temp.mp3_probe_holds SET status='consumed' WHERE order_id=1 AND product_id=1;
 BEGIN INSERT INTO pg_temp.mp3_probe_holds VALUES (1,1,'active'); RAISE EXCEPTION 'ACTIVE_AFTER_CONSUMED_ACCEPTED'; EXCEPTION WHEN unique_violation THEN NULL; END;
 UPDATE pg_temp.mp3_probe_holds SET status='released' WHERE order_id=1 AND product_id=1;
 INSERT INTO pg_temp.mp3_probe_holds VALUES (1,1,'released'),(1,1,'active');
 IF (SELECT count(*) FROM pg_temp.mp3_probe_holds WHERE order_id=1 AND product_id=1 AND status='released')<>2 THEN RAISE EXCEPTION 'HISTORY_FAILED'; END IF;
 IF EXISTS (SELECT 1 FROM public.products WHERE stock<0 OR (is_unique IS NOT TRUE AND stock IS NULL)) THEN RAISE EXCEPTION 'MP3_INVALID_STOCK'; END IF;
 IF EXISTS (SELECT 1 FROM public.stock_holds WHERE status IN ('active','consumed') GROUP BY order_id,product_id HAVING count(*)>1) THEN RAISE EXCEPTION 'MP3_DUPLICATE_HOLDS'; END IF;
END $$;
-- Result is emitted inside the transaction, only after all assertions succeed.
SELECT 'MP3_STOCK_CONSTRAINTS_OK' AS resultat;
ROLLBACK;
