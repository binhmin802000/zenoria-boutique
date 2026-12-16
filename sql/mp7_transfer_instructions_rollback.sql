BEGIN;
DO $$ BEGIN
 IF (SELECT value FROM public.site_settings WHERE key='production_mode') IS DISTINCT FROM '{"enabled":false}'::jsonb OR EXISTS (SELECT 1 FROM public.orders WHERE is_test IS DISTINCT FROM true) THEN RAISE EXCEPTION 'MP7: unsafe mode'; END IF;
END $$;
-- Restore only while checkout is closed and before new UI is deployed.
CREATE OR REPLACE FUNCTION public.customer_transfer_instructions(p_order_id bigint)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
declare v_uid uuid := auth.uid(); v_o record; v_cfg jsonb; v_ben text; v_iban text; v_bic text;
begin
 if v_uid is null then raise exception 'AUTH_REQUIRED'; end if;
 select id,status,total,created_at,transfer_due_at into v_o from public.orders where id=p_order_id and user_id=v_uid;
 if not found then raise exception 'ORDER_NOT_FOUND'; end if;
 if v_o.status <> 'pending_transfer' then raise exception 'ORDER_STATE'; end if;
 select value into v_cfg from public.site_settings where key='bank_transfer';
 v_ben:=btrim(coalesce(v_cfg->>'beneficiary',''));
 v_iban:=upper(regexp_replace(coalesce(v_cfg->>'iban',''),'\s','','g'));
 v_bic:=upper(regexp_replace(coalesce(v_cfg->>'bic',''),'\s','','g'));
 if v_ben='' or v_iban='' then return jsonb_build_object('state','unavailable','order_id',v_o.id,'total',v_o.total,'created_at',v_o.created_at,'due_at',v_o.transfer_due_at); end if;
 return jsonb_build_object('state','ok','order_id',v_o.id,'total',v_o.total,'created_at',v_o.created_at,'due_at',v_o.transfer_due_at,'beneficiary',v_ben,'iban',v_iban,'bic',nullif(v_bic,''));
end $$;
COMMIT;
