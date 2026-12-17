BEGIN;
SET LOCAL lock_timeout = '5s';
LOCK TABLE public.orders, public.products, public.product_holds, public.stock_holds IN ACCESS EXCLUSIVE MODE;
DO $$ BEGIN
 IF (SELECT value FROM public.site_settings WHERE key='production_mode') IS DISTINCT FROM '{"enabled":false}'::jsonb OR (SELECT value FROM public.site_settings WHERE key='payment_methods') IS DISTINCT FROM '{"stripe_enabled":false,"transfer_enabled":false}'::jsonb THEN RAISE EXCEPTION 'MP3_PAYMENTS_NOT_SUSPENDED'; END IF;
 IF EXISTS (SELECT 1 FROM public.orders WHERE status IN ('pending','pending_transfer') OR is_test IS DISTINCT FROM true) OR EXISTS (SELECT 1 FROM public.stock_holds WHERE status='active') OR EXISTS (SELECT 1 FROM public.product_holds WHERE status='active') THEN RAISE EXCEPTION 'MP3_UNSAFE_STATE'; END IF;
END $$;
-- Only use before deployment of dependent MP3 lots, or after their rollback.
DROP INDEX public.stock_holds_one_live_per_order_product;
ALTER TABLE public.products DROP CONSTRAINT products_normal_stock_required;
ALTER TABLE public.products DROP CONSTRAINT products_stock_non_negative;
COMMIT;
