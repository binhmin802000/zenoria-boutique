-- Zenoria E1c-2d : commande gelee longtemps par un incident ouvert (donnees fictives). Chaque scenario est ANNULE (ROLLBACK).
-- Point 1 : la reservation d'une commande gelee n'expire-t-elle jamais (bijou jamais remis en vente a tort) ?
-- Point 2 : effet des passages repetes de l'annulation automatique sur une commande gelee (avertissements, effets de bord).
-- Le vieillissement est simule en antidatant de 60 jours la commande, son echeance et ses reservations.
\set ON_ERROR_STOP 1
\encoding UTF8
\pset tuples_only on
\pset format unaligned
SET client_min_messages = warning;

CREATE FUNCTION pg_temp.qui(p_email text) RETURNS void LANGUAGE plpgsql AS $$
DECLARE v uuid; BEGIN SELECT id INTO v FROM auth.users WHERE email = p_email;
 PERFORM set_config('request.jwt.claims', json_build_object('sub', v, 'email', p_email, 'role', 'authenticated')::text, true); END $$;
CREATE FUNCTION pg_temp.err(p_sql text) RETURNS text LANGUAGE plpgsql AS $$
BEGIN EXECUTE p_sql; RETURN 'AUCUNE_ERREUR'; EXCEPTION WHEN OTHERS THEN RETURN split_part(SQLERRM, ':', 1); END $$;
CREATE FUNCTION pg_temp.v(p_id text, p_lib text, p_obt text, p_att text) RETURNS text LANGUAGE sql AS $$
 SELECT CASE WHEN p_obt IS NOT DISTINCT FROM p_att THEN 'OK  ' ELSE 'KO  ' END || p_id || ' ' || p_lib || ' : ' || coalesce(p_obt, 'NULL')
   || CASE WHEN p_obt IS DISTINCT FROM p_att THEN '  (attendu : ' || coalesce(p_att, 'NULL') || ')' ELSE '' END $$;
CREATE FUNCTION pg_temp.info(p_id text, p_lib text, p_val text) RETURNS text LANGUAGE sql AS $$ SELECT 'INFO ' || p_id || ' ' || p_lib || ' : ' || coalesce(p_val, 'NULL') $$;
CREATE FUNCTION pg_temp.j() RETURNS date LANGUAGE sql AS $$ SELECT (now() AT TIME ZONE 'Europe/Paris')::date $$;
CREATE FUNCTION pg_temp.vieillir(o bigint) RETURNS void LANGUAGE sql AS $$
 UPDATE public.orders SET created_at = created_at - interval '60 days', transfer_due_at = now() - interval '57 days' WHERE id = o;
 UPDATE public.product_holds SET created_at = created_at - interval '60 days' WHERE order_id = o;
 UPDATE public.stock_holds SET created_at = created_at - interval '60 days' WHERE order_id = o $$;
CREATE FUNCTION pg_temp.paiements(p_on boolean) RETURNS void LANGUAGE sql AS $$
 UPDATE public.site_settings SET value = jsonb_build_object('stripe_enabled', false, 'transfer_enabled', p_on) WHERE key = 'payment_methods' $$;
CREATE FUNCTION pg_temp.commander_virement(p_email text, p_slug text) RETURNS text LANGUAGE plpgsql AS $$
DECLARE v_uid uuid; v_p record; v_ship numeric; BEGIN
 SELECT id INTO v_uid FROM auth.users WHERE email = p_email; PERFORM pg_temp.qui(p_email);
 SELECT id, price INTO v_p FROM public.products WHERE slug = p_slug;
 v_ship := CASE WHEN v_p.price >= 100 THEN 0 ELSE 6.90 END;
 PERFORM pg_temp.paiements(true);
 BEGIN
  PERFORM public.create_transfer_order(v_uid, p_email, jsonb_build_array(jsonb_build_object('product_id', v_p.id, 'qty', 1, 'unit_price', v_p.price)),
    v_p.price, 0, v_ship, v_p.price + v_ship, NULL, 'Cliente Fictive', '3 rue Fictive', NULL, '13001', 'Marseille', NULL, true);
  PERFORM pg_temp.paiements(false); RETURN 'AUCUNE_ERREUR';
 EXCEPTION WHEN OTHERS THEN PERFORM pg_temp.paiements(false); RETURN split_part(SQLERRM, ':', 1); END;
END $$;
-- Reservation par carte (chemin du paiement Stripe : reserve_order_pieces, 31 min) pour une commande carte fictive
CREATE FUNCTION pg_temp.reserver_carte(p_email text, p_slug text) RETURNS text LANGUAGE plpgsql AS $$
DECLARE v_o bigint; v_p record; BEGIN
 SELECT id, name, price INTO v_p FROM public.products WHERE slug = p_slug;
 INSERT INTO public.orders (user_id, status, subtotal, discount, shipping, total, payment_method, is_test)
 VALUES ((SELECT id FROM auth.users WHERE email = p_email), 'pending', v_p.price, 0, 0, v_p.price, 'card', true) RETURNING id INTO v_o;
 INSERT INTO public.order_items (order_id, product_id, product_name, product_price, qty) VALUES (v_o, v_p.id, v_p.name, v_p.price, 1);
 RETURN pg_temp.err(format('SELECT public.reserve_order_pieces(%s, now() + interval ''31 minutes'')', v_o));
END $$;


\echo '===== GEL-1 et GEL-3 : bague unique (commande 3) et bracelet (commande 1) geles 60 jours par un incident ouvert'
BEGIN;
INSERT INTO auth.users (id, email) VALUES ('00000000-0000-4000-8000-00000000c003', 'cliente3@recette.invalid');
SELECT pg_temp.qui('admin@recette.invalid');
SELECT pg_temp.vieillir(1), pg_temp.vieillir(3);
UPDATE public.orders SET transfer_due_at = now() - interval '57 days' WHERE id = 2;  -- commande 2 echue, SANS incident (temoin)
SELECT (public.admin_open_payment_incident(3, 120.00, pg_temp.j(), 'stock_unavailable', NULL) ->> 'incident_id') AS i3 \gset
SELECT (public.admin_open_payment_incident(1, 51.90, pg_temp.j(), 'stock_unavailable', NULL) ->> 'incident_id') AS i1 \gset
SELECT (SELECT count(*) FROM public.order_status_history WHERE order_id IN (1, 3)) AS hist_avant \gset
SELECT pg_temp.info('GEL-1a', 'reservation de la bague (expiration, anciennete)', (SELECT status || ' expires_at=' || coalesce(expires_at::text, 'vide') || ' age=' || date_part('day', now() - created_at) || ' j' FROM public.product_holds WHERE order_id = 3));
\echo '-- 24 passages successifs de l annulation automatique (equivalent d une journee a raison d un passage par heure)'
SELECT sum(n) AS annulees, count(*) AS passages FROM (SELECT public.auto_cancel_overdue_transfers() AS n FROM generate_series(1, 24)) s \gset
SELECT pg_temp.v('GEL-3a', '24 passages : commandes annulees au total (seulement la commande temoin 2)', :'annulees'::text, '1');
SELECT pg_temp.v('GEL-3b', 'commande temoin 2 annulee normalement par le systeme', (SELECT status || '/' || cancelled_by FROM public.orders WHERE id = 2), 'cancelled/system');
SELECT pg_temp.v('GEL-3c', 'commandes gelees 1 et 3 toujours en attente', (SELECT string_agg(id || '=' || status, ' ' ORDER BY id) FROM public.orders WHERE id IN (1, 3)), '1=pending_transfer 3=pending_transfer');
SELECT pg_temp.v('GEL-3d', 'aucune ligne d historique ajoutee aux commandes gelees', (SELECT count(*) FROM public.order_status_history WHERE order_id IN (1, 3))::text, :'hist_avant');
SELECT pg_temp.v('GEL-1b', 'reservation de la bague toujours active apres 60 jours et 24 passages', (SELECT string_agg(status, ' ') FROM public.product_holds WHERE order_id = 3), 'active');
SELECT pg_temp.v('GEL-1c', 'reservation du bracelet toujours active', (SELECT string_agg(status, ' ') FROM public.stock_holds WHERE order_id = 1), 'active');
SELECT pg_temp.v('GEL-1d', 'boutique : la bague apparait reservee (pas en vente)', (SELECT state FROM public.public_piece_states() s JOIN public.products p ON p.id = s.product_id WHERE p.slug = 'recette-bague-unique'), 'reserved');
SELECT pg_temp.v('GEL-1e', 'autre cliente, commande par virement de la bague', pg_temp.commander_virement('cliente3@recette.invalid', 'recette-bague-unique'), 'PIECE_UNAVAILABLE');
SELECT pg_temp.v('GEL-1f', 'autre cliente, reservation par carte de la bague (nettoyage des reservations expirees compris)', pg_temp.reserver_carte('cliente3@recette.invalid', 'recette-bague-unique'), 'PIECE_UNAVAILABLE');
SELECT pg_temp.v('GEL-1g', 'cron Vercel : la commande gelee n est pas visee (statut pending + carte uniquement)', (SELECT count(*)::text FROM public.orders WHERE id IN (1, 3) AND status = 'pending'), '0');
SELECT pg_temp.v('GEL-1h', 'reservation de la bague intacte apres ces tentatives', (SELECT count(*) FILTER (WHERE order_id = 3 AND status = 'active') || ' active(s) pour la commande 3, ' || count(*) FILTER (WHERE order_id <> 3 AND status = 'active') || ' pour une autre' FROM public.product_holds h JOIN public.products p ON p.id = h.product_id WHERE p.slug = 'recette-bague-unique'), '1 active(s) pour la commande 3, 0 pour une autre');
SELECT pg_temp.qui('admin@recette.invalid');
SELECT pg_temp.v('GEL-1i', 'encaissement apres 60 jours de gel', pg_temp.err(format('SELECT public.admin_resolve_incident_confirm(%s)', :i3)), 'AUCUNE_ERREUR');
SELECT pg_temp.v('GEL-1j', 'bague vendue a la bonne cliente, 1 facture', (SELECT o.status || ' ' || (SELECT string_agg(status, ' ') FROM public.product_holds WHERE order_id = 3) || ' factures=' || (SELECT count(*) FROM public.invoices WHERE order_id = 3) FROM public.orders o WHERE id = 3), 'paid consumed factures=1');
SELECT pg_temp.v('GEL-1k', 'boutique : la bague apparait vendue', (SELECT state FROM public.public_piece_states() s JOIN public.products p ON p.id = s.product_id WHERE p.slug = 'recette-bague-unique'), 'sold');
ROLLBACK;

\echo '===== GEL-2 : dernier bracelet en stock gele par un incident (commande 1), puis remboursement'
BEGIN;
INSERT INTO auth.users (id, email) VALUES ('00000000-0000-4000-8000-00000000c003', 'cliente3@recette.invalid');
SELECT pg_temp.qui('admin@recette.invalid');
UPDATE public.products SET stock = 1 WHERE slug = 'recette-bracelet-stock';   -- le seul exemplaire restant est celui reserve par la commande 1
SELECT pg_temp.vieillir(1);
SELECT (public.admin_open_payment_incident(1, 51.90, pg_temp.j(), 'stock_unavailable', NULL) ->> 'incident_id') AS i1 \gset
SELECT count(*) AS n FROM (SELECT public.auto_cancel_overdue_transfers() FROM generate_series(1, 24)) s \gset
SELECT pg_temp.v('GEL-2a', 'boutique : bracelet indisponible (stock 1, reserve 1)', (SELECT s.stock || '/' || s.reserved || '/' || s.available FROM public.public_stock_states() s JOIN public.products p ON p.id = s.product_id WHERE p.slug = 'recette-bracelet-stock'), '1/1/0');
SELECT pg_temp.v('GEL-2b', 'autre cliente, commande par virement du bracelet', pg_temp.commander_virement('cliente3@recette.invalid', 'recette-bracelet-stock'), 'STOCK_UNAVAILABLE');
SELECT pg_temp.qui('admin@recette.invalid');
SELECT pg_temp.v('GEL-2c', 'remboursement de l incident apres 60 jours de gel', pg_temp.err(format('SELECT public.admin_resolve_incident_refund(%s, %L, %L)', :i1, pg_temp.j(), 'Virement retourne (fictif)')), 'AUCUNE_ERREUR');
SELECT pg_temp.v('GEL-2d', 'reservation liberee, bracelet de nouveau disponible', (SELECT s.stock || '/' || s.reserved || '/' || s.available FROM public.public_stock_states() s JOIN public.products p ON p.id = s.product_id WHERE p.slug = 'recette-bracelet-stock'), '1/0/1');
SELECT pg_temp.v('GEL-2e', 'autre cliente peut maintenant commander le bracelet', pg_temp.commander_virement('cliente3@recette.invalid', 'recette-bracelet-stock'), 'AUCUNE_ERREUR');
ROLLBACK;

\echo '===== Etat final (doit etre identique a l etat de depart)'
SELECT pg_temp.v('Z1', 'incidents', (SELECT count(*)::text FROM public.payment_incidents), '0');
SELECT pg_temp.v('Z2', 'commandes', (SELECT string_agg(id || '=' || status, ' ' ORDER BY id) FROM public.orders), '1=pending_transfer 2=pending_transfer 3=pending_transfer');
SELECT pg_temp.v('Z3', 'factures et cliente 3', (SELECT count(*) FROM public.invoices) || ' ' || (SELECT count(*) FROM auth.users WHERE email = 'cliente3@recette.invalid'), '0 0');
SELECT pg_temp.v('Z4', 'paiements suspendus', (SELECT value::text FROM public.site_settings WHERE key = 'payment_methods'), '{"stripe_enabled": false, "transfer_enabled": false}');
