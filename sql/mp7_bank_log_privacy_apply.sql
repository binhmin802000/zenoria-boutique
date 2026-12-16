BEGIN;
CREATE OR REPLACE FUNCTION public.site_settings_mask_iban(v jsonb) RETURNS jsonb LANGUAGE plpgsql IMMUTABLE SET search_path TO '' AS $$
declare compact text; k text; mask text := repeat(chr(8226),4);
begin
 if v is null or jsonb_typeof(v) <> 'object' then return v; end if;
 if v ? 'iban' and v->'iban' <> 'null'::jsonb then
  compact := regexp_replace(coalesce(v->>'iban',''), '\s','','g');
  if compact = '' then v := jsonb_set(v,'{iban}',to_jsonb(''::text));
  elsif compact = mask then v := jsonb_set(v,'{iban}',to_jsonb(mask));
  elsif length(compact)<=8 or jsonb_typeof(v->'iban') <> 'string' then v := jsonb_set(v,'{iban}',to_jsonb(mask));
  else v := jsonb_set(v,'{iban}',to_jsonb(left(compact,4)||' '||mask||' '||right(compact,4))); end if;
 end if;
 foreach k in array array['beneficiary','bic'] loop
  if v ? k and v->k <> 'null'::jsonb and v->>k <> '' then v := jsonb_set(v,array[k],to_jsonb(mask)); end if;
 end loop;
 return v;
end $$;
COMMIT;
