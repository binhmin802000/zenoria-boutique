begin;
do $$ begin
 if not public.is_valid_iban('GB82WEST12345698765432') or public.is_valid_iban('GB83WEST12345698765432') or public.is_valid_iban('TEST-NON-UTILISABLE') or public.is_valid_iban(null) then raise exception 'IBAN_TEST_FAILED'; end if;
 if has_function_privilege('anon','public.admin_set_payment_method(text,boolean)','EXECUTE') or not has_function_privilege('authenticated','public.admin_set_payment_method(text,boolean)','EXECUTE') then raise exception 'ACL_FAILED'; end if;
end $$;
set local role authenticated;
do $$ begin
 begin perform public.admin_set_payment_method('stripe_enabled',true); raise exception 'UNEXPECTED_SUCCESS'; exception when others then if sqlerrm <> 'NOT_ALLOWED' then raise; end if; end;
end $$;
rollback;
select 'MP7_SWITCH_CORE_OK' as result;
