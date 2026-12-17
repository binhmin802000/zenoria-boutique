BEGIN;
SET LOCAL lock_timeout = '5s';
LOCK TABLE public.orders, public.products, public.product_holds, public.stock_holds IN ACCESS EXCLUSIVE MODE;
DO $$ BEGIN
 IF (SELECT value FROM public.site_settings WHERE key='production_mode') IS DISTINCT FROM '{"enabled":false}'::jsonb OR (SELECT value FROM public.site_settings WHERE key='payment_methods') IS DISTINCT FROM '{"stripe_enabled":false,"transfer_enabled":false}'::jsonb THEN RAISE EXCEPTION 'MP3_PAYMENTS_NOT_SUSPENDED'; END IF;
 IF EXISTS (SELECT 1 FROM public.orders WHERE status IN ('pending','pending_transfer') OR is_test IS DISTINCT FROM true) OR EXISTS (SELECT 1 FROM public.stock_holds WHERE status='active') OR EXISTS (SELECT 1 FROM public.product_holds WHERE status='active') THEN RAISE EXCEPTION 'MP3_UNSAFE_STATE'; END IF;
END $$;
DO $$ BEGIN
 IF EXISTS (SELECT 1 FROM public.products WHERE stock<0 OR (is_unique IS NOT TRUE AND stock IS NULL)) THEN RAISE EXCEPTION 'MP3_INVALID_STOCK'; END IF;
 IF EXISTS (SELECT 1 FROM public.stock_holds WHERE status IN ('active','consumed') GROUP BY order_id,product_id HAVING count(*)>1) THEN RAISE EXCEPTION 'MP3_DUPLICATE_HOLDS'; END IF;
END $$;
ALTER TABLE public.products ADD CONSTRAINT products_stock_non_negative CHECK (stock >= 0);
ALTER TABLE public.products ADD CONSTRAINT products_normal_stock_required CHECK (is_unique IS TRUE OR stock IS NOT NULL);
CREATE UNIQUE INDEX stock_holds_one_live_per_order_product ON public.stock_holds(order_id,product_id) WHERE status IN ('active','consumed');
COMMIT;
