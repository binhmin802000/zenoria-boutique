BEGIN;
SET LOCAL lock_timeout='5s';
LOCK TABLE public.orders, public.products, public.product_holds, public.stock_holds IN ACCESS EXCLUSIVE MODE;
DO $$ BEGIN
 IF (SELECT value FROM public.site_settings WHERE key='production_mode') IS DISTINCT FROM '{"enabled":false}'::jsonb OR (SELECT value FROM public.site_settings WHERE key='payment_methods') IS DISTINCT FROM '{"stripe_enabled":false,"transfer_enabled":false}'::jsonb THEN RAISE EXCEPTION 'MP3_PAYMENTS_NOT_SUSPENDED'; END IF;
 IF EXISTS(SELECT 1 FROM public.orders WHERE status IN ('pending','pending_transfer') OR is_test IS DISTINCT FROM true) OR EXISTS(SELECT 1 FROM public.product_holds WHERE status='active') OR EXISTS(SELECT 1 FROM public.stock_holds WHERE status='active') THEN RAISE EXCEPTION 'MP3_UNSAFE_STATE'; END IF;
END $$;
DO $$ BEGIN IF to_regnamespace('mp3_reservation_backup') IS NOT NULL THEN RAISE EXCEPTION 'MP3_2_ALREADY_INSTALLED'; END IF; END $$;
CREATE SCHEMA mp3_reservation_backup;
REVOKE ALL ON SCHEMA mp3_reservation_backup FROM PUBLIC, anon, authenticated, service_role;
CREATE TABLE mp3_reservation_backup.definitions AS SELECT oid::regprocedure::text AS signature, oid AS function_oid, pg_get_functiondef(oid) AS original, NULL::text AS installed
 FROM pg_proc WHERE oid IN ('public.hold_order_pieces_internal(bigint,timestamp with time zone)'::regprocedure,'public.hold_order_stock_internal(bigint,timestamp with time zone)'::regprocedure,'public.reserve_order_items(bigint,timestamp with time zone)'::regprocedure);
REVOKE ALL ON TABLE mp3_reservation_backup.definitions FROM PUBLIC, anon, authenticated, service_role;
CREATE OR REPLACE FUNCTION public.hold_order_pieces_internal(p_order_id bigint, p_expires_at timestamp with time zone) RETURNS integer LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $function$
declare v_status text; v_method text; r record; v_failed bigint[] := '{}'; v_count integer := 0;
begin

 select status,payment_method into v_status,v_method from public.orders where id=p_order_id for update;
 if not found then raise exception 'ORDER_NOT_FOUND'; end if;
 if v_status is null or v_status not in ('pending','pending_transfer') then raise exception 'ORDER_STATE'; end if;
 if v_method is null or (v_status='pending_transfer' and v_method<>'transfer') or (v_status='pending' and v_method<>'card') then raise exception 'ORDER_STATE'; end if;
 if (v_method='transfer' and p_expires_at is not null) or (v_method='card' and (p_expires_at is null or p_expires_at<=clock_timestamp())) then raise exception 'INVALID_EXPIRATION'; end if;
 if not exists(select 1 from public.order_items where order_id=p_order_id) then raise exception 'INVALID_ITEMS'; end if;
 perform p.id from public.products p where exists(select 1 from public.order_items oi where oi.order_id=p_order_id and oi.product_id=p.id) order by p.id for update;
 if exists(select 1 from public.order_items oi left join public.products p on p.id=oi.product_id where oi.order_id=p_order_id and (p.id is null or p.active is not true or oi.qty is null or oi.qty<=0)) then raise exception 'PRODUCT_UNAVAILABLE'; end if;
 for r in select oi.product_id,sum(oi.qty) as qty from public.order_items oi join public.products p on p.id=oi.product_id where oi.order_id=p_order_id and p.is_unique group by oi.product_id order by oi.product_id loop
 if r.qty<>1 then raise exception 'UNIQUE_QTY:%',r.product_id; end if;
 update public.product_holds set status='released',released_at=now(),release_reason='expired' where product_id=r.product_id and status='active' and expires_at is not null and expires_at<=clock_timestamp();
 if exists(select 1 from public.product_holds h where h.product_id=r.product_id and h.order_id=p_order_id and h.status in ('active','consumed')) then
 if not exists(select 1 from public.product_holds h where h.product_id=r.product_id and h.order_id=p_order_id and h.status='active' and h.expires_at is not distinct from p_expires_at) then raise exception 'RESERVATION_MISMATCH:%',r.product_id; end if;
 v_count:=v_count+1; continue; end if;
 begin insert into public.product_holds(product_id,order_id,status,expires_at) values(r.product_id,p_order_id,'active',p_expires_at); v_count:=v_count+1; exception when unique_violation then v_failed:=v_failed||r.product_id; end;
 end loop;
 if coalesce(array_length(v_failed,1),0)>0 then raise exception 'PIECE_UNAVAILABLE:%',array_to_string(v_failed,','); end if;
 return v_count;
end;
$function$;
CREATE OR REPLACE FUNCTION public.hold_order_stock_internal(p_order_id bigint, p_expires_at timestamp with time zone) RETURNS integer LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $function$
declare v_status text; v_method text; r record; v_conflicts bigint[] := '{}'; v_count integer := 0; v_held numeric; v_available numeric;
begin

 select status,payment_method into v_status,v_method from public.orders where id=p_order_id for update;
 if not found then raise exception 'ORDER_NOT_FOUND'; end if;
 if v_status is null or v_status not in ('pending','pending_transfer') then raise exception 'ORDER_STATE'; end if;
 if v_method is null or (v_status='pending_transfer' and v_method<>'transfer') or (v_status='pending' and v_method<>'card') then raise exception 'ORDER_STATE'; end if;
 if (v_method='transfer' and p_expires_at is not null) or (v_method='card' and (p_expires_at is null or p_expires_at<=clock_timestamp())) then raise exception 'INVALID_EXPIRATION'; end if;
 if not exists(select 1 from public.order_items where order_id=p_order_id) then raise exception 'INVALID_ITEMS'; end if;
 perform p.id from public.products p where exists(select 1 from public.order_items oi where oi.order_id=p_order_id and oi.product_id=p.id) order by p.id for update;
 if exists(select 1 from public.order_items oi left join public.products p on p.id=oi.product_id where oi.order_id=p_order_id and (p.id is null or p.active is not true or oi.qty is null or oi.qty<=0)) then raise exception 'PRODUCT_UNAVAILABLE'; end if;
 for r in select oi.product_id,sum(oi.qty) as qty,p.stock from public.order_items oi join public.products p on p.id=oi.product_id where oi.order_id=p_order_id and p.is_unique is not true group by oi.product_id,p.stock order by oi.product_id loop
 update public.stock_holds set status='released',released_at=now(),release_reason='expired' where product_id=r.product_id and status='active' and expires_at is not null and expires_at<=clock_timestamp();
 if exists(select 1 from public.stock_holds h where h.product_id=r.product_id and h.order_id=p_order_id and h.status in ('active','consumed')) then
 if not exists(select 1 from public.stock_holds h where h.product_id=r.product_id and h.order_id=p_order_id and h.status='active' and h.qty=r.qty and h.expires_at is not distinct from p_expires_at) then raise exception 'RESERVATION_MISMATCH:%',r.product_id; end if;
 v_count:=v_count+1; continue; end if;
 select coalesce(sum(qty),0) into v_held from public.stock_holds where product_id=r.product_id and status='active' and (expires_at is null or expires_at>clock_timestamp());
 v_available:=r.stock-v_held;
 if v_available is null or r.qty>v_available then v_conflicts:=v_conflicts||r.product_id; continue; end if;
 insert into public.stock_holds(product_id,order_id,qty,status,expires_at) values(r.product_id,p_order_id,r.qty,'active',p_expires_at); v_count:=v_count+1;
 end loop;
 if coalesce(array_length(v_conflicts,1),0)>0 then raise exception 'STOCK_UNAVAILABLE:%',array_to_string(v_conflicts,','); end if;
 return v_count;
end;
$function$;
CREATE OR REPLACE FUNCTION public.reserve_order_items(p_order_id bigint, p_expires_at timestamp with time zone) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $function$
declare v_status text; v_method text; v_pieces integer; v_stock integer;
begin

 select status,payment_method into v_status,v_method from public.orders where id=p_order_id for update;
 if not found then raise exception 'ORDER_NOT_FOUND'; end if;
 if v_status is null or v_status not in ('pending','pending_transfer') then raise exception 'ORDER_STATE'; end if;
 if v_method is null or (v_status='pending_transfer' and v_method<>'transfer') or (v_status='pending' and v_method<>'card') then raise exception 'ORDER_STATE'; end if;
 if (v_method='transfer' and p_expires_at is not null) or (v_method='card' and (p_expires_at is null or p_expires_at<=clock_timestamp())) then raise exception 'INVALID_EXPIRATION'; end if;
 if not exists(select 1 from public.order_items where order_id=p_order_id) then raise exception 'INVALID_ITEMS'; end if;
 perform p.id from public.products p where exists(select 1 from public.order_items oi where oi.order_id=p_order_id and oi.product_id=p.id) order by p.id for update;
 if exists(select 1 from public.order_items oi left join public.products p on p.id=oi.product_id where oi.order_id=p_order_id and (p.id is null or p.active is not true or oi.qty is null or oi.qty<=0)) then raise exception 'PRODUCT_UNAVAILABLE'; end if;
 v_pieces:=public.hold_order_pieces_internal(p_order_id,p_expires_at);
 v_stock:=public.hold_order_stock_internal(p_order_id,p_expires_at);
 return jsonb_build_object('pieces_held',v_pieces,'stock_held',v_stock);
end;
$function$;
UPDATE mp3_reservation_backup.definitions SET installed=pg_get_functiondef(function_oid);
COMMIT;
