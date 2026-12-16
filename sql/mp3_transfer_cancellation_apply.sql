BEGIN;
SET LOCAL lock_timeout='5s';
LOCK TABLE public.orders, public.products, public.product_holds, public.stock_holds IN ACCESS EXCLUSIVE MODE;
DO $$ BEGIN
 IF (SELECT value->'enabled' FROM public.site_settings WHERE key='production_mode') IS DISTINCT FROM 'false'::jsonb OR (SELECT value->'transfer_enabled' FROM public.site_settings WHERE key='payment_methods') IS DISTINCT FROM 'false'::jsonb OR (SELECT value->'stripe_enabled' FROM public.site_settings WHERE key='payment_methods') IS DISTINCT FROM 'false'::jsonb THEN RAISE EXCEPTION 'MP3_PAYMENTS_NOT_SUSPENDED'; END IF;
 IF EXISTS(SELECT 1 FROM public.orders WHERE is_test IS DISTINCT FROM true OR status IN ('pending','pending_transfer')) OR EXISTS(SELECT 1 FROM public.stock_holds WHERE status='active') OR EXISTS(SELECT 1 FROM public.product_holds WHERE status='active') THEN RAISE EXCEPTION 'MP3_UNSAFE_STATE'; END IF;
END $$;
CREATE SCHEMA mp3_cancel_backup;
REVOKE ALL ON SCHEMA mp3_cancel_backup FROM PUBLIC,anon,authenticated,service_role;
CREATE TABLE mp3_cancel_backup.definitions AS SELECT oid::regprocedure::text AS signature,oid AS function_oid,pg_get_functiondef(oid) AS original,NULL::text AS installed,proacl AS acl,proowner AS owner_id FROM pg_proc WHERE oid IN ('public.admin_cancel_order(bigint,text)'::regprocedure,'public.admin_cancel_transfer_order(bigint,text,text)'::regprocedure,'public.admin_extend_transfer(bigint,integer,text)'::regprocedure,'public.auto_cancel_overdue_transfers()'::regprocedure,'public.customer_cancel_transfer_order(bigint,text)'::regprocedure,'public.release_order_items(bigint,text)'::regprocedure,'public.release_order_pieces(bigint,text)'::regprocedure,'public.release_order_stock(bigint,text)'::regprocedure);
REVOKE ALL ON mp3_cancel_backup.definitions FROM PUBLIC,anon,authenticated,service_role;
CREATE FUNCTION public.mp3_transfer_cancel_at(p_due timestamptz,p_grace integer) RETURNS timestamptz LANGUAGE sql STABLE STRICT SET search_path='' AS $$
 SELECT (((p_due AT TIME ZONE 'Europe/Paris') + make_interval(days=>p_grace)) AT TIME ZONE 'Europe/Paris');
$$;
REVOKE ALL ON FUNCTION public.mp3_transfer_cancel_at(timestamptz,integer) FROM PUBLIC,anon,authenticated,service_role;
DO $$ BEGIN
 IF NOT EXISTS(SELECT 1 FROM mp3_cancel_backup.definitions WHERE signature LIKE '%auto_cancel_overdue_transfers%' AND position('o.transfer_due_at + make_interval(days => v_grace) < now()' in original)>0 AND position('where id = r.id and status = ''pending_transfer'';' in original)>0) THEN RAISE EXCEPTION 'MP3_SOURCE_CHANGED:auto_cancel'; END IF;
 IF NOT EXISTS(SELECT 1 FROM mp3_cancel_backup.definitions WHERE signature LIKE '%auto_cancel_overdue_transfers%' AND has_function_privilege(owner_id,'public.mp3_transfer_cancel_at(timestamptz,integer)'::regprocedure,'EXECUTE')) THEN RAISE EXCEPTION 'MP3_HELPER_OWNER_MISMATCH'; END IF;
END $$;
DO $patch$ DECLARE r record; d text; old text; new text; BEGIN
 FOR r IN SELECT * FROM mp3_cancel_backup.definitions WHERE signature NOT LIKE '%auto_cancel_overdue_transfers%' LOOP
 d:=r.original;
 IF r.signature LIKE '%admin_extend_transfer%' THEN
 old:='select id, status, transfer_due_at into v_o'; new:='select id, status, transfer_due_at, payment_method into v_o';
 IF (length(d)-length(replace(d,old,'')))/length(old)<>1 THEN RAISE EXCEPTION 'MP3_SOURCE_CHANGED:%',r.signature; END IF;
 d:=replace(d,old,new);
 old:='if v_o.status <> ''pending_transfer'' then'; new:='if v_o.status IS DISTINCT FROM ''pending_transfer'' OR v_o.payment_method IS DISTINCT FROM ''transfer'' then';
 ELSIF r.signature LIKE '%cancel%order%' THEN
 old:='if v_status <> ''pending_transfer'' then'; new:='if v_status IS DISTINCT FROM ''pending_transfer'' OR NOT EXISTS (SELECT 1 FROM public.orders WHERE id=p_order_id AND payment_method=''transfer'') then';
 IF (length(d)-length(replace(d,old,'')))/length(old)<>1 THEN RAISE EXCEPTION 'MP3_SOURCE_CHANGED:%',r.signature; END IF;
 d:=replace(d,old,new);
 IF r.signature LIKE '%customer_cancel%' THEN
 old:='v_released := public.release_order_pieces(p_order_id, ''customer_cancelled''); perform public.release_order_stock(p_order_id, ''customer_cancelled'');';
 new:='v_released := (public.release_order_items(p_order_id, ''customer_cancelled'')->>''pieces_released'')::integer;';
 ELSE
 old:='v_released := public.release_order_pieces(p_order_id, ''admin_cancelled''); perform public.release_order_stock(p_order_id, ''admin_cancelled'');';
 new:='v_released := (public.release_order_items(p_order_id, ''admin_cancelled'')->>''pieces_released'')::integer;';
 END IF;
 ELSE
 old:='begin'; new:='begin' || chr(10) || ' perform id from public.orders where id=p_order_id for update;' || chr(10) || ' perform p.id from public.products p where exists(select 1 from public.order_items oi where oi.order_id=p_order_id and oi.product_id=p.id) order by p.id for update;';
 END IF;
 IF (length(d)-length(replace(d,old,'')))/length(old)<>1 THEN RAISE EXCEPTION 'MP3_SOURCE_CHANGED:%',r.signature; END IF;
 EXECUTE replace(d,old,new);
 END LOOP;
END $patch$;
CREATE OR REPLACE FUNCTION public.auto_cancel_overdue_transfers() RETURNS integer LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $function$
DECLARE r record; v_o record; v_n integer:=0; v_grace integer;
BEGIN
 v_grace:=public.transfer_grace_days();
 FOR r IN SELECT id FROM public.orders WHERE status='pending_transfer' AND payment_method='transfer' AND public.mp3_transfer_cancel_at(transfer_due_at,v_grace)<clock_timestamp() ORDER BY id LOOP
 BEGIN
 SELECT status,payment_method,transfer_due_at INTO v_o FROM public.orders WHERE id=r.id FOR UPDATE SKIP LOCKED;
 IF NOT FOUND THEN CONTINUE; END IF;
 v_grace:=public.transfer_grace_days();
 IF v_o.status IS DISTINCT FROM 'pending_transfer' OR v_o.payment_method IS DISTINCT FROM 'transfer' OR v_o.transfer_due_at IS NULL OR public.mp3_transfer_cancel_at(v_o.transfer_due_at,v_grace)>=clock_timestamp() THEN CONTINUE; END IF;
 UPDATE public.orders SET status='cancelled',cancelled_by='system',cancelled_at=clock_timestamp() WHERE id=r.id;
 PERFORM public.release_order_items(r.id,'expired');
 INSERT INTO public.order_status_history(order_id,status,note,actor_email,customer_visible) VALUES(r.id,'cancelled','Annulée automatiquement : virement non reçu dans le délai. Votre bijou a été remis en vente.',NULL,true);
 v_n:=v_n+1;
 EXCEPTION WHEN others THEN RAISE WARNING 'auto_cancel_overdue_transfers : commande % non annulee : %',r.id,SQLERRM;
 END;
 END LOOP;
 RETURN v_n;
END;
$function$;
UPDATE mp3_cancel_backup.definitions SET installed=pg_get_functiondef(function_oid);
DO $$ BEGIN
 IF EXISTS(SELECT 1 FROM mp3_cancel_backup.definitions b JOIN pg_proc p ON p.oid=b.function_oid WHERE p.proacl IS DISTINCT FROM b.acl OR p.proowner IS DISTINCT FROM b.owner_id) THEN RAISE EXCEPTION 'MP3_ACL_CHANGED'; END IF;
END $$;
COMMIT;
