BEGIN;
SET LOCAL lock_timeout = '5s';
LOCK TABLE public.orders, public.invoices, public.invoice_counters IN ACCESS EXCLUSIVE MODE;
DO $$ BEGIN
 IF (SELECT value FROM public.site_settings WHERE key='production_mode') IS DISTINCT FROM '{"enabled":false}'::jsonb THEN RAISE EXCEPTION 'MP8_MODE_NOT_OFF'; END IF;
 IF (SELECT value FROM public.site_settings WHERE key='payment_methods') IS DISTINCT FROM '{"stripe_enabled":false,"transfer_enabled":false}'::jsonb THEN RAISE EXCEPTION 'MP8_PAYMENTS_NOT_SUSPENDED'; END IF;
 IF EXISTS (SELECT 1 FROM public.orders WHERE is_test IS DISTINCT FROM true OR status IN ('pending','pending_transfer')) OR EXISTS (SELECT 1 FROM public.invoices WHERE is_test IS DISTINCT FROM true) THEN RAISE EXCEPTION 'MP8_UNSAFE_DATA'; END IF;
END $$;
DO $$ BEGIN
 IF EXISTS (SELECT 1 FROM public.invoices i LEFT JOIN public.invoice_counters c USING(year) WHERE c.year IS NULL OR c.last_seq<i.seq OR i.seq<1 OR i.number NOT LIKE 'FA-%') OR EXISTS (SELECT 1 FROM public.invoice_counters WHERE last_seq<0) THEN RAISE EXCEPTION 'MP8_INVALID_HISTORY'; END IF;
END $$;
ALTER TABLE public.invoice_counters ADD COLUMN is_test boolean;
UPDATE public.invoice_counters SET is_test=true;
ALTER TABLE public.invoice_counters ALTER COLUMN is_test SET NOT NULL;
ALTER TABLE public.invoice_counters DROP CONSTRAINT invoice_counters_pkey;
ALTER TABLE public.invoice_counters ADD CONSTRAINT invoice_counters_pkey PRIMARY KEY(year,is_test);
INSERT INTO public.invoice_counters(year,is_test,last_seq) SELECT year,false,0 FROM public.invoice_counters WHERE is_test;
ALTER TABLE public.invoices ADD CONSTRAINT invoices_year_test_seq_key UNIQUE(year,is_test,seq);
CREATE OR REPLACE FUNCTION public.issue_invoice_for_order(p_order_id bigint)
RETURNS public.invoices LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $function$
declare
 v_order public.orders%rowtype;
 v_billing jsonb;
 v_enabled boolean;
 v_rate numeric;
 v_year int;
 v_seq int;
 v_ttc numeric;
 v_vat numeric;
 v_ht numeric;
 v_inv public.invoices;
 v_admin boolean;
 v_confirmed_at timestamptz;
 v_issued_at timestamptz;
begin
 if auth.uid() is null then raise exception 'NOT_AUTHENTICATED'; end if;
 v_admin := coalesce(public.is_admin(), false);
 select * into v_order from public.orders where id = p_order_id;
 if not found then raise exception 'ORDER_NOT_FOUND'; end if;
 if not v_admin and v_order.user_id is distinct from auth.uid() then raise exception 'NOT_ALLOWED'; end if;
 select * into v_order from public.orders where id = p_order_id for update;
 if not found then raise exception 'ORDER_NOT_FOUND'; end if;
 if not v_admin and v_order.user_id is distinct from auth.uid() then raise exception 'NOT_ALLOWED'; end if;
 select * into v_inv from public.invoices where order_id = p_order_id;
 if found then return v_inv; end if;
 if v_order.status is null or v_order.status not in ('paid', 'shipped', 'delivered') then raise exception 'ORDER_NOT_INVOICEABLE'; end if;
 if v_order.is_test is null then raise exception 'ORDER_TEST_MODE_UNDEFINED'; end if;
 v_issued_at := clock_timestamp();
 v_confirmed_at := null;
 if v_order.status = 'delivered' then
 select max(h.changed_at) into v_confirmed_at from public.order_status_history h
 where h.order_id = p_order_id and h.status = 'delivered' and h.changed_at <= v_issued_at;
 end if;
 select value into v_billing from public.site_settings where key = 'billing';
 v_enabled := coalesce((v_billing ->> 'vat_enabled')::boolean, false);
 v_rate := case when v_enabled then coalesce((v_billing ->> 'vat_rate')::numeric, 20) else null end;
 v_ttc := coalesce(v_order.total, 0);
 if v_enabled and v_rate > 0 then v_vat := round(v_ttc - v_ttc / (1 + v_rate / 100), 2); else v_vat := 0; end if;
 v_ht := round(v_ttc - v_vat, 2);
 v_year := extract(year from v_issued_at at time zone 'Europe/Paris')::int;
 if not v_order.is_test and exists (select 1 from public.invoices where year=v_year and is_test and number like 'FA-%') then raise exception 'LEGACY_TEST_INVOICES_PRESENT'; end if;
 insert into public.invoice_counters as c (year,is_test,last_seq) values (v_year,v_order.is_test,1)
 on conflict (year,is_test) do update set last_seq=c.last_seq+1 returning last_seq into v_seq;
 insert into public.invoices (
 order_id, number, year, seq, issued_at, vat_applicable, vat_rate,
 subtotal_ht, vat_amount, shipping, discount, total_ttc,
 seller_name, seller_address, seller_siret, seller_vat_number,
 customer_name, customer_address_line1, customer_address_line2,
 customer_postal_code, customer_city, customer_country, is_test,
 delivery_carrier, delivery_tracking_number, delivery_shipped_at, delivery_confirmed_at,
 payment_method, paid_at)
 values (p_order_id,
 (case when v_order.is_test then 'TEST-FA-' else 'FA-' end) || v_year || '-' || to_char(v_issued_at at time zone 'Europe/Paris', 'MM') || '-' || lpad(v_seq::text, greatest(5,length(v_seq::text)), '0'),
 v_year, v_seq, v_issued_at, v_enabled, v_rate, v_ht, v_vat,
 coalesce(v_order.shipping, 0), coalesce(v_order.discount, 0), v_ttc,
 nullif(v_billing ->> 'seller_name', ''), nullif(v_billing ->> 'seller_address', ''),
 nullif(v_billing ->> 'seller_siret', ''), nullif(v_billing ->> 'seller_vat_number', ''),
 v_order.shipping_full_name, v_order.shipping_address_line1, v_order.shipping_address_line2,
 v_order.shipping_postal_code, v_order.shipping_city, v_order.shipping_country,
 v_order.is_test, nullif(v_order.carrier, ''), nullif(v_order.tracking_number, ''),
 case when v_order.shipped_at <= v_issued_at then v_order.shipped_at else null end,
 v_confirmed_at, v_order.payment_method, v_order.paid_at)
 returning * into v_inv;
 return v_inv;
end;
$function$;
COMMIT;
