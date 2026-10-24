-- ZENORIA - Lot 4A-0
-- Controle apres installation de finalize_card_payment.
-- LECTURE SEULE.

select
  p.proname as fonction,
  p.prosecdef as security_definer,
  pg_get_function_arguments(p.oid) as arguments,
  pg_get_function_result(p.oid) as retour,
  p.proconfig as config
from pg_proc p
join pg_namespace n on n.oid = p.pronamespace
where n.nspname = 'public'
  and p.proname = 'finalize_card_payment';

select
  r.rolname as role_name,
  has_function_privilege(
    r.rolname,
    'public.finalize_card_payment(bigint,text,text,text,text,text,text,text,text,text,timestamp with time zone)',
    'EXECUTE'
  ) as execute_allowed
from pg_roles r
where r.rolname in ('anon', 'authenticated', 'service_role')
order by r.rolname;
