-- O1b : liste des bijoux dont le stock a ete touche par les ventes de test. LECTURE SEULE (un seul SELECT).
-- A lancer AVANT la purge O1b et a conserver : la purge ne remet pas le stock des bijoux normaux.
-- Bijou normal : stock_si_remise = stock actuel + unites retirees par les ventes de test (a comparer au stock physique).
-- Piece unique : elle redevient disponible automatiquement apres la purge (aucune correction de stock).
-- Aucune donnee client : uniquement des produits et des quantites.
WITH t AS (
  SELECT h.product_id, sum(h.qty)::int AS unites, 0 AS pieces
    FROM public.stock_holds h JOIN public.orders o ON o.id = h.order_id
   WHERE o.is_test AND h.status = 'consumed' GROUP BY h.product_id
  UNION ALL
  SELECT h.product_id, 0, count(*)::int
    FROM public.product_holds h JOIN public.orders o ON o.id = h.order_id
   WHERE o.is_test AND h.status = 'consumed' GROUP BY h.product_id
)
SELECT p.id                                                   AS produit_id,
       p.name                                                 AS produit,
       CASE WHEN p.is_unique THEN 'piece unique' ELSE 'normal' END AS type,
       p.active                                               AS en_ligne,
       p.stock                                                AS stock_actuel,
       sum(t.unites)                                          AS unites_retirees_test,
       CASE WHEN p.is_unique THEN NULL ELSE p.stock + sum(t.unites) END AS stock_si_remise,
       CASE WHEN p.is_unique THEN 'redevient disponible' ELSE 'a verifier' END AS apres_purge
  FROM t JOIN public.products p ON p.id = t.product_id
 GROUP BY p.id, p.name, p.is_unique, p.active, p.stock
 ORDER BY p.is_unique DESC, p.name;
