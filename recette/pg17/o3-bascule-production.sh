#!/usr/bin/env bash
# Utilisation (Git Bash) : bash recette/pg17/o3-bascule-production.sh   (serveur de recette demarre au prealable)
# Zenoria O3 : bascule en mode Production et verrou carte (sql/o3_*.sql).
# Travaille UNIQUEMENT sur une copie jetable zenoria_o3 de zenoria_recette (donnees fictives), supprimee a la fin.
# Coordonnees bancaires et vendeur FICTIFS (IBAN d'exemple a cle valide, SIRET fictif).
set -u
R=${ZENORIA_PG17:-$HOME/pg17-recette}
B=$R/pgsql/bin
REPO=$(git -C "$(dirname "$0")" rev-parse --show-toplevel)
SQL=$REPO/sql
export PGPASSFILE="$(cygpath -w "$R/secret/pgpass.conf")"; unset PGPASSWORD
CP="host=127.0.0.1 port=55432 user=recette_admin dbname=postgres connect_timeout=5"
CK="host=127.0.0.1 port=55432 user=recette_admin dbname=zenoria_o3 connect_timeout=5"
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
ADM="SELECT set_config('request.jwt.claims', '{\"sub\":\"00000000-0000-4000-8000-00000000a001\",\"role\":\"authenticated\"}', false);"
CLI="SELECT set_config('request.jwt.claims', '{\"sub\":\"00000000-0000-4000-8000-00000000c001\",\"role\":\"authenticated\"}', false);"
essai() { q "${2:-} SELECT o3t.essai(\$x\$$1\$x\$)" | tail -1; }
SUSP="UPDATE public.site_settings SET value = '{\"stripe_enabled\":false,\"transfer_enabled\":false}' WHERE key = 'payment_methods'"
IBAN=FR7630006000011234567890189

echo "== Copie jetable"
qp "SELECT count(*) FROM pg_database WHERE datname = 'zenoria_o3'" | grep -qx 0 || { echo "ARRET : zenoria_o3 existe deja"; exit 1; }
qp "CREATE DATABASE zenoria_o3 TEMPLATE zenoria_recette" && echo "zenoria_o3 creee depuis zenoria_recette" || exit 1

echo "== Donnees fictives"
q "$(cat <<SQL
CREATE SCHEMA o3t;
CREATE FUNCTION o3t.essai(p_sql text) RETURNS text LANGUAGE plpgsql AS \$\$
DECLARE r text; BEGIN EXECUTE p_sql INTO r; RAISE EXCEPTION 'O3T_OK %', coalesce(r, 'NULL');
EXCEPTION WHEN OTHERS THEN
 IF SQLERRM LIKE 'O3T_OK %' THEN RETURN substr(SQLERRM, 8); END IF;
 RETURN 'ERREUR ' || split_part(SQLERRM, ':', 1); END \$\$;
UPDATE public.site_settings SET value = '{"beneficiary":"ZENORIA FICTIVE","iban":"$IBAN","bic":"","delay_days":3,"grace_days":2}' WHERE key = 'bank_transfer';
INSERT INTO public.site_settings (key, value) VALUES ('bank_transfer_test', '{"beneficiary":"ZENORIA TEST","iban":"TEST-NON-UTILISABLE","bic":""}');
UPDATE public.site_settings SET value = value || '{"seller_name":"Zenoria Fictive","seller_address":"1 rue Fictive 13001 Marseille","seller_siret":"00000000000000"}' WHERE key = 'billing';
SQL
)"
v F1 "reglages fictifs (mode, paiements, test conforme)" "$(q "SELECT (SELECT value::text FROM public.site_settings WHERE key = 'production_mode') || ' ' || (SELECT value::text FROM public.site_settings WHERE key = 'payment_methods')")" '{"enabled": false} {"stripe_enabled": false, "transfer_enabled": false}'
SNAP="SELECT md5(string_agg(key || '=' || value::text, ';' ORDER BY key)) FROM public.site_settings"

echo "== Refus de la bascule (aucun effet)"
v T01 "commandes en attente presentes" "$(run "" $SQL/o3_production_mode_on_apply.sql)" "rc=3 O3_PENDING_ORDERS"
q "DELETE FROM public.orders WHERE is_test" >/dev/null
S0=$(q "$SNAP")
v T02 "virement actif" "$(run "BEGIN; UPDATE public.site_settings SET value = '{\"stripe_enabled\":false,\"transfer_enabled\":true}' WHERE key = 'payment_methods';" $SQL/o3_production_mode_on_apply.sql)" "rc=3 O3_PAYMENTS_NOT_SUSPENDED"
v T03 "carte active" "$(run "BEGIN; UPDATE public.site_settings SET value = '{\"stripe_enabled\":true,\"transfer_enabled\":false}' WHERE key = 'payment_methods';" $SQL/o3_production_mode_on_apply.sql)" "rc=3 O3_PAYMENTS_NOT_SUSPENDED"
v T04 "ancienne facture de test FA- (O1 pas fait)" "$(run "BEGIN; INSERT INTO public.orders (user_id, status, total, subtotal, is_test, payment_method, shipping_full_name) VALUES ('00000000-0000-4000-8000-00000000c001', 'paid', 1, 1, true, 'card', 'x'); INSERT INTO public.invoices (order_id, number, year, seq, vat_applicable, subtotal_ht, total_ttc, customer_name, is_test) SELECT max(id), 'FA-2026-11-00001', 2026, 1, false, 1, 1, 'x', true FROM public.orders;" $SQL/o3_production_mode_on_apply.sql)" "rc=3 O3_LEGACY_TEST_INVOICES"
v T05 "IBAN reel invalide" "$(run "BEGIN; UPDATE public.site_settings SET value = jsonb_set(value, '{iban}', '\"FR7630006000011234567890188\"') WHERE key = 'bank_transfer';" $SQL/o3_production_mode_on_apply.sql)" "rc=3 O3_BANK_NOT_READY"
v T06 "IBAN reel = IBAN fictif" "$(run "BEGIN; UPDATE public.site_settings SET value = jsonb_set(value, '{iban}', '\"TEST-NON-UTILISABLE\"') WHERE key = 'bank_transfer';" $SQL/o3_production_mode_on_apply.sql)" "rc=3 O3_BANK_NOT_READY"
v T07 "beneficiaire vide" "$(run "BEGIN; UPDATE public.site_settings SET value = jsonb_set(value, '{beneficiary}', '\"  \"') WHERE key = 'bank_transfer';" $SQL/o3_production_mode_on_apply.sql)" "rc=3 O3_BANK_NOT_READY"
v T08 "coordonnees fictives absentes" "$(run "BEGIN; DELETE FROM public.site_settings WHERE key = 'bank_transfer_test';" $SQL/o3_production_mode_on_apply.sql)" "rc=3 O3_TEST_BANK_INVALID"
v T09 "SIRET vide" "$(run "BEGIN; UPDATE public.site_settings SET value = jsonb_set(value, '{seller_siret}', '\"\"') WHERE key = 'billing';" $SQL/o3_production_mode_on_apply.sql)" "rc=3 O3_SELLER_INCOMPLETE"
v T10 "protection MP2 absente" "$(run "BEGIN; ALTER TABLE public.orders DISABLE TRIGGER mp2_orders_is_test_immutable;" $SQL/o3_production_mode_on_apply.sql)" "rc=3 O3_PROTECTIONS_MISSING"
v T11 "deja en Production" "$(run "BEGIN; UPDATE public.site_settings SET value = '{\"enabled\":true}' WHERE key = 'production_mode';" $SQL/o3_production_mode_on_apply.sql)" "rc=3 O3_MODE_NOT_OFF"
v T12 "refus sans effet (reglages identiques, pas de verrou)" "$(q "$SNAP") $(q "SELECT count(*) FROM pg_trigger WHERE tgname = 'o3_payment_lock'")" "$S0 0"

echo "== Bascule"
v T13 "bascule executee" "$(run "" $SQL/o3_production_mode_on_apply.sql)" "rc=0"
v T14 "controle apres bascule" "$(q "$(cat $SQL/o3_production_mode_checks.sql)")" "O3_PRODUCTION_OK|t|t|f|t|t|t|t|t"
v T15 "bascule journalisee (cle production_mode)" "$(q "SELECT count(*) > 0 FROM public.site_settings_log WHERE key = 'production_mode' AND (new_value->>'enabled') = 'true'")" "t"
v T16 "seconde bascule refusee" "$(run "" $SQL/o3_production_mode_on_apply.sql)" "rc=3 O3_MODE_NOT_OFF"

echo "== Verrou carte en mode Production"
v T17 "activer la carte (interrupteur admin)" "$(essai "SELECT public.admin_set_payment_method('stripe_enabled', true)::text" "$ADM")" "ERREUR CARD_REQUIRES_STRIPE_PRODUCTION"
v T18 "activer la carte (ecriture directe, upsert du navigateur)" "$(essai "INSERT INTO public.site_settings (key, value) VALUES ('payment_methods', '{\"stripe_enabled\":true,\"transfer_enabled\":false}') ON CONFLICT (key) DO UPDATE SET value = excluded.value RETURNING key")" "ERREUR CARD_REQUIRES_STRIPE_PRODUCTION"
v T19 "supprimer le reglage des moyens de paiement" "$(essai "DELETE FROM public.site_settings WHERE key = 'payment_methods' RETURNING key")" "ERREUR SETTING_REQUIRED"
v T20 "supprimer le mode Production" "$(essai "DELETE FROM public.site_settings WHERE key = 'production_mode' RETURNING key")" "ERREUR SETTING_REQUIRED"
v T21 "renommer le reglage des moyens de paiement" "$(essai "UPDATE public.site_settings SET key = 'payment_methods_x' WHERE key = 'payment_methods' RETURNING key")" "ERREUR SETTING_REQUIRED"
v T22 "autres reglages modifiables (livraison)" "$(essai "UPDATE public.site_settings SET value = value WHERE key = 'shipping' RETURNING key")" "shipping"
v T23 "activer le virement (autorise, coordonnees reelles valides)" "$(q "$ADM SELECT public.admin_set_payment_method('transfer_enabled', true)::text" | tail -1)" '{"stripe_enabled": false, "transfer_enabled": true}'

echo "== Parcours reel par virement (copie jetable)"
v T24 "commande qui se dit test refusee" "$(essai "SELECT (public.create_transfer_order('00000000-0000-4000-8000-00000000c001', 'cliente1@recette.invalid', jsonb_build_array(jsonb_build_object('product_id', 2, 'qty', 1, 'unit_price', p.price)), p.price, 0, CASE WHEN p.price >= 100 THEN 0 ELSE 6.90 END, p.price + CASE WHEN p.price >= 100 THEN 0 ELSE 6.90 END, NULL, 'Cliente Fictive', '3 rue Fictive', NULL, '13001', 'Marseille', NULL, true) ->> 'order_id') FROM public.products p WHERE p.id = 2" "$CLI")" "ERREUR PRODUCTION_MODE_CHANGED"
OFULL=$(q "$CLI SELECT (public.create_transfer_order('00000000-0000-4000-8000-00000000c001', 'cliente1@recette.invalid', jsonb_build_array(jsonb_build_object('product_id', 2, 'qty', 1, 'unit_price', p.price)), p.price, 0, CASE WHEN p.price >= 100 THEN 0 ELSE 6.90 END, p.price + CASE WHEN p.price >= 100 THEN 0 ELSE 6.90 END, NULL, 'Cliente Fictive', '3 rue Fictive', NULL, '13001', 'Marseille', NULL, false) ->> 'order_id') FROM public.products p WHERE p.id = 2")
O=$(echo "$OFULL" | tail -1)
v T25 "commande reelle creee" "$(q "SELECT status || ' is_test=' || is_test FROM public.orders WHERE id = $O")" "pending_transfer is_test=false"
v T26 "coordonnees remises au client = coordonnees reelles" "$(q "$CLI SELECT (r->>'state') || ' ' || (r->>'is_test') || ' ' || ((r->>'iban') = '$IBAN') || ' ' || (r->>'beneficiary') FROM public.customer_transfer_instructions($O) r" | tail -1)" "ok false true ZENORIA FICTIVE"
TOT=$(q "SELECT total FROM public.orders WHERE id = $O")
v T27 "reception confirmee : premiere facture reelle" "$(q "$ADM SELECT public.admin_confirm_transfer($O, $TOT, (now() AT TIME ZONE 'Europe/Paris')::date, NULL) ->> 'invoice_number'" | tail -1)" "FA-$(q "SELECT to_char(now() AT TIME ZONE 'Europe/Paris', 'YYYY-MM')")-00001"
v T28 "classement de la commande non modifiable" "$(essai "UPDATE public.orders SET is_test = true WHERE id = $O RETURNING id")" "ERREUR IS_TEST_IMMUTABLE"

echo "== Retour en mode Test"
v T29 "retour refuse si paiements actifs" "$(run "" $SQL/o3_production_mode_off_rollback.sql)" "rc=3 O3_PAYMENTS_NOT_SUSPENDED"
q "$SUSP" >/dev/null
v T30 "retour en mode Test execute" "$(run "" $SQL/o3_production_mode_off_rollback.sql)" "rc=0"
v T31 "commande et facture reelles inchangees" "$(q "SELECT o.is_test || ' ' || o.status || ' ' || (i.number LIKE 'FA-%') FROM public.orders o JOIN public.invoices i ON i.order_id = o.id WHERE o.id = $O")" "false paid true"
v T32 "mode Test : carte activable (cle de test)" "$(essai "SELECT public.admin_set_payment_method('stripe_enabled', true)::text" "$ADM")" '{"stripe_enabled": true, "transfer_enabled": false}'
v T33 "mode Test : passer en Production avec la carte active refuse" "$(q "BEGIN; UPDATE public.site_settings SET value = '{\"stripe_enabled\":true,\"transfer_enabled\":false}' WHERE key = 'payment_methods'; SELECT o3t.essai(\$x\$UPDATE public.site_settings SET value = '{\"enabled\":true}' WHERE key = 'production_mode' RETURNING key\$x\$); ROLLBACK;" | grep -v '^$' | tail -1)" "ERREUR CARD_REQUIRES_STRIPE_PRODUCTION"
v T34 "mode Test : suppression toujours refusee" "$(essai "DELETE FROM public.site_settings WHERE key = 'payment_methods' RETURNING key")" "ERREUR SETTING_REQUIRED"

echo "== Retrait du verrou (incident seulement)"
v T35 "retrait refuse en mode Production" "$(run "BEGIN; UPDATE public.site_settings SET value = '{\"enabled\":true}' WHERE key = 'production_mode';" $SQL/o3_payment_lock_rollback.sql)" "rc=3 O3_MODE_NOT_OFF"
v T36 "retrait du verrou en mode Test" "$(run "" $SQL/o3_payment_lock_rollback.sql)" "rc=0"
v T37 "verrou et fonction supprimes" "$(q "SELECT count(*) FROM pg_trigger WHERE tgname = 'o3_payment_lock'")/$(q "SELECT count(*) FROM pg_proc WHERE proname = 'o3_payment_lock'")" "0/0"
q "$SUSP" >/dev/null
v T38 "nouvelle bascule possible apres retrait (verrou reinstalle)" "$(run "" $SQL/o3_production_mode_on_apply.sql) $(q "SELECT count(*) FROM pg_trigger WHERE tgname = 'o3_payment_lock'")" "rc=0 1"

echo "== Nettoyage"
qp "DROP DATABASE zenoria_o3" && echo "zenoria_o3 supprimee"
echo "== Bilan : $OK OK / $KO KO"
[ "$KO" -eq 0 ]
