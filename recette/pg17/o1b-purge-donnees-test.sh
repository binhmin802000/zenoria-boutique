#!/usr/bin/env bash
# Utilisation (Git Bash) : bash recette/pg17/o1b-purge-donnees-test.sh   (serveur de recette demarre au prealable)
# Zenoria O1b : purge des donnees de test (sql/o1b_test_data_*.sql).
# Travaille UNIQUEMENT sur une copie jetable zenoria_o1b de zenoria_recette (donnees fictives), supprimee a la fin.
# Donnees fictives ajoutees : commande de test payee avec stock consomme, piece unique vendue, remise en vente,
# historique, avis publies, demandes RGPD, favoris (a conserver).
set -u
R=${ZENORIA_PG17:-$HOME/pg17-recette}
B=$R/pgsql/bin
REPO=$(git -C "$(dirname "$0")" rev-parse --show-toplevel)
SQL=$REPO/sql
export PGPASSFILE="$(cygpath -w "$R/secret/pgpass.conf")"; unset PGPASSWORD
CP="host=127.0.0.1 port=55432 user=recette_admin dbname=postgres connect_timeout=5"
CK="host=127.0.0.1 port=55432 user=recette_admin dbname=zenoria_o1b connect_timeout=5"
q()  { $B/psql.exe -X -w -A -t -q -v ON_ERROR_STOP=1 -d "$CK" -c "$1" 2>&1 | tr -d '\r' | sed -E 's/^psql:[^ ]* //'; }
qp() { $B/psql.exe -X -w -A -t -q -v ON_ERROR_STOP=1 -d "$CP" -c "$1" 2>&1 | tr -d '\r'; }
run() {
  local out; out=$( { printf '%s\n' "$1"; cat "$2"; } | $B/psql.exe -X -w -A -t -q -v ON_ERROR_STOP=1 -d "$CK" 2>&1; echo "RC=${PIPESTATUS[1]}")
  local rc; rc=$(printf '%s\n' "$out" | grep -o 'RC=[0-9]*' | tail -1 | cut -d= -f2)
  local err; err=$(printf '%s\n' "$out" | grep -o 'ERREUR: *[A-Z0-9_]*\|ERROR: *[A-Z0-9_]*' | head -1 | sed -E 's/^(ERREUR|ERROR): *//')
  echo "rc=$rc${err:+ $err}"
}
OK=0; KO=0
v() { if [ "$3" = "$4" ]; then OK=$((OK+1)); echo "OK  $1 $2 : $3"; else KO=$((KO+1)); echo "KO  $1 $2 : $3  (attendu : $4)"; fi; }
C1="'00000000-0000-4000-8000-00000000c001'"
NEWORDER="INSERT INTO public.orders (user_id, status, total, subtotal, is_test, payment_method, shipping_full_name) VALUES ($C1, 'pending', 10, 10, false, 'card', 'Cliente fictive') RETURNING id"
TABLES="orders order_items order_status_history product_holds stock_holds order_item_relists reviews data_requests"
same() { q "SELECT o1bt.same('$1', '$2')"; }
nextid() { local s; s=$(q "SELECT pg_get_serial_sequence('public.orders', 'id')"); q "SELECT CASE WHEN is_called THEN last_value + 1 ELSE last_value END FROM $s"; }

echo "== Copie jetable"
qp "SELECT count(*) FROM pg_database WHERE datname = 'zenoria_o1b'" | grep -qx 0 || { echo "ARRET : zenoria_o1b existe deja"; exit 1; }
qp "CREATE DATABASE zenoria_o1b TEMPLATE zenoria_recette" && echo "zenoria_o1b creee depuis zenoria_recette" || exit 1

echo "== Donnees fictives"
q "$(cat <<'SQL'
CREATE SCHEMA o1bt;
CREATE FUNCTION o1bt.same(a text, b text) RETURNS boolean LANGUAGE plpgsql AS $$
DECLARE r boolean; BEGIN
 EXECUTE format('SELECT NOT EXISTS (SELECT * FROM %s EXCEPT SELECT * FROM %s) AND NOT EXISTS (SELECT * FROM %s EXCEPT SELECT * FROM %s)', a, b, b, a) INTO r;
 RETURN r; END $$;
DO $$
DECLARE o bigint; sh bigint;
BEGIN
 -- commande de test payee : 2 bracelets (stock 5 -> 3) et la bague unique (vendue)
 INSERT INTO public.orders (user_id, status, subtotal, total, is_test, payment_method, paid_at, shipping_full_name)
 VALUES ('00000000-0000-4000-8000-00000000c001', 'delivered', 120, 120, true, 'card', now() - interval '20 days', 'Cliente fictive') RETURNING id INTO o;
 INSERT INTO public.order_items (order_id, product_id, product_name, product_price, qty) VALUES (o, 2, 'Bracelet recette', 30, 2), (o, 1, 'Bague recette', 60, 1);
 INSERT INTO public.order_status_history (order_id, status, changed_at, note, customer_visible)
 VALUES (o, 'paid', now() - interval '20 days', 'note fictive', true), (o, 'delivered', now() - interval '15 days', NULL, true);
 INSERT INTO public.stock_holds (product_id, order_id, qty, status) VALUES (2, o, 2, 'consumed') RETURNING id INTO sh;
 UPDATE public.products SET stock = 3 WHERE id = 2;
 UPDATE public.product_holds SET status = 'released', released_at = now(), release_reason = 'recette' WHERE product_id = 1;
 INSERT INTO public.product_holds (product_id, order_id, status) VALUES (1, o, 'consumed');
 INSERT INTO public.order_item_relists (order_id, product_id, stock_hold_id, qty, note, actor_email)
 VALUES (o, 2, sh, 1, 'remise fictive', 'admin@recette.invalid');
 INSERT INTO public.reviews (order_id, product_id, user_id, rating, display_name, order_date, status, is_test, published_at)
 VALUES (o, 2, '00000000-0000-4000-8000-00000000c001', 5, 'Cliente R.', now() - interval '20 days', 'published', true, now()),
        (o, 1, '00000000-0000-4000-8000-00000000c001', 4, 'Cliente R.', now() - interval '20 days', 'published', true, now());
 INSERT INTO public.data_requests (user_id, type) VALUES ('00000000-0000-4000-8000-00000000c001', 'export'), ('00000000-0000-4000-8000-00000000c002', 'deletion');
 INSERT INTO public.customer_favorites (user_id, product_id) VALUES ('00000000-0000-4000-8000-00000000c001', 2), ('00000000-0000-4000-8000-00000000c002', 4);
END $$;
SQL
)"
for t in $TABLES products customer_favorites; do q "CREATE TABLE o1bt.$t AS SELECT * FROM public.$t"; done
q "CREATE TABLE o1bt.users AS SELECT id, email FROM auth.users"
v F1 "commandes / avis / demandes RGPD / favoris" "$(q "SELECT (SELECT count(*) FROM public.orders) || '/' || (SELECT count(*) FROM public.reviews) || '/' || (SELECT count(*) FROM public.data_requests) || '/' || (SELECT count(*) FROM public.customer_favorites)")" "4/2/2/2"
MAXID=$(q "SELECT max(id) FROM public.orders")

echo "== Liste du stock (lecture seule)"
v S1 "liste du stock" "$(q "$(cat $SQL/o1b_test_data_stock_list.sql)" | tr '\n' ' ' | sed 's/ $//')" "1|Bague fictive (piece unique)|piece unique|t|1|0||redevient disponible 2|Bracelet fictif (stock 5)|normal|t|3|2|5|a verifier"

echo "== Refus (aucun effet)"
v T01 "refus si virement actif" "$(run "BEGIN; UPDATE public.site_settings SET value = '{\"stripe_enabled\":false,\"transfer_enabled\":true}' WHERE key = 'payment_methods';" $SQL/o1b_test_data_purge_apply.sql)" "rc=3 O1B_PAYMENTS_NOT_SUSPENDED"
v T02 "refus si mode Production ON" "$(run "BEGIN; UPDATE public.site_settings SET value = '{\"enabled\":true}' WHERE key = 'production_mode';" $SQL/o1b_test_data_purge_apply.sql)" "rc=3 O1B_MODE_NOT_OFF"
v T03 "refus si O1 pas fait (facture presente)" "$(run "BEGIN; INSERT INTO public.invoices (order_id, number, year, seq, vat_applicable, subtotal_ht, total_ttc, customer_name, is_test) VALUES ($MAXID, 'TEST-FA-2026-12-00001', 2026, 1, false, 1, 1, 'x', true);" $SQL/o1b_test_data_purge_apply.sql)" "rc=3 O1B_INVOICES_PRESENT"
v T04 "refus si commande reelle" "$(run "BEGIN; $NEWORDER;" $SQL/o1b_test_data_purge_apply.sql)" "rc=3 O1B_REAL_ORDERS_PRESENT"
v T05 "refus si avis reel" "$(run "BEGIN; INSERT INTO public.reviews (order_id, product_id, user_id, rating, display_name, order_date, status, is_test) VALUES ($MAXID, 4, $C1, 5, 'x', now(), 'pending', false);" $SQL/o1b_test_data_purge_apply.sql)" "rc=3 O1B_REAL_REVIEWS_PRESENT"
v T06 "refus si incident d'encaissement" "$(run "BEGIN; INSERT INTO public.payment_incidents (order_id, amount, received_on, reason, note) SELECT $MAXID, 10, current_date, 'other', 'x';" $SQL/o1b_test_data_purge_apply.sql)" "rc=3 O1B_INCIDENTS_PRESENT"
RES=""; for t in $TABLES products customer_favorites; do RES="$RES$(same public.$t o1bt.$t)"; done
v T07 "refus sans effet (10 tables identiques, pas de sauvegarde)" "$RES $(q "SELECT to_regnamespace('o1b_backup') IS NULL")" "tttttttttt t"
NEXT0=$(nextid)

echo "== Purge"
v T08 "purge executee" "$(run "" $SQL/o1b_test_data_purge_apply.sql)" "rc=0"
v T09 "controle apres purge" "$(q "$(cat $SQL/o1b_test_data_purge_checks.sql)")" "O1B_PURGE_OK|4|2|2|0|t|3|2|4"
RES=""; for t in $TABLES; do RES="$RES$(same o1b_backup.$t o1bt.$t)"; done
v T10 "sauvegarde identique (8 tables)" "$RES" "tttttttt"
v T11 "conserves : produits et stock, favoris, comptes" "$(same public.products o1bt.products)$(same public.customer_favorites o1bt.customer_favorites)$(q "SELECT o1bt.same('(SELECT id, email FROM auth.users) u', 'o1bt.users')")" "ttt"
v T12 "pieces uniques de nouveau disponibles" "$(q "SELECT string_agg(id || '=' || state, ',' ORDER BY id) FROM public.public_piece_states() AS s(id, state)")" "1=available,3=available"
v T13 "sauvegarde invisible pour anon et authenticated" "$(q "SELECT has_schema_privilege('anon','o1b_backup','USAGE') OR has_schema_privilege('authenticated','o1b_backup','USAGE') OR has_table_privilege('authenticated','o1b_backup.orders','SELECT')")" "f"
v T14 "seconde purge refusee" "$(run "" $SQL/o1b_test_data_purge_apply.sql)" "rc=3 O1B_ALREADY_APPLIED"

echo "== Retour arriere"
v T15 "retour refuse si une commande a ete creee depuis" "$(run "BEGIN; $NEWORDER;" $SQL/o1b_test_data_purge_rollback.sql)" "rc=3 O1B_ROLLBACK_NEW_ORDERS"
v T16 "retour arriere execute" "$(run "" $SQL/o1b_test_data_purge_rollback.sql)" "rc=0"
RES=""; for t in $TABLES products customer_favorites; do RES="$RES$(same public.$t o1bt.$t)"; done
v T17 "donnees restaurees a l'identique (10 tables), sauvegarde supprimee" "$RES $(q "SELECT to_regnamespace('o1b_backup') IS NULL")" "tttttttttt t"
v T18 "numerotation reprise apres le plus grand numero" "$(nextid)" "$((MAXID+1))"
v T19 "bague de nouveau vendue apres retour" "$(q "SELECT state FROM public.public_piece_states() AS s(id, state) WHERE id = 1")" "sold"
v T20 "retour sans sauvegarde refuse" "$(run "" $SQL/o1b_test_data_purge_rollback.sql)" "rc=3 O1B_BACKUP_MISSING"

echo "== Nouvelle purge puis premiere commande"
v T21 "purge apres retour arriere" "$(run "" $SQL/o1b_test_data_purge_apply.sql)" "rc=0"
v T22 "premiere commande creee = n 1" "$(q "$NEWORDER")" "1"

echo "== Nettoyage"
qp "DROP DATABASE zenoria_o1b" && echo "zenoria_o1b supprimee"
echo "== Bilan : $OK OK / $KO KO"
[ "$KO" -eq 0 ]
