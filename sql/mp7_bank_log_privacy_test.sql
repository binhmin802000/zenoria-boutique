DO $$
declare v jsonb; r jsonb; m text:=repeat(chr(8226),4);
begin
 v:='{"iban":"TEST12345678901234567890","beneficiary":"EXAMPLE","bic":"EXAMPLEBIC","delay_days":1,"grace_days":0}'::jsonb;
 r:=public.site_settings_mask_iban(v);
 if r is distinct from jsonb_build_object('iban','TEST '||m||' 7890','beneficiary',m,'bic',m,'delay_days',1,'grace_days',0) then raise exception 'MASK_LONG_FAILED'; end if;
 if public.site_settings_mask_iban(r) is distinct from r then raise exception 'IDEMPOTENCE_FAILED'; end if;
 if public.site_settings_mask_iban('{"iban":"ABC"}'::jsonb)->>'iban' is distinct from m then raise exception 'SHORT_FAILED'; end if;
 if public.site_settings_mask_iban('{"iban":""}'::jsonb) is distinct from '{"iban":""}'::jsonb then raise exception 'EMPTY_FAILED'; end if;
 if public.site_settings_mask_iban('{"enabled":false}'::jsonb) is distinct from '{"enabled":false}'::jsonb then raise exception 'OTHER_FAILED'; end if;
end $$;
SELECT 'MP7_BANK_LOG_CORE_OK' AS result;
