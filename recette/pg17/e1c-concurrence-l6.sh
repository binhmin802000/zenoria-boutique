#!/usr/bin/env bash
# Utilisation (Git Bash) : bash recette/pg17/e1c-concurrence-l6.sh   (serveur de recette demarre au prealable)
# Zenoria E1c-2c : concurrence reelle L6 (K1 a K4) et retour arriere avec historique (X2).
# Travaille UNIQUEMENT sur une copie jetable zenoria_k de zenoria_recette (donnees fictives), supprimee a la fin.
# Deux sessions PostgreSQL reelles : A agit puis garde ses verrous 4 s ; B demarre 1 s apres ; une sonde compte les sessions en attente de verrou.
set -u
R=${ZENORIA_PG17:-$HOME/pg17-recette}   # dossier de la recette PostgreSQL 17 (hors depot)
B=$R/pgsql/bin
REPO=$(git -C "$(dirname "$0")" rev-parse --show-toplevel)
export PGPASSFILE="$(cygpath -w "$R/secret/pgpass.conf")"; unset PGPASSWORD
CP="host=127.0.0.1 port=55432 user=recette_admin dbname=postgres connect_timeout=5"
CK="host=127.0.0.1 port=55432 user=recette_admin dbname=zenoria_k connect_timeout=5"
T=$(mktemp -d)
q()  { $B/psql.exe -X -w -A -t -q -v ON_ERROR_STOP=1 -d "$CK" -c "$1" 2>&1 | tr -d '\r' | sed -E 's/^psql:[^ ]* //'; }
qp() { $B/psql.exe -X -w -A -t -q -v ON_ERROR_STOP=1 -d "$CP" -c "$1" 2>&1 | tr -d '\r'; }

# pair LIBELLE "SQL A" "SQL B" [prefixe B]
pair() {
  ( q "SELECT ktest.adm(); SELECT ktest.essai('A', \$x\$$2\$x\$, 4)" > $T/a.out ) &
  pa=$!; sleep 1
  ( q "${4:-SELECT ktest.adm();} SELECT ktest.essai('B', \$x\$$3\$x\$, 0)" > $T/b.out ) &
  pb=$!; sleep 1.5
  att=$(q "SELECT count(*) FROM pg_stat_activity WHERE datname = 'zenoria_k' AND wait_event_type = 'Lock'")
  wait $pa $pb
  echo "---- $1"
  echo "  session A : $(grep -v '^$' $T/a.out | tail -1)"
  echo "  session B : $(grep -v '^$' $T/b.out | tail -1)"
  echo "  sonde : sessions en attente de verrou pendant A = $att"
}

echo "== Copie jetable"
qp "SELECT count(*) FROM pg_database WHERE datname = 'zenoria_k'" | grep -qx 0 || { echo "ARRET : zenoria_k existe deja"; exit 1; }
qp "CREATE DATABASE zenoria_k TEMPLATE zenoria_recette" && echo "zenoria_k creee depuis zenoria_recette" || exit 1

q "$(cat <<'SQL'
CREATE SCHEMA ktest;
CREATE TABLE ktest.res (k text, n integer);
CREATE FUNCTION ktest.adm() RETURNS void LANGUAGE sql AS $$
 SELECT set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-8000-00000000a001","email":"admin@recette.invalid","role":"authenticated"}', false) $$;
CREATE FUNCTION ktest.j() RETURNS date LANGUAGE sql AS $$ SELECT (now() AT TIME ZONE 'Europe/Paris')::date $$;
CREATE FUNCTION ktest.essai(p_lib text, p_sql text, p_pause numeric) RETURNS text LANGUAGE plpgsql AS $$
DECLARE t0 timestamptz := clock_timestamp(); n bigint; BEGIN
 EXECUTE p_sql; GET DIAGNOSTICS n = ROW_COUNT;
 PERFORM pg_sleep(p_pause);
 RETURN 'AUCUNE_ERREUR lignes=' || n || ' duree=' || round(extract(epoch FROM clock_timestamp() - t0)::numeric, 1) || 's';
EXCEPTION WHEN OTHERS THEN
 RETURN split_part(SQLERRM, ':', 1) || ' duree=' || round(extract(epoch FROM clock_timestamp() - t0)::numeric, 1) || 's';
END $$;
CREATE FUNCTION ktest.v(p_id text, p_lib text, p_obt text, p_att text) RETURNS text LANGUAGE sql AS $$
 SELECT CASE WHEN p_obt IS NOT DISTINCT FROM p_att THEN 'OK  ' ELSE 'KO  ' END || p_id || ' ' || p_lib || ' : ' || coalesce(p_obt, 'NULL')
   || CASE WHEN p_obt IS DISTINCT FROM p_att THEN '  (attendu : ' || coalesce(p_att, 'NULL') || ')' ELSE '' END $$;
CREATE FUNCTION ktest.ouvrir(o bigint, r text) RETURNS bigint LANGUAGE sql AS $$
 SELECT ktest.adm();
 SELECT (public.admin_open_payment_incident(o, (SELECT total FROM public.orders WHERE id = o), ktest.j(), r) ->> 'incident_id')::bigint $$;
CREATE FUNCTION ktest.commander(p_email text, p_slug text) RETURNS bigint LANGUAGE plpgsql AS $$
DECLARE v_uid uuid; v_p record; v_ship numeric; v_id bigint; BEGIN
 SELECT id INTO v_uid FROM auth.users WHERE email = p_email;
 PERFORM set_config('request.jwt.claims', json_build_object('sub', v_uid, 'email', p_email, 'role', 'authenticated')::text, true);
 SELECT id, price INTO v_p FROM public.products WHERE slug = p_slug;
 v_ship := CASE WHEN v_p.price >= 100 THEN 0 ELSE 6.90 END;
 UPDATE public.site_settings SET value = '{"stripe_enabled": false, "transfer_enabled": true}' WHERE key = 'payment_methods';
 v_id := (public.create_transfer_order(v_uid, p_email, jsonb_build_array(jsonb_build_object('product_id', v_p.id, 'qty', 1, 'unit_price', v_p.price)),
   v_p.price, 0, v_ship, v_p.price + v_ship, NULL, 'Cliente Fictive', '3 rue Fictive', NULL, '13001', 'Marseille', NULL, true) ->> 'order_id')::bigint;
 UPDATE public.site_settings SET value = '{"stripe_enabled": false, "transfer_enabled": false}' WHERE key = 'payment_methods';
 RETURN v_id;
END $$;
GRANT USAGE ON SCHEMA ktest TO service_role;
GRANT EXECUTE ON ALL FUNCTIONS IN SCHEMA ktest TO service_role;
SQL
)" && echo "outils de test installes dans le schema ktest de la copie"

echo; echo "===== K1a : encaissement et remboursement simultanes du meme incident (commande 1)"
I=$(q "SELECT ktest.ouvrir(1, 'stock_unavailable')")
pair "K1a" "SELECT public.admin_resolve_incident_confirm($I)" "SELECT public.admin_resolve_incident_refund($I, ktest.j(), 'Remboursement concurrent')"
q "SELECT ktest.v('K1a', 'une seule resolution : encaissement', (SELECT status || ' ' || resolution FROM public.payment_incidents WHERE id = $I), 'resolved confirmed')"
q "SELECT ktest.v('K1a', 'commande payee, 1 facture, aucune annulation', (SELECT status || ' factures=' || (SELECT count(*) FROM public.invoices WHERE order_id = 1) || ' rembourse=' || (SELECT count(*) FROM public.order_status_history WHERE order_id = 1 AND note LIKE 'Virement re_u rembours_%') FROM public.orders WHERE id = 1), 'paid factures=1 rembourse=0')"

echo; echo "===== K1b : deux encaissements simultanes du meme incident (commande 2)"
I=$(q "SELECT ktest.ouvrir(2, 'stock_unavailable')")
pair "K1b" "SELECT public.admin_resolve_incident_confirm($I)" "SELECT public.admin_resolve_incident_confirm($I)"
q "SELECT ktest.v('K1b', 'commande payee une seule fois, 1 facture, 1 ligne de paiement', (SELECT status || ' factures=' || (SELECT count(*) FROM public.invoices WHERE order_id = 2) || ' paiements=' || (SELECT count(*) FROM public.order_status_history WHERE order_id = 2 AND status = 'paid') FROM public.orders WHERE id = 2), 'paid factures=1 paiements=1')"

echo; echo "===== K4 : expedition et livraison par service_role (chemin reel de la route admin) pendant un incident (commande 3)"
I=$(q "SELECT ktest.ouvrir(3, 'stock_unavailable')")
SHIP="UPDATE public.orders SET status = 'shipped', carrier = 'Colissimo', tracking_number = 'TEST123', shipped_at = now() WHERE id = 3 AND status IN ('paid', 'shipped')"
DELIV="UPDATE public.orders SET status = 'delivered' WHERE id = 3 AND status IN ('paid', 'shipped')"
q "SET ROLE service_role; SELECT ktest.v('K4a', 'expedition (filtre reel paid/shipped) d une commande en attente avec incident', split_part(ktest.essai('S', \$x\$$SHIP\$x\$, 0), ' duree', 1), 'AUCUNE_ERREUR lignes=0')"
q "SET ROLE service_role; SELECT ktest.v('K4b', 'livraison (filtre reel) d une commande en attente avec incident', split_part(ktest.essai('S', \$x\$$DELIV\$x\$, 0), ' duree', 1), 'AUCUNE_ERREUR lignes=0')"
q "SET ROLE service_role; SELECT ktest.v('K4c', 'modification forcee du statut par service_role', split_part(ktest.essai('S', \$x\$UPDATE public.orders SET status = 'shipped' WHERE id = 3\$x\$, 0), ' ', 1), 'INCIDENT_OPEN')"
pair "K4d (A encaisse l incident, B expedie pendant ce temps)" "SELECT public.admin_resolve_incident_confirm($I)" "$SHIP" "SET ROLE service_role;"
q "SELECT ktest.v('K4d', 'B n a modifie aucune ligne (la route repondrait 409 : doit d abord etre payee)', split_part('$(grep -v '^$' $T/b.out | tail -1)', ' duree', 1), 'AUCUNE_ERREUR lignes=0')"
q "SELECT ktest.v('K4d', 'commande payee non expediee, 1 facture', (SELECT status || ' factures=' || (SELECT count(*) FROM public.invoices WHERE order_id = 3) FROM public.orders WHERE id = 3), 'paid factures=1')"
q "SET ROLE service_role; SELECT ktest.v('K4e', 'expedition apres resolution', split_part(ktest.essai('S', \$x\$$SHIP\$x\$, 0), ' duree', 1), 'AUCUNE_ERREUR lignes=1')"
q "SET ROLE service_role; SELECT ktest.v('K4e', 'livraison apres expedition', split_part(ktest.essai('S', \$x\$$DELIV\$x\$, 0), ' duree', 1), 'AUCUNE_ERREUR lignes=1')"
q "SELECT ktest.v('K4e', 'statut final commande 3', (SELECT status FROM public.orders WHERE id = 3), 'delivered')"
q "SET ROLE service_role; SELECT ktest.v('K4f', 'expedition de la commande 1 payee apres incident (K1a)', split_part(ktest.essai('S', \$x\$UPDATE public.orders SET status = 'shipped', carrier = 'DPD', tracking_number = 'TEST1', shipped_at = now() WHERE id = 1 AND status IN ('paid', 'shipped')\$x\$, 0), ' duree', 1), 'AUCUNE_ERREUR lignes=1')"
q "SELECT ktest.v('K4f', 'statut final commande 1', (SELECT status FROM public.orders WHERE id = 1), 'shipped')"

echo; echo "===== K2 : resolution pendant l annulation automatique"
O4=$(q "SELECT ktest.commander('cliente1@recette.invalid', 'recette-boucles-stock1')")
O5=$(q "SELECT ktest.commander('cliente2@recette.invalid', 'recette-bracelet-stock')")
q "UPDATE public.orders SET transfer_due_at = now() - interval '60 days' WHERE id IN ($O4, $O5)" >/dev/null
I4=$(q "SELECT ktest.ouvrir($O4, 'stock_unavailable')"); I5=$(q "SELECT ktest.ouvrir($O5, 'stock_unavailable')")
echo "commandes fictives echues $O4 (boucles) et $O5 (bracelet), incidents $I4 et $I5"
pair "K2a (A encaisse l incident de $O4, B lance l annulation automatique)" "SELECT public.admin_resolve_incident_confirm($I4)" "INSERT INTO ktest.res SELECT 'K2a', public.auto_cancel_overdue_transfers()"
q "SELECT ktest.v('K2a', 'annulation automatique : nombre de commandes annulees', (SELECT n::text FROM ktest.res WHERE k = 'K2a'), '0')"
q "SELECT ktest.v('K2a', 'commande $O4 payee, 1 facture, pas annulee', (SELECT status || ' factures=' || (SELECT count(*) FROM public.invoices WHERE order_id = $O4) || ' auto=' || (SELECT count(*) FROM public.order_status_history WHERE order_id = $O4 AND note LIKE 'Annul_e automatiquement%') FROM public.orders WHERE id = $O4), 'paid factures=1 auto=0')"
q "SELECT ktest.v('K2a', 'commande $O5 (incident ouvert) toujours en attente', (SELECT status FROM public.orders WHERE id = $O5), 'pending_transfer')"
pair "K2b (A rembourse l incident de $O5, B lance l annulation automatique)" "SELECT public.admin_resolve_incident_refund($I5, ktest.j(), 'Remboursement fictif')" "INSERT INTO ktest.res SELECT 'K2b', public.auto_cancel_overdue_transfers()"
q "SELECT ktest.v('K2b', 'annulation automatique : nombre de commandes annulees', (SELECT n::text FROM ktest.res WHERE k = 'K2b'), '0')"
q "SELECT ktest.v('K2b', 'commande $O5 annulee une seule fois par l admin, aucune facture', (SELECT status || '/' || cancelled_by || ' factures=' || (SELECT count(*) FROM public.invoices WHERE order_id = $O5) || ' auto=' || (SELECT count(*) FROM public.order_status_history WHERE order_id = $O5 AND note LIKE 'Annul_e automatiquement%') || ' liberations=' || (SELECT count(*) FROM public.stock_holds WHERE order_id = $O5 AND status = 'released') FROM public.orders WHERE id = $O5), 'cancelled/admin factures=0 auto=0 liberations=1')"
O6=$(q "SELECT ktest.commander('cliente2@recette.invalid', 'recette-bracelet-stock')")
q "UPDATE public.orders SET transfer_due_at = now() - interval '60 days' WHERE id = $O6" >/dev/null
pair "K2c (A annule automatiquement $O6, B ouvre un incident sur $O6 pendant ce temps)" "SELECT public.auto_cancel_overdue_transfers()" "SELECT public.admin_open_payment_incident($O6, 51.90, ktest.j(), 'stock_unavailable')"
q "SELECT ktest.v('K2c', 'commande $O6 annulee par le systeme, aucun incident cree', (SELECT status || '/' || cancelled_by || ' incidents=' || (SELECT count(*) FROM public.payment_incidents WHERE order_id = $O6) FROM public.orders WHERE id = $O6), 'cancelled/system incidents=0')"

echo; echo "===== K3 : deux reactivations simultanees sur la meme piece unique"
q "INSERT INTO public.products (slug, name, family, collection, energy, price, stock, is_unique) VALUES ('recette-pendentif-unique', 'Pendentif fictif (piece unique)', 'Colliers', 'Recette', 'Force', 75.00, 1, true)" >/dev/null
O7=$(q "SELECT ktest.commander('cliente1@recette.invalid', 'recette-pendentif-unique')")
q "SELECT ktest.adm(); SELECT public.admin_cancel_transfer_order($O7, 'customer_request', NULL)" >/dev/null
O8=$(q "SELECT ktest.commander('cliente2@recette.invalid', 'recette-pendentif-unique')")
q "SELECT ktest.adm(); SELECT public.admin_cancel_transfer_order($O8, 'customer_request', NULL)" >/dev/null
I7=$(q "SELECT ktest.ouvrir($O7, 'order_cancelled')"); I8=$(q "SELECT ktest.ouvrir($O8, 'order_cancelled')")
echo "commandes fictives annulees $O7 et $O8 sur le meme pendentif, incidents $I7 et $I8"
pair "K3" "SELECT public.admin_resolve_incident_confirm($I7)" "SELECT public.admin_resolve_incident_confirm($I8)"
q "SELECT ktest.v('K3', 'une seule commande payee, l autre annulee', (SELECT string_agg(status, ' ' ORDER BY id) FROM public.orders WHERE id IN ($O7, $O8)), 'paid cancelled')"
q "SELECT ktest.v('K3', 'piece : 1 seule reservation consommee, aucune active', (SELECT count(*) FILTER (WHERE h.status = 'consumed') || ' consommee ' || count(*) FILTER (WHERE h.status = 'active') || ' active' FROM public.product_holds h JOIN public.products p ON p.id = h.product_id WHERE p.slug = 'recette-pendentif-unique'), '1 consommee 0 active')"
q "SELECT ktest.v('K3', 'factures : 1 seule', (SELECT count(*)::text FROM public.invoices WHERE order_id IN ($O7, $O8)), '1')"
q "SELECT ktest.v('K3', 'incident de B toujours ouvert', (SELECT status FROM public.payment_incidents WHERE id = $I8), 'open')"

echo; echo "===== X2 : retour arriere avec un historique d incidents"
N0=$(q "SELECT count(*) FROM public.payment_incidents")
$B/psql.exe -X -w -q -v ON_ERROR_STOP=1 -d "$CK" -f "$REPO/sql/mp3_payment_incident_rollback.sql" > $T/x2.out 2>&1; XC=$?
echo "  sortie : $(tr -d '\r' < $T/x2.out | grep -E 'ERROR|ERREUR' | sed -E 's/^psql:[^ ]* //' | head -1) ; code psql=$XC (3 = arret sur erreur SQL)"
XR=$(grep -q MP3_INCIDENT_HISTORY_PRESENT $T/x2.out && echo refuse || echo non_refuse)
q "SELECT ktest.v('X2', 'refus MP3_INCIDENT_HISTORY_PRESENT et code 3', '$XR $XC', 'refuse 3')"
q "SELECT ktest.v('X2', 'rien supprime (incidents, trigger, 4 fonctions)', (SELECT count(*) FROM public.payment_incidents) || ' ' || (SELECT count(*) FROM pg_trigger WHERE tgname = 'orders_incident_guard') || ' ' || (SELECT count(*) FROM pg_proc WHERE proname IN ('admin_open_payment_incident','admin_resolve_incident_refund','admin_resolve_incident_confirm','admin_payment_incidents')), '$N0 1 4')"

echo; echo "== Suppression de la copie jetable"
qp "SELECT pg_terminate_backend(pid) FROM pg_stat_activity WHERE datname = 'zenoria_k' AND pid <> pg_backend_pid()" >/dev/null
qp "DROP DATABASE zenoria_k" && echo "zenoria_k supprimee"
echo "bases restantes : $(qp "SELECT string_agg(datname, ' ' ORDER BY datname) FROM pg_database")"
rm -rf "$T"
