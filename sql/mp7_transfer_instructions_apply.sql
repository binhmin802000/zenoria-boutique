BEGIN;
DO $$ BEGIN
 IF (SELECT value FROM public.site_settings WHERE key='production_mode') IS DISTINCT FROM '{"enabled":false}'::jsonb OR EXISTS (SELECT 1 FROM public.orders WHERE is_test IS DISTINCT FROM true) THEN RAISE EXCEPTION 'MP7: unsafe mode'; END IF;
END $$;
CREATE OR REPLACE FUNCTION public.customer_transfer_instructions(p_order_id bigint)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
declare v_uid uuid := auth.uid(); v_o record; v_cfg jsonb; v_ben text; v_iban text; v_bic text; v_base jsonb;
begin
 if v_uid is null then raise exception 'AUTH_REQUIRED'; end if;
 select id,status,total,created_at,transfer_due_at,is_test,payment_method into v_o from public.orders where id=p_order_id and user_id=v_uid;
 if not found then raise exception 'ORDER_NOT_FOUND'; end if;
 if v_o.status is distinct from 'pending_transfer' or v_o.payment_method is distinct from 'transfer' or v_o.is_test is null then raise exception 'ORDER_STATE'; end if;
 select value into v_cfg from public.site_settings where key=case when v_o.is_test then 'bank_transfer_test' else 'bank_transfer' end;
 v_ben:=btrim(coalesce(v_cfg->>'beneficiary',''));
 v_iban:=upper(regexp_replace(coalesce(v_cfg->>'iban',''),'\s','','g'));
 v_bic:=upper(regexp_replace(coalesce(v_cfg->>'bic',''),'\s','','g'));
 if (v_o.is_test and v_cfg is distinct from '{"beneficiary":"ZENORIA TEST","iban":"TEST-NON-UTILISABLE","bic":""}'::jsonb) or (not v_o.is_test and (v_ben='' or not public.is_valid_iban(v_iban))) then return jsonb_build_object('state','unavailable','is_test',v_o.is_test,'order_id',v_o.id,'total',v_o.total,'created_at',v_o.created_at,'due_at',v_o.transfer_due_at); end if;
 return jsonb_build_object('state','ok','is_test',v_o.is_test,'order_id',v_o.id,'total',v_o.total,'created_at',v_o.created_at,'due_at',v_o.transfer_due_at,'beneficiary',v_ben,'iban',v_iban,'bic',nullif(v_bic,''));
end $$;
COMMIT;
