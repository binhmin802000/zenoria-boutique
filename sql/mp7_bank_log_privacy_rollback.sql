BEGIN;
CREATE OR REPLACE FUNCTION public.site_settings_mask_iban(v jsonb) RETURNS jsonb LANGUAGE plpgsql IMMUTABLE SET search_path TO '' AS $$
declare compact text;
begin
 if v is null or jsonb_typeof(v) <> 'object' or jsonb_typeof(v -> 'iban') is distinct from 'string' then return v; end if;
 compact := regexp_replace(coalesce(v ->> 'iban', ''), '\s', '', 'g');
 if length(compact) <= 8 then return jsonb_set(v, '{iban}', to_jsonb(compact)); end if;
 return jsonb_set(v, '{iban}', to_jsonb(left(compact, 4) || ' ' || repeat(chr(8226),4) || ' ' || right(compact, 4)));
end $$;
COMMIT;
