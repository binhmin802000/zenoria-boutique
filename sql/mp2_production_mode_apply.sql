BEGIN;
-- MP2: install once, fail closed; no existing order is changed.
DO $$ BEGIN
 IF EXISTS (SELECT 1 FROM public.orders WHERE is_test IS DISTINCT FROM true) THEN RAISE EXCEPTION 'MP2: non-test orders exist'; END IF;
 IF EXISTS (SELECT 1 FROM public.site_settings WHERE key='production_mode') THEN RAISE EXCEPTION 'MP2: setting already exists'; END IF;
END $$;
ALTER TABLE public.site_settings ADD CONSTRAINT site_settings_production_mode_valid CHECK (key <> 'production_mode' OR (value IS NOT NULL AND jsonb_typeof(value)='object' AND jsonb_typeof(value->'enabled') IS NOT DISTINCT FROM 'boolean' AND (value-'enabled')='{}'::jsonb));
CREATE FUNCTION public.mp2_orders_is_test_immutable() RETURNS trigger LANGUAGE plpgsql SET search_path TO '' AS $$
BEGIN
 IF NEW.is_test IS DISTINCT FROM OLD.is_test THEN RAISE EXCEPTION 'IS_TEST_IMMUTABLE' USING ERRCODE='23514'; END IF;
 RETURN NEW;
END $$;
CREATE TRIGGER mp2_orders_is_test_immutable BEFORE UPDATE ON public.orders FOR EACH ROW EXECUTE FUNCTION public.mp2_orders_is_test_immutable();
INSERT INTO public.site_settings(key,value) VALUES ('production_mode','{"enabled":false}'::jsonb);
COMMIT;
SELECT key,value FROM public.site_settings WHERE key='production_mode';
