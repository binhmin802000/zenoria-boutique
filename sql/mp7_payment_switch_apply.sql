begin;
create function public.is_valid_iban(p_iban text) returns boolean language plpgsql immutable set search_path to '' as $$
declare s text; r integer:=0; c text; i integer;
begin
 s:=upper(regexp_replace(coalesce(p_iban,''),'\s','','g'));
 if s !~ '^[A-Z]{2}[0-9]{2}[A-Z0-9]{11,30}$' then return false; end if;
 s:=substr(s,5)||left(s,4);
 for i in 1..length(s) loop
 c:=substr(s,i,1);
 if c ~ '^[0-9]$' then r:=(r*10+c::integer)%97; else r:=(r*100+ascii(c)-55)%97; end if;
 end loop;
 return r=1;
end $$;
create function public.admin_set_payment_method(p_field text,p_enabled boolean) returns jsonb language plpgsql security definer set search_path to '' as $$
declare v jsonb; m jsonb; b jsonb;
begin
 if auth.uid() is null or not coalesce(public.is_admin(),false) then raise exception 'NOT_ALLOWED'; end if;
 if p_field is null or p_field not in ('stripe_enabled','transfer_enabled') or p_enabled is null then raise exception 'INVALID_PAYMENT_SWITCH'; end if;
 select value into v from public.site_settings where key='payment_methods' for update;
 if not found or jsonb_typeof(v->'stripe_enabled') is distinct from 'boolean' or jsonb_typeof(v->'transfer_enabled') is distinct from 'boolean' then raise exception 'PAYMENT_CONFIG_INVALID'; end if;
 if p_enabled then
 select value into m from public.site_settings where key='production_mode' for share;
 if m is distinct from '{"enabled":false}'::jsonb and m is distinct from '{"enabled":true}'::jsonb then raise exception 'MODE_UNAVAILABLE'; end if;
 if p_field='transfer_enabled' then
 select value into b from public.site_settings where key='bank_transfer' for share;
 if b is null or jsonb_typeof(b->'delay_days') is distinct from 'number' then raise exception 'TRANSFER_NOT_READY'; end if;
 if m->>'enabled'='true' then
 if btrim(coalesce(b->>'beneficiary',''))='' or not public.is_valid_iban(b->>'iban') then raise exception 'TRANSFER_NOT_READY'; end if;
 else
 select value into b from public.site_settings where key='bank_transfer_test' for share;
 if b is distinct from '{"beneficiary":"ZENORIA TEST","iban":"TEST-NON-UTILISABLE","bic":""}'::jsonb then raise exception 'TRANSFER_NOT_READY'; end if;
 end if;
 end if;
 end if;
 v:=jsonb_set(v,array[p_field],to_jsonb(p_enabled),false);
 update public.site_settings set value=v where key='payment_methods';
 return v;
end $$;
revoke all on function public.admin_set_payment_method(text,boolean) from public,anon;
grant execute on function public.admin_set_payment_method(text,boolean) to authenticated;
commit;
