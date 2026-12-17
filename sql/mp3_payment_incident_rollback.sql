-- MP3-5d : retour arriere. Refuse si un incident a deja ete enregistre (trace financiere a conserver).
BEGIN;
SET LOCAL lock_timeout = '5s';
LOCK TABLE public.orders IN SHARE ROW EXCLUSIVE MODE;
LOCK TABLE public.payment_incidents IN ACCESS EXCLUSIVE MODE;
DO $$ BEGIN IF EXISTS (SELECT 1 FROM public.payment_incidents) THEN RAISE EXCEPTION 'MP3_INCIDENT_HISTORY_PRESENT'; END IF; END $$;
DROP TRIGGER orders_incident_guard ON public.orders;
DROP FUNCTION public.mp3_orders_incident_guard();
DROP FUNCTION public.admin_payment_incidents(text);
DROP FUNCTION public.admin_resolve_incident_confirm(bigint);
DROP FUNCTION public.admin_resolve_incident_refund(bigint, date, text);
DROP FUNCTION public.admin_open_payment_incident(bigint, numeric, date, text, text);
DROP TABLE public.payment_incidents;
COMMIT;
