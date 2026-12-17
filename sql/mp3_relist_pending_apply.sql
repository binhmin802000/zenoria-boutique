-- MP3-5c partie 2 : liste des bijoux a remettre en vente (signal permanent dans Produits > Bijoux).
-- Prerequis : MP3-5c partie 1 (registre order_item_relists). Lecture seule, aucune donnee modifiee.
BEGIN;
SET LOCAL lock_timeout = '5s';
DO $$ BEGIN
 IF to_regclass('public.order_item_relists') IS NULL THEN RAISE EXCEPTION 'MP3_5C_PART1_REQUIRED'; END IF;
 IF to_regprocedure('public.admin_relist_pending()') IS NOT NULL THEN RAISE EXCEPTION 'MP3_5C_PART2_ALREADY_INSTALLED'; END IF;
END $$;
CREATE FUNCTION public.admin_relist_pending()
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO '' AS $function$
DECLARE v jsonb;
BEGIN
 IF NOT coalesce(public.is_admin(), false) THEN RAISE EXCEPTION 'FORBIDDEN'; END IF;
 SELECT coalesce(jsonb_agg(jsonb_build_object('product_id', x.product_id, 'order_id', x.order_id,
          'is_unique', x.is_unique, 'remaining', x.remaining) ORDER BY x.product_id, x.order_id), '[]'::jsonb)
   INTO v
   FROM (
     SELECT h.product_id, h.order_id, true AS is_unique, 1 AS remaining
       FROM public.product_holds h JOIN public.orders o ON o.id = h.order_id
      WHERE o.status = 'refunded' AND h.status = 'consumed'
     UNION ALL
     SELECT h.product_id, h.order_id, false,
            (h.qty - coalesce((SELECT sum(l.qty) FROM public.order_item_relists l WHERE l.stock_hold_id = h.id), 0))::integer
       FROM public.stock_holds h JOIN public.orders o ON o.id = h.order_id
      WHERE o.status = 'refunded' AND h.status = 'consumed'
   ) x
  WHERE x.remaining > 0;
 RETURN v;
END
$function$;
REVOKE ALL ON FUNCTION public.admin_relist_pending() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.admin_relist_pending() TO authenticated, service_role;
COMMIT;
