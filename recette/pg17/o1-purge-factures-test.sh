#!/usr/bin/env bash
# Utilisation (Git Bash) : bash recette/pg17/o1-purge-factures-test.sh   (serveur de recette demarre au prealable)
# Zenoria O1 : purge des factures de test (sql/o1_test_invoices_purge_*.sql).
# Travaille UNIQUEMENT sur une copie jetable zenoria_o1 de zenoria_recette (donnees fictives), supprimee a la fin.
# Reproduit la situation de production : 28 anciennes factures de test FA- + 1 facture TEST-FA-, compteurs test=29 reel=0.
set -u
R=${ZENORIA_PG17:-$HOME/pg17-recette}
B=$R/pgsql/bin
REPO=$(git -C "$(dirname "$0")" rev-parse --show-toplevel)
SQL=$REPO/sql
export PGPASSFILE="$(cygpath -w "$R/secret/pgpass.conf")"; unset PGPASSWORD
CP="host=127.0.0.1 port=55432 user=recette_admin dbname=postgres connect_timeout=5"
CK="host=127.0.0.1 port=55432 user=recette_admin dbname=zenoria_o1 connect_timeout=5"
q()  { $B/psql.exe -X -w -A -t -q -v ON_ERROR_STOP=1 -d "$CK" -c "$1" 2>&1 | tr -d '\r' | sed -E 's/^psql:[^ ]* //'; }
qp() { $B/psql.exe -X -w -A -t -q -v ON_ERROR_STOP=1 -d "$CP" -c "$1" 2>&1 | tr -d '\r'; }
# fichier SQL precede d'un prefixe dans la meme session ; renvoie le code de sortie et le code d'erreur eventuel
run() {
  local out; out=$( { printf '%s\n' "$1"; cat "$2"; } | $B/psql.exe -X -w -A -t -q -v ON_ERROR_STOP=1 -d "$CK" 2>&1; echo "RC=${PIPESTATUS[1]}")
  local rc; rc=$(printf '%s\n' "$out" | grep -o 'RC=[0-9]*' | tail -1 | cut -d= -f2)
  local err; err=$(printf '%s\n' "$out" | grep -o 'ERREUR: *[A-Z0-9_]*\|ERROR: *[A-Z0-9_]*' | head -1 | sed -E 's/^(ERREUR|ERROR): *//')
  echo "rc=$rc${err:+ $err}"
}
OK=0; KO=0
v() { if [ "$3" = "$4" ]; then OK=$((OK+1)); echo "OK  $1 $2 : $3"; else KO=$((KO+1)); echo "KO  $1 $2 : $3  (attendu : $4)"; fi; }
ADM="SELECT set_config('request.jwt.claims', '{\"sub\":\"00000000-0000-4000-8000-00000000a001\",\"role\":\"authenticated\"}', false);"
# commande reelle payee fictive, puis tentative de facture (renvoie le numero ou le code d'erreur)
REAL="INSERT INTO public.orders (user_id, status, total, subtotal, is_test, payment_method, paid_at, shipping_full_name) VALUES ('00000000-0000-4000-8000-00000000c001', 'paid', 50, 50, false, 'card', now(), 'Cliente fictive') RETURNING id"
essai() { q "$ADM SELECT o1t.essai(\$x\$$1\$x\$)" | tail -1; }

echo "== Copie jetable"
qp "SELECT count(*) FROM pg_database WHERE datname = 'zenoria_o1'" | grep -qx 0 || { echo "ARRET : zenoria_o1 existe deja"; exit 1; }
qp "CREATE DATABASE zenoria_o1 TEMPLATE zenoria_recette" && echo "zenoria_o1 creee depuis zenoria_recette" || exit 1

echo "== Donnees fictives (situation de production reproduite)"
q "$(cat <<'SQL'
CREATE SCHEMA o1t;
CREATE FUNCTION o1t.essai(p_sql text) RETURNS text LANGUAGE plpgsql AS $$
-- l'essai est toujours annule (exception volontaire O1T_OK) : aucune trace en base
DECLARE r text; BEGIN EXECUTE p_sql INTO r; RAISE EXCEPTION 'O1T_OK %', r;
EXCEPTION WHEN OTHERS THEN
 IF SQLERRM LIKE 'O1T_OK %' THEN RETURN substr(SQLERRM, 8); END IF;
 RETURN 'ERREUR ' || split_part(SQLERRM, ':', 1); END $$;
DO $$
DECLARE y int := extract(year FROM now() AT TIME ZONE 'Europe/Paris')::int; o bigint; n int;
BEGIN
 FOR n IN 1..29 LOOP
   INSERT INTO public.orders (user_id, status, subtotal, total, is_test, payment_method, paid_at, shipping_full_name)
   VALUES ('00000000-0000-4000-8000-00000000c001', 'paid', 40 + n, 40 + n, true, 'card', now(), 'Cliente fictive') RETURNING id INTO o;
   INSERT INTO public.invoices (order_id, number, year, seq, issued_at, vat_applicable, subtotal_ht, vat_amount, shipping, discount,
                                total_ttc, customer_name, is_test, payment_method, paid_at)
   VALUES (o, CASE WHEN n < 29 THEN 'FA-' ELSE 'TEST-FA-' END || y || '-' || CASE WHEN n < 29 THEN '11' ELSE '12' END || '-' || lpad(n::text, 5, '0'),
           y, n, now(), false, 40 + n, 0, 0, 0, 40 + n, 'Cliente fictive', true, 'card', now());
 END LOOP;
 INSERT INTO public.invoice_counters (year, is_test, last_seq) VALUES (y, true, 29), (y, false, 0)
 ON CONFLICT (year, is_test) DO UPDATE SET last_seq = excluded.last_seq;
END $$;
CREATE TABLE o1t.avant AS SELECT * FROM public.invoices;
SQL
)"
v F1 "factures test / dont anciennes FA-" "$(q "SELECT count(*) || '/' || count(*) FILTER (WHERE number LIKE 'FA-%') FROM public.invoices WHERE is_test")" "29/28"
COMMANDES=$(q "SELECT count(*) FROM public.orders")
CPT="SELECT string_agg(year || CASE WHEN is_test THEN ' test=' ELSE ' reel=' END || last_seq, ', ' ORDER BY year, is_test) FROM public.invoice_counters"
CPT0=$(q "$CPT"); echo "    compteurs : $CPT0"

echo "== Avant purge"
v T01 "facture reelle bloquee par les anciennes FA-" "$(essai "WITH c AS ($REAL) SELECT (public.issue_invoice_for_order((SELECT id FROM c))).number")" "ERREUR LEGACY_TEST_INVOICES_PRESENT"
v T02 "purge refusee si virement actif" "$(run "BEGIN; UPDATE public.site_settings SET value = '{\"stripe_enabled\":false,\"transfer_enabled\":true}' WHERE key = 'payment_methods';" $SQL/o1_test_invoices_purge_apply.sql)" "rc=3 O1_PAYMENTS_NOT_SUSPENDED"
v T03 "purge refusee si mode Production ON" "$(run "BEGIN; UPDATE public.site_settings SET value = '{\"enabled\":true}' WHERE key = 'production_mode';" $SQL/o1_test_invoices_purge_apply.sql)" "rc=3 O1_MODE_NOT_OFF"
v T04 "purge refusee si une commande reelle existe" "$(run "BEGIN; $REAL;" $SQL/o1_test_invoices_purge_apply.sql)" "rc=3 O1_REAL_ORDERS_PRESENT"
v T05 "purge refusee si une facture reelle existe" "$(run "BEGIN; INSERT INTO public.invoices (order_id, number, year, seq, vat_applicable, subtotal_ht, total_ttc, customer_name, is_test) SELECT min(id), 'FA-2099-01-00001', 2099, 1, false, 1, 1, 'x', false FROM public.orders;" $SQL/o1_test_invoices_purge_apply.sql)" "rc=3 O1_REAL_INVOICES_PRESENT"
v T06 "refus sans effet (factures, sauvegarde, reglages)" "$(q "SELECT count(*) || ' ' || (to_regnamespace('o1_backup') IS NULL) || ' ' || (SELECT value::text FROM public.site_settings WHERE key = 'payment_methods') FROM public.invoices")" '29 true {"stripe_enabled": false, "transfer_enabled": false}'

echo "== Purge"
v T07 "purge executee" "$(run "" $SQL/o1_test_invoices_purge_apply.sql)" "rc=0"
v T08 "controle apres purge" "$(q "$(cat $SQL/o1_test_invoices_purge_checks.sql)" | cut -d'|' -f1-4)" "O1_PURGE_OK|29|0|0"
v T09 "sauvegarde identique aux factures d'origine" "$(q "SELECT NOT EXISTS (SELECT * FROM o1t.avant EXCEPT SELECT * FROM o1_backup.invoices) AND NOT EXISTS (SELECT * FROM o1_backup.invoices EXCEPT SELECT * FROM o1t.avant)")" "t"
v T10 "commandes et compteurs inchanges" "$(q "SELECT count(*) FROM public.orders") / $(q "$CPT")" "$COMMANDES / $CPT0"
v T11 "sauvegarde invisible pour anon et authenticated" "$(q "SELECT has_schema_privilege('anon','o1_backup','USAGE') OR has_schema_privilege('authenticated','o1_backup','USAGE') OR has_table_privilege('authenticated','o1_backup.invoices','SELECT')")" "f"
v T12 "seconde purge refusee" "$(run "" $SQL/o1_test_invoices_purge_apply.sql)" "rc=3 O1_ALREADY_APPLIED"

echo "== Apres purge (essais annules)"
MM=$(q "SELECT to_char(now() AT TIME ZONE 'Europe/Paris', 'YYYY-MM')")
v T13 "facture reelle possible, premier numero" "$(essai "WITH c AS ($REAL) SELECT (public.issue_invoice_for_order((SELECT id FROM c))).number")" "FA-$MM-00001"
v T14 "facture test d'une ancienne commande : suite du compteur test" "$(essai "SELECT (public.issue_invoice_for_order((SELECT min(order_id) FROM o1_backup.invoices))).number")" "TEST-FA-$MM-00030"
v T15 "essais sans trace" "$(q "SELECT count(*) FROM public.invoices") / $(q "$CPT")" "0 / $CPT0"

echo "== Retour arriere"
v T16 "retour refuse si conflit avec une facture recreee" "$(run "BEGIN; $ADM SELECT public.issue_invoice_for_order((SELECT min(order_id) FROM o1_backup.invoices));" $SQL/o1_test_invoices_purge_rollback.sql)" "rc=3 O1_ROLLBACK_CONFLICT"
v T17 "retour arriere execute" "$(run "" $SQL/o1_test_invoices_purge_rollback.sql)" "rc=0"
v T18 "factures restaurees a l'identique, sauvegarde supprimee" "$(q "SELECT NOT EXISTS (SELECT * FROM o1t.avant EXCEPT SELECT * FROM public.invoices) AND NOT EXISTS (SELECT * FROM public.invoices EXCEPT SELECT * FROM o1t.avant) AND to_regnamespace('o1_backup') IS NULL")" "t"
v T19 "compteurs inchanges apres retour" "$(q "$CPT")" "$CPT0"
v T20 "blocage de nouveau present apres retour" "$(essai "WITH c AS ($REAL) SELECT (public.issue_invoice_for_order((SELECT id FROM c))).number")" "ERREUR LEGACY_TEST_INVOICES_PRESENT"
v T21 "retour sans sauvegarde refuse" "$(run "" $SQL/o1_test_invoices_purge_rollback.sql)" "rc=3 O1_BACKUP_MISSING"

echo "== Nettoyage"
qp "DROP DATABASE zenoria_o1" && echo "zenoria_o1 supprimee"
echo "== Bilan : $OK OK / $KO KO"
[ "$KO" -eq 0 ]
