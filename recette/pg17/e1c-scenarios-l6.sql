-- Zenoria E1c-2b : scenarios fonctionnels L6 sur la recette (donnees fictives). Chaque scenario est ANNULE (ROLLBACK).
-- Etat de depart attendu : L6 installe ; commandes 1 (cliente 1, bracelet, 51,90), 2 (cliente 1, collier unique, 95,90),
-- 3 (cliente 2, bague unique, 120,00) en attente de virement ; paiements suspendus ; mode Test.
\set ON_ERROR_STOP 1
\encoding UTF8
\pset tuples_only on
\pset format unaligned
SET client_min_messages = notice;

CREATE FUNCTION pg_temp.qui(p_email text) RETURNS void LANGUAGE plpgsql AS $$
DECLARE v uuid; BEGIN
 SELECT id INTO v FROM auth.users WHERE email = p_email;
 PERFORM set_config('request.jwt.claims', json_build_object('sub', v, 'email', p_email, 'role', 'authenticated')::text, true);
END $$;
CREATE FUNCTION pg_temp.err(p_sql text) RETURNS text LANGUAGE plpgsql AS $$
BEGIN EXECUTE p_sql; RETURN 'AUCUNE_ERREUR';
EXCEPTION WHEN OTHERS THEN RETURN split_part(SQLERRM, ':', 1); END $$;
CREATE FUNCTION pg_temp.v(p_id text, p_lib text, p_obt text, p_att text) RETURNS text LANGUAGE sql AS $$
 SELECT CASE WHEN p_obt IS NOT DISTINCT FROM p_att THEN 'OK  ' ELSE 'KO  ' END || p_id || ' ' || p_lib || ' : ' || coalesce(p_obt, 'NULL')
   || CASE WHEN p_obt IS DISTINCT FROM p_att THEN '  (attendu : ' || coalesce(p_att, 'NULL') || ')' ELSE '' END $$;
CREATE FUNCTION pg_temp.info(p_id text, p_lib text, p_val text) RETURNS text LANGUAGE sql AS $$ SELECT 'INFO ' || p_id || ' ' || p_lib || ' : ' || coalesce(p_val, 'NULL') $$;
CREATE FUNCTION pg_temp.j() RETURNS date LANGUAGE sql AS $$ SELECT (now() AT TIME ZONE 'Europe/Paris')::date $$;
CREATE FUNCTION pg_temp.ouvrir(o bigint, m numeric, r text, n text DEFAULT NULL) RETURNS bigint LANGUAGE sql AS $$
 SELECT (public.admin_open_payment_incident(o, m, pg_temp.j(), r, n) ->> 'incident_id')::bigint $$;
CREATE FUNCTION pg_temp.inc(o bigint) RETURNS public.payment_incidents LANGUAGE sql AS $$
 SELECT * FROM public.payment_incidents WHERE order_id = o ORDER BY id DESC LIMIT 1 $$;
CREATE FUNCTION pg_temp.paiements(p_on boolean) RETURNS void LANGUAGE sql AS $$
 UPDATE public.site_settings SET value = jsonb_build_object('stripe_enabled', false, 'transfer_enabled', p_on) WHERE key = 'payment_methods' $$;
CREATE FUNCTION pg_temp.commander(p_email text, p_slug text) RETURNS bigint LANGUAGE plpgsql AS $$
DECLARE v_uid uuid; v_p record; v_ship numeric; BEGIN
 SELECT id INTO v_uid FROM auth.users WHERE email = p_email;
 PERFORM pg_temp.qui(p_email);
 SELECT id, price INTO v_p FROM public.products WHERE slug = p_slug;
 v_ship := CASE WHEN v_p.price >= 100 THEN 0 ELSE 6.90 END;
 RETURN (public.create_transfer_order(v_uid, p_email, jsonb_build_array(jsonb_build_object('product_id', v_p.id, 'qty', 1, 'unit_price', v_p.price)),
   v_p.price, 0, v_ship, v_p.price + v_ship, NULL, 'Cliente Fictive', '3 rue Fictive', NULL, '13001', 'Marseille', NULL, true) ->> 'order_id')::bigint;
END $$;

\echo '===== G1 : refus a l ouverture d un incident'
BEGIN;
SELECT pg_temp.qui('admin@recette.invalid');
INSERT INTO public.orders (user_id, status, subtotal, discount, shipping, total, payment_method, is_test)
 VALUES ('00000000-0000-4000-8000-00000000c002', 'paid', 10, 0, 0, 10, 'card', true);
SELECT pg_temp.v('G1a', 'commande payee par carte', pg_temp.err(format('SELECT public.admin_open_payment_incident(%s, 10, %L, %L)', (SELECT max(id) FROM public.orders WHERE payment_method = 'card'), pg_temp.j(), 'stock_unavailable')), 'ORDER_STATE');
SELECT public.admin_confirm_transfer(2, 95.90, pg_temp.j(), NULL) IS NOT NULL AS commande2_payee \gset
SELECT pg_temp.v('G1b', 'commande deja payee', pg_temp.err(format('SELECT public.admin_open_payment_incident(2, 95.90, %L, %L)', pg_temp.j(), 'stock_unavailable')), 'ORDER_STATE');
SELECT pg_temp.v('G1c', 'montant 0', pg_temp.err(format('SELECT public.admin_open_payment_incident(1, 0, %L, %L)', pg_temp.j(), 'stock_unavailable')), 'INVALID_AMOUNT');
SELECT pg_temp.v('G1d', 'montant au millieme (10,005)', pg_temp.err(format('SELECT public.admin_open_payment_incident(1, 10.005, %L, %L)', pg_temp.j(), 'stock_unavailable')), 'INVALID_AMOUNT');
SELECT pg_temp.v('G1e', 'montant negatif', pg_temp.err(format('SELECT public.admin_open_payment_incident(1, -5, %L, %L)', pg_temp.j(), 'stock_unavailable')), 'INVALID_AMOUNT');
SELECT pg_temp.v('G1f', 'montant > 1 000 000', pg_temp.err(format('SELECT public.admin_open_payment_incident(1, 1000000.01, %L, %L)', pg_temp.j(), 'stock_unavailable')), 'INVALID_AMOUNT');
SELECT pg_temp.v('G1g', 'date de reception future', pg_temp.err(format('SELECT public.admin_open_payment_incident(1, 51.90, %L, %L)', pg_temp.j() + 1, 'stock_unavailable')), 'INVALID_DATE');
SELECT pg_temp.v('G1h', 'date anterieure a la commande', pg_temp.err(format('SELECT public.admin_open_payment_incident(1, 51.90, %L, %L)', pg_temp.j() - 1, 'stock_unavailable')), 'INVALID_DATE');
SELECT pg_temp.v('G1i', 'date absente', pg_temp.err('SELECT public.admin_open_payment_incident(1, 51.90, NULL, ''stock_unavailable'')'), 'INVALID_DATE');
SELECT pg_temp.v('G1j', 'motif order_cancelled sur commande en attente', pg_temp.err(format('SELECT public.admin_open_payment_incident(1, 51.90, %L, %L)', pg_temp.j(), 'order_cancelled')), 'INVALID_REASON');
SELECT pg_temp.v('G1k', 'motif inconnu', pg_temp.err(format('SELECT public.admin_open_payment_incident(1, 51.90, %L, %L)', pg_temp.j(), 'xyz')), 'INVALID_REASON');
SELECT public.admin_cancel_transfer_order(3, 'not_received', NULL) IS NOT NULL AS commande3_annulee \gset
SELECT pg_temp.v('G1l', 'motif stock_unavailable sur commande annulee', pg_temp.err(format('SELECT public.admin_open_payment_incident(3, 120, %L, %L)', pg_temp.j(), 'stock_unavailable')), 'INVALID_REASON');
SELECT pg_temp.v('G1m', 'motif Autre sans note', pg_temp.err(format('SELECT public.admin_open_payment_incident(1, 51.90, %L, %L, %L)', pg_temp.j(), 'other', '   ')), 'NOTE_REQUIRED');
SELECT pg_temp.v('G1n', 'note de 501 caracteres', pg_temp.err(format('SELECT public.admin_open_payment_incident(1, 51.90, %L, %L, %L)', pg_temp.j(), 'other', repeat('x', 501))), 'INVALID_NOTE');
SELECT pg_temp.v('G1o', 'commande inexistante', pg_temp.err(format('SELECT public.admin_open_payment_incident(999999, 51.90, %L, %L)', pg_temp.j(), 'other')), 'ORDER_NOT_FOUND');
SELECT pg_temp.v('G1p', 'aucun incident cree par ces refus', (SELECT count(*)::text FROM public.payment_incidents), '0');
ROLLBACK;

\echo '===== G2, A1 a A4, C3 : incident ouvert sur la commande 1'
BEGIN;
SELECT pg_temp.qui('admin@recette.invalid');
UPDATE public.orders SET transfer_due_at = now() - interval '60 days' WHERE id IN (1, 3);
SELECT pg_temp.ouvrir(1, 51.90, 'stock_unavailable', 'Bracelet abime (fictif)') AS i1 \gset
SELECT pg_temp.v('G2a', 'incident ouvert', (SELECT status || ' ' || amount || ' ' || reason FROM public.payment_incidents WHERE id = :i1), 'open 51.90 stock_unavailable');
SELECT pg_temp.v('G2b', 'historique interne ecrit (non visible cliente)', (SELECT count(*)::text FROM public.order_status_history WHERE order_id = 1 AND note LIKE 'Incident d''encaissement%' AND NOT customer_visible), '1');
SELECT pg_temp.v('G2c', 'second incident sur la meme commande', pg_temp.err(format('SELECT public.admin_open_payment_incident(1, 51.90, %L, %L)', pg_temp.j(), 'stock_unavailable')), 'INCIDENT_OPEN');
SELECT pg_temp.v('G2d', 'commande ni payee ni facturee', (SELECT status || ' paid_at=' || coalesce(paid_at::text, 'NULL') || ' factures=' || (SELECT count(*) FROM public.invoices WHERE order_id = 1) FROM public.orders WHERE id = 1), 'pending_transfer paid_at=NULL factures=0');
SELECT pg_temp.v('A1a', 'annulation automatique : nombre annule (commande 3 seule)', public.auto_cancel_overdue_transfers()::text, '1');
SELECT pg_temp.v('A1b', 'annulation automatique : commande 1 sautee, commande 3 annulee', (SELECT string_agg(id || '=' || status || coalesce('/' || cancelled_by, ''), ' ' ORDER BY id) FROM public.orders WHERE id IN (1, 3)), '1=pending_transfer 3=cancelled/system');
SELECT pg_temp.qui('cliente1@recette.invalid');
SELECT pg_temp.v('A1c', 'annulation par la cliente', pg_temp.err('SELECT public.customer_cancel_transfer_order(1, NULL)'), 'INCIDENT_OPEN');
SELECT pg_temp.v('C3a', 'historique cliente : aucune note d incident visible', (SELECT count(*)::text FROM public.customer_order_events(1) e WHERE e.message ILIKE '%incident%' OR e.message ILIKE '%abime%'), '0');
SELECT pg_temp.info('C3b', 'historique cliente (statut : message)', (SELECT string_agg(e.event_status || ' : ' || coalesce(e.message, '[masque]'), ' | ' ORDER BY e.event_at) FROM public.customer_order_events(1) e));
SELECT pg_temp.qui('admin@recette.invalid');
SELECT pg_temp.v('A1d', 'annulation admin (virement)', pg_temp.err('SELECT public.admin_cancel_transfer_order(1, ''not_received'', NULL)'), 'INCIDENT_OPEN');
SELECT pg_temp.v('A1e', 'annulation admin (generique)', pg_temp.err('SELECT public.admin_cancel_order(1, NULL)'), 'INCIDENT_OPEN');
SELECT pg_temp.v('A2', 'prolongation de l echeance', pg_temp.err('SELECT public.admin_extend_transfer(1, 3, NULL)'), 'INCIDENT_OPEN');
SELECT pg_temp.v('A3', 'confirmation normale', pg_temp.err(format('SELECT public.admin_confirm_transfer(1, 51.90, %L, NULL)', pg_temp.j())), 'INCIDENT_OPEN');
SELECT pg_temp.v('A4', 'modification directe du statut en base', pg_temp.err('UPDATE public.orders SET status = ''cancelled'' WHERE id = 1'), 'INCIDENT_OPEN');
SELECT pg_temp.v('A5', 'commande 1 toujours en attente et reservee', (SELECT o.status || ' reservations=' || (SELECT count(*) FROM public.stock_holds WHERE order_id = 1 AND status = 'active') FROM public.orders o WHERE id = 1), 'pending_transfer reservations=1');
ROLLBACK;

\echo '===== B1, B4, F2 : remboursement d un incident sur commande en attente'
BEGIN;
SELECT pg_temp.qui('admin@recette.invalid');
SELECT (SELECT stock FROM public.products WHERE slug = 'recette-bracelet-stock') AS stock_avant \gset
SELECT pg_temp.ouvrir(1, 51.90, 'stock_unavailable') AS i1 \gset
SELECT pg_temp.v('B1a', 'remboursement', pg_temp.err(format('SELECT public.admin_resolve_incident_refund(%s, %L, %L)', :i1, pg_temp.j(), 'Virement retourne (fictif)')), 'AUCUNE_ERREUR');
SELECT pg_temp.v('B1b', 'incident clos par remboursement', (SELECT status || ' ' || resolution || ' ' || (refund_date = pg_temp.j()) FROM public.payment_incidents WHERE id = :i1), 'resolved refunded true');
SELECT pg_temp.v('B1c', 'commande annulee par l administration', (SELECT status || '/' || cancelled_by FROM public.orders WHERE id = 1), 'cancelled/admin');
SELECT pg_temp.v('B1d', 'reservation liberee', (SELECT count(*) FILTER (WHERE status = 'active') || ' active, ' || count(*) FILTER (WHERE status = 'released' AND release_reason = 'admin_cancelled') || ' liberee' FROM public.stock_holds WHERE order_id = 1), '0 active, 1 liberee');
SELECT pg_temp.v('B1e', 'stock du bracelet inchange (aucun bijou vendu)', (SELECT stock FROM public.products WHERE slug = 'recette-bracelet-stock')::text, :'stock_avant');
SELECT pg_temp.v('F2', 'aucune facture apres remboursement', (SELECT count(*)::text FROM public.invoices WHERE order_id = 1), '0');
SELECT pg_temp.v('B1f', 'message visible par la cliente', (SELECT count(*)::text FROM public.order_status_history WHERE order_id = 1 AND customer_visible AND note LIKE 'Virement reçu remboursé (51,90 €)%'), '1');
SELECT pg_temp.v('B4a', 'encaisser un incident deja rembourse', pg_temp.err(format('SELECT public.admin_resolve_incident_confirm(%s)', :i1)), 'INCIDENT_STATE');
SELECT pg_temp.v('B4b', 'rembourser deux fois', pg_temp.err(format('SELECT public.admin_resolve_incident_refund(%s, %L, %L)', :i1, pg_temp.j(), 'x')), 'INCIDENT_STATE');
SELECT pg_temp.v('B4c', 'nouvel incident possible apres resolution ? (commande annulee)', pg_temp.err(format('SELECT public.admin_open_payment_incident(1, 51.90, %L, %L)', pg_temp.j(), 'order_cancelled')), 'AUCUNE_ERREUR');
ROLLBACK;

\echo '===== B2, B3 : remboursement d un incident sur commande deja annulee'
BEGIN;
SELECT pg_temp.qui('admin@recette.invalid');
SELECT public.admin_cancel_transfer_order(3, 'not_received', NULL) IS NOT NULL AS ok \gset
SELECT (SELECT count(*) FROM public.product_holds WHERE order_id = 3 AND status = 'released') AS liberees_avant \gset
SELECT pg_temp.ouvrir(3, 120.00, 'order_cancelled') AS i3 \gset
SELECT pg_temp.v('B3a', 'date de remboursement anterieure a la reception', pg_temp.err(format('SELECT public.admin_resolve_incident_refund(%s, %L, %L)', :i3, pg_temp.j() - 1, 'x')), 'INVALID_DATE');
SELECT pg_temp.v('B3b', 'date de remboursement future', pg_temp.err(format('SELECT public.admin_resolve_incident_refund(%s, %L, %L)', :i3, pg_temp.j() + 1, 'x')), 'INVALID_DATE');
SELECT pg_temp.v('B3c', 'motif vide', pg_temp.err(format('SELECT public.admin_resolve_incident_refund(%s, %L, %L)', :i3, pg_temp.j(), '  ')), 'INVALID_REASON');
SELECT pg_temp.v('B3d', 'motif de 501 caracteres', pg_temp.err(format('SELECT public.admin_resolve_incident_refund(%s, %L, %L)', :i3, pg_temp.j(), repeat('x', 501))), 'INVALID_REASON');
SELECT pg_temp.v('B3e', 'incident toujours ouvert apres ces refus', (SELECT status FROM public.payment_incidents WHERE id = :i3), 'open');
SELECT pg_temp.v('B2a', 'remboursement', pg_temp.err(format('SELECT public.admin_resolve_incident_refund(%s, %L, %L)', :i3, pg_temp.j(), 'Virement recu apres annulation, rembourse')), 'AUCUNE_ERREUR');
SELECT pg_temp.v('B2b', 'commande toujours annulee, aucune nouvelle liberation', (SELECT o.status || ' liberees=' || (SELECT count(*) FROM public.product_holds WHERE order_id = 3 AND status = 'released') || ' actives=' || (SELECT count(*) FROM public.product_holds WHERE order_id = 3 AND status = 'active') FROM public.orders o WHERE id = 3), 'cancelled liberees=' || :'liberees_avant' || ' actives=0');
SELECT pg_temp.v('B2c', 'aucune facture', (SELECT count(*)::text FROM public.invoices WHERE order_id = 3), '0');
ROLLBACK;

\echo '===== R1, F1 : encaissement apres incident sur commande annulee (reactivation)'
BEGIN;
SELECT pg_temp.qui('admin@recette.invalid');
SELECT public.admin_cancel_transfer_order(3, 'not_received', NULL) IS NOT NULL AS ok \gset
SELECT pg_temp.ouvrir(3, 120.00, 'order_cancelled') AS i3 \gset
SELECT public.admin_resolve_incident_confirm(:i3)::text AS res \gset
SELECT pg_temp.info('R1', 'resultat', :'res');
SELECT pg_temp.v('R1a', 'commande reactivee puis payee', (SELECT status || ' recu=' || transfer_received_amount || ' paye=' || (paid_at IS NOT NULL) FROM public.orders WHERE id = 3), 'paid recu=120.00 paye=true');
SELECT pg_temp.v('R1b', 'piece unique : nouvelle reservation consommee', (SELECT count(*) FILTER (WHERE status = 'consumed') || ' consommee, ' || count(*) FILTER (WHERE status = 'active') || ' active' FROM public.product_holds WHERE order_id = 3), '1 consommee, 0 active');
SELECT pg_temp.v('R1c', 'incident clos par encaissement', (SELECT status || ' ' || resolution FROM public.payment_incidents WHERE id = :i3), 'resolved confirmed');
SELECT pg_temp.v('R1d', 'historique visible : reactivation puis paiement', (SELECT count(*) FILTER (WHERE note = 'Commande réactivée après réception du virement.') || '+' || count(*) FILTER (WHERE note LIKE 'Paiement par virement confirmé%') FROM public.order_status_history WHERE order_id = 3 AND customer_visible), '1+1');
SELECT pg_temp.v('F1a', 'une seule facture, numerotation test', (SELECT count(*) || ' ' || bool_and(is_test) || ' ' || bool_and(number LIKE 'TEST-FA-%') FROM public.invoices WHERE order_id = 3), '1 true true');
SELECT pg_temp.info('F1b', 'cinq montants (total contractuel ; encaisse ; ecart ; facture)', (SELECT 'total=' || o.total || ' ; encaisse=' || o.transfer_received_amount || ' ; ecart=' || (o.transfer_received_amount - o.total) || ' ; facture TTC=' || i.total_ttc || ' (' || i.number || ')' FROM public.orders o JOIN public.invoices i ON i.order_id = o.id WHERE o.id = 3));
SELECT pg_temp.v('F1c', 'remboursement integral = montant encaisse (120,00)', pg_temp.err(format('SELECT public.admin_refund_order(3, 120.00, %L, %L)', pg_temp.j(), 'test')), 'AUCUNE_ERREUR');
ROLLBACK;

\echo '===== F3 : encaissement apres incident, virement INFERIEUR au total (commande en attente)'
BEGIN;
SELECT pg_temp.qui('admin@recette.invalid');
SELECT pg_temp.ouvrir(1, 50.00, 'other', 'Virement partiel recu (fictif)') AS i1 \gset
SELECT pg_temp.v('F3a', 'encaissement', pg_temp.err(format('SELECT public.admin_resolve_incident_confirm(%s)', :i1)), 'AUCUNE_ERREUR');
SELECT pg_temp.info('F3b', 'cinq montants', (SELECT 'total=' || o.total || ' ; encaisse=' || o.transfer_received_amount || ' ; ecart=' || (o.transfer_received_amount - o.total) || ' ; facture TTC=' || i.total_ttc || ' ; incident=' || p.amount FROM public.orders o JOIN public.invoices i ON i.order_id = o.id JOIN public.payment_incidents p ON p.id = :i1 WHERE o.id = 1));
SELECT pg_temp.v('F3c', 'remboursement du total contractuel (51,90)', pg_temp.err(format('SELECT public.admin_refund_order(1, 51.90, %L, %L)', pg_temp.j(), 'test')), 'REFUND_NOT_FULL');
SELECT pg_temp.v('F3d', 'remboursement du montant encaisse (50,00)', pg_temp.err(format('SELECT public.admin_refund_order(1, 50.00, %L, %L)', pg_temp.j(), 'test')), 'AUCUNE_ERREUR');
SELECT pg_temp.info('F3e', 'note d ecart dans l historique visible', (SELECT string_agg(note, ' | ') FROM public.order_status_history WHERE order_id = 1 AND customer_visible AND note LIKE 'Paiement%'));
ROLLBACK;

\echo '===== F4, R5 : encaissement apres incident, virement SUPERIEUR au total, sans note, echeance depassee'
BEGIN;
SELECT pg_temp.qui('admin@recette.invalid');
UPDATE public.orders SET transfer_due_at = now() - interval '60 days' WHERE id = 1;
SELECT pg_temp.ouvrir(1, 60.00, 'stock_unavailable') AS i1 \gset
SELECT pg_temp.v('F4a', 'encaissement accepte malgre echeance depassee et ecart sans note saisie', pg_temp.err(format('SELECT public.admin_resolve_incident_confirm(%s)', :i1)), 'AUCUNE_ERREUR');
SELECT pg_temp.info('F4b', 'cinq montants', (SELECT 'total=' || o.total || ' ; encaisse=' || o.transfer_received_amount || ' ; ecart=' || (o.transfer_received_amount - o.total) || ' ; facture TTC=' || i.total_ttc FROM public.orders o JOIN public.invoices i ON i.order_id = o.id WHERE o.id = 1));
SELECT pg_temp.info('F4c', 'note d ecart generee automatiquement', (SELECT string_agg(note, ' | ') FROM public.order_status_history WHERE order_id = 1 AND customer_visible AND note LIKE 'Paiement%'));
SELECT pg_temp.v('F4d', 'remboursement integral = 60,00', pg_temp.err(format('SELECT public.admin_refund_order(1, 60.00, %L, %L)', pg_temp.j(), 'test')), 'AUCUNE_ERREUR');
ROLLBACK;

\echo '===== R2, T1 : reactivation refusee, stock insuffisant'
BEGIN;
SELECT pg_temp.qui('admin@recette.invalid');
SELECT pg_temp.paiements(true);
SELECT pg_temp.commander('cliente2@recette.invalid', 'recette-boucles-stock1') AS o4 \gset
SELECT pg_temp.paiements(false);
SELECT pg_temp.qui('admin@recette.invalid');
SELECT public.admin_cancel_transfer_order(:o4, 'not_received', NULL) IS NOT NULL AS ok \gset
UPDATE public.products SET stock = 0 WHERE slug = 'recette-boucles-stock1';
SELECT pg_temp.ouvrir(:o4, 36.90, 'order_cancelled') AS i4 \gset
SELECT pg_temp.v('R2', 'encaissement avec stock epuise', pg_temp.err(format('SELECT public.admin_resolve_incident_confirm(%s)', :i4)), 'STOCK_UNAVAILABLE');
SELECT pg_temp.v('T1a', 'tout est annule : incident ouvert, commande annulee, aucune reservation, aucune facture', (SELECT p.status || ' ' || o.status || ' ' || (SELECT count(*) FROM public.stock_holds WHERE order_id = o.id AND status = 'active') || ' ' || (SELECT count(*) FROM public.invoices WHERE order_id = o.id) FROM public.payment_incidents p JOIN public.orders o ON o.id = p.order_id WHERE p.id = :i4), 'open cancelled 0 0');
ROLLBACK;

\echo '===== R3, T1 : reactivation refusee, piece unique reprise par une autre commande'
BEGIN;
SELECT pg_temp.qui('admin@recette.invalid');
SELECT public.admin_cancel_transfer_order(2, 'not_received', NULL) IS NOT NULL AS ok \gset
SELECT pg_temp.paiements(true);
SELECT pg_temp.commander('cliente2@recette.invalid', 'recette-collier-unique') AS o5 \gset
SELECT pg_temp.paiements(false);
SELECT pg_temp.qui('admin@recette.invalid');
SELECT pg_temp.ouvrir(2, 95.90, 'order_cancelled') AS i2 \gset
SELECT pg_temp.v('R3', 'encaissement alors que la piece est reservee ailleurs', pg_temp.err(format('SELECT public.admin_resolve_incident_confirm(%s)', :i2)), 'PIECE_UNAVAILABLE');
SELECT pg_temp.v('T1b', 'tout est annule : incident ouvert, commande annulee, piece toujours a l autre commande', (SELECT p.status || ' ' || (SELECT status FROM public.orders WHERE id = 2) || ' ' || (SELECT count(*) FROM public.product_holds WHERE order_id = :o5 AND status = 'active') || ' ' || (SELECT count(*) FROM public.product_holds WHERE order_id = 2 AND status = 'active') FROM public.payment_incidents p WHERE p.id = :i2), 'open cancelled 1 0');
ROLLBACK;

\echo '===== R4, T1 : reactivation refusee, bijou mis hors ligne'
BEGIN;
SELECT pg_temp.qui('admin@recette.invalid');
SELECT public.admin_cancel_transfer_order(3, 'not_received', NULL) IS NOT NULL AS ok \gset
UPDATE public.products SET active = false WHERE slug = 'recette-bague-unique';
SELECT pg_temp.ouvrir(3, 120.00, 'order_cancelled') AS i3 \gset
SELECT pg_temp.v('R4', 'encaissement d un bijou hors ligne', pg_temp.err(format('SELECT public.admin_resolve_incident_confirm(%s)', :i3)), 'PRODUCT_UNAVAILABLE');
SELECT pg_temp.v('T1c', 'tout est annule : incident ouvert, commande annulee', (SELECT p.status || ' ' || (SELECT status FROM public.orders WHERE id = 3) FROM public.payment_incidents p WHERE p.id = :i3), 'open cancelled');
ROLLBACK;

\echo '===== C1, C2 : confidentialite (roles Supabase simules)'
BEGIN;
SELECT pg_temp.qui('admin@recette.invalid');
SELECT pg_temp.ouvrir(1, 51.90, 'stock_unavailable') AS i1 \gset
SELECT pg_temp.qui('cliente1@recette.invalid');
SET LOCAL ROLE anon;
DO $$ BEGIN PERFORM 1 FROM public.payment_incidents; RAISE NOTICE 'KO  C1a anon lit la table : AUCUNE_ERREUR'; EXCEPTION WHEN OTHERS THEN RAISE NOTICE '%', CASE WHEN SQLSTATE = '42501' THEN 'OK  ' ELSE 'KO  ' END || 'C1a anon lit la table : refus ' || SQLSTATE; END $$;
DO $$ BEGIN PERFORM public.admin_payment_incidents('open'); RAISE NOTICE 'KO  C2a anon appelle la liste : AUCUNE_ERREUR'; EXCEPTION WHEN OTHERS THEN RAISE NOTICE '%', CASE WHEN SQLSTATE = '42501' THEN 'OK  ' ELSE 'KO  ' END || 'C2a anon appelle la liste : refus ' || SQLSTATE; END $$;
DO $$ BEGIN PERFORM public.admin_open_payment_incident(2, 95.90, (now() AT TIME ZONE 'Europe/Paris')::date, 'stock_unavailable'); RAISE NOTICE 'KO  C2b anon ouvre un incident : AUCUNE_ERREUR'; EXCEPTION WHEN OTHERS THEN RAISE NOTICE '%', CASE WHEN SQLSTATE = '42501' THEN 'OK  ' ELSE 'KO  ' END || 'C2b anon ouvre un incident : refus ' || SQLSTATE; END $$;
RESET ROLE;
SET LOCAL ROLE authenticated;
DO $$ BEGIN PERFORM 1 FROM public.payment_incidents; RAISE NOTICE 'KO  C1b cliente connectee lit la table : AUCUNE_ERREUR'; EXCEPTION WHEN OTHERS THEN RAISE NOTICE '%', CASE WHEN SQLSTATE = '42501' THEN 'OK  ' ELSE 'KO  ' END || 'C1b cliente connectee lit la table : refus ' || SQLSTATE; END $$;
DO $$ BEGIN INSERT INTO public.payment_incidents (order_id, amount, received_on, reason) VALUES (2, 1, current_date, 'other'); RAISE NOTICE 'KO  C1c cliente connectee ecrit dans la table : AUCUNE_ERREUR'; EXCEPTION WHEN OTHERS THEN RAISE NOTICE '%', CASE WHEN SQLSTATE = '42501' THEN 'OK  ' ELSE 'KO  ' END || 'C1c cliente connectee ecrit dans la table : refus ' || SQLSTATE; END $$;
DO $$ BEGIN PERFORM public.admin_payment_incidents('open'); RAISE NOTICE 'KO  C2c cliente appelle la liste : AUCUNE_ERREUR'; EXCEPTION WHEN OTHERS THEN RAISE NOTICE '%', CASE WHEN SQLERRM = 'FORBIDDEN' THEN 'OK  ' ELSE 'KO  ' END || 'C2c cliente appelle la liste : ' || SQLERRM; END $$;
DO $$ BEGIN PERFORM public.admin_open_payment_incident(2, 95.90, (now() AT TIME ZONE 'Europe/Paris')::date, 'stock_unavailable'); RAISE NOTICE 'KO  C2d cliente ouvre un incident : AUCUNE_ERREUR'; EXCEPTION WHEN OTHERS THEN RAISE NOTICE '%', CASE WHEN SQLERRM = 'FORBIDDEN' THEN 'OK  ' ELSE 'KO  ' END || 'C2d cliente ouvre un incident : ' || SQLERRM; END $$;
DO $$ BEGIN PERFORM public.admin_resolve_incident_refund(1, (now() AT TIME ZONE 'Europe/Paris')::date, 'x'); RAISE NOTICE 'KO  C2e cliente rembourse : AUCUNE_ERREUR'; EXCEPTION WHEN OTHERS THEN RAISE NOTICE '%', CASE WHEN SQLERRM IN ('FORBIDDEN') THEN 'OK  ' ELSE 'KO  ' END || 'C2e cliente rembourse : ' || SQLERRM; END $$;
DO $$ BEGIN PERFORM public.admin_resolve_incident_confirm(1); RAISE NOTICE 'KO  C2f cliente encaisse : AUCUNE_ERREUR'; EXCEPTION WHEN OTHERS THEN RAISE NOTICE '%', CASE WHEN SQLERRM = 'FORBIDDEN' THEN 'OK  ' ELSE 'KO  ' END || 'C2f cliente encaisse : ' || SQLERRM; END $$;
RESET ROLE;
SET LOCAL ROLE service_role;
DO $$ BEGIN PERFORM 1 FROM public.payment_incidents; RAISE NOTICE 'KO  C1d service_role lit la table : AUCUNE_ERREUR'; EXCEPTION WHEN OTHERS THEN RAISE NOTICE '%', CASE WHEN SQLSTATE = '42501' THEN 'OK  ' ELSE 'KO  ' END || 'C1d service_role lit la table : refus ' || SQLSTATE; END $$;
RESET ROLE;
SELECT pg_temp.qui('admin@recette.invalid');
SET LOCAL ROLE authenticated;
DO $$ BEGIN PERFORM 1 FROM public.payment_incidents; RAISE NOTICE 'INFO C1e administratrice, acces direct a la table : AUCUNE_ERREUR'; EXCEPTION WHEN OTHERS THEN RAISE NOTICE 'INFO C1e administratrice, acces direct a la table : refus %', SQLSTATE; END $$;
DO $$ DECLARE v jsonb; BEGIN v := public.admin_payment_incidents('open'); RAISE NOTICE '%', CASE WHEN jsonb_array_length(v) = 1 THEN 'OK  ' ELSE 'KO  ' END || 'C2g administratrice, liste par la fonction : ' || jsonb_array_length(v) || ' incident(s) ouvert(s)'; EXCEPTION WHEN OTHERS THEN RAISE NOTICE 'KO  C2g administratrice, liste par la fonction : %', SQLERRM; END $$;
RESET ROLE;
ROLLBACK;

\echo '===== Etat final (doit etre identique a l etat de depart)'
SELECT pg_temp.v('Z1', 'incidents en base', (SELECT count(*)::text FROM public.payment_incidents), '0');
SELECT pg_temp.v('Z2', 'commandes', (SELECT string_agg(id || '=' || status, ' ' ORDER BY id) FROM public.orders), '1=pending_transfer 2=pending_transfer 3=pending_transfer');
SELECT pg_temp.v('Z3', 'factures', (SELECT count(*)::text FROM public.invoices), '0');
