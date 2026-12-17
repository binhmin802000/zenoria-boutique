#!/usr/bin/env bash
# Utilisation (Git Bash) : bash recette/pg17/b1-bouton-mode.sh   (serveur de recette demarre au prealable)
# Zenoria B1 : fonction du bouton Mode Production / Test (sql/b1_production_mode_button_*.sql).
# Travaille UNIQUEMENT sur une copie jetable zenoria_b1 de zenoria_recette (donnees fictives), supprimee a la fin.
# Coordonnees bancaires et vendeur FICTIFS (IBAN d'exemple a cle valide, SIRET fictif).
set -u
R=${ZENORIA_PG17:-$HOME/pg17-recette}
B=$R/pgsql/bin
REPO=$(git -C "$(dirname "$0")" rev-parse --show-toplevel)
SQL=$REPO/sql
export PGPASSFILE="$(cygpath -w "$R/secret/pgpass.conf")"; unset PGPASSWORD
CP="host=127.0.0.1 port=55432 user=recette_admin dbname=postgres connect_timeout=5"
CK="host=127.0.0.1 port=55432 user=recette_admin dbname=zenoria_b1 connect_timeout=5"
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
ADM="SELECT set_config('request.jwt.claims', '{\"sub\":\"00000000-0000-4000-8000-00000000a001\",\"role\":\"authenticated\",\"email\":\"admin@recette.invalid\"}', false);"
CLI="SELECT set_config('request.jwt.claims', '{\"sub\":\"00000000-0000-4000-8000-00000000c001\",\"role\":\"authenticated\"}', false);"
essai() { q "${2:-} SELECT b1t.essai(\$x\$$1\$x\$)" | tail -1; }
# essai dans une transaction annulee, apres une preparation : dans_tx "<preparation>" "<appel>"
dans_tx() { q "BEGIN; $1; $ADM SELECT b1t.essai(\$x\$$2\$x\$); ROLLBACK;" | grep -v '^$' | tail -1; }
BOUTON() { echo "SELECT public.admin_set_production_mode($1)::text"; }
SUSP="UPDATE public.site_settings SET value = '{\"stripe_enabled\":false,\"transfer_enabled\":false}' WHERE key = 'payment_methods'"
IBAN=FR7630006000011234567890189
SNAP="SELECT md5(string_agg(key || '=' || value::text, ';' ORDER BY key)) FROM public.site_settings"
MODE="SELECT value->>'enabled' FROM public.site_settings WHERE key = 'production_mode'"

echo "== Copie jetable"
qp "SELECT count(*) FROM pg_database WHERE datname = 'zenoria_b1'" | grep -qx 0 || { echo "ARRET : zenoria_b1 existe deja"; exit 1; }
qp "CREATE DATABASE zenoria_b1 TEMPLATE zenoria_recette" && echo "zenoria_b1 creee depuis zenoria_recette" || exit 1

echo "== Donnees fictives"
q "$(cat <<SQL
CREATE SCHEMA b1t;
CREATE FUNCTION b1t.essai(p_sql text) RETURNS text LANGUAGE plpgsql AS \$\$
DECLARE r text; BEGIN EXECUTE p_sql INTO r; RAISE EXCEPTION 'B1T_OK %', coalesce(r, 'NULL');
EXCEPTION WHEN OTHERS THEN
 IF SQLERRM LIKE 'B1T_OK %' THEN RETURN substr(SQLERRM, 8); END IF;
 RETURN 'ERREUR ' || split_part(SQLERRM, ':', 1); END \$\$;
UPDATE public.site_settings SET value = '{"beneficiary":"ZENORIA FICTIVE","iban":"$IBAN","bic":"","delay_days":3,"grace_days":2}' WHERE key = 'bank_transfer';
INSERT INTO public.site_settings (key, value) VALUES ('bank_transfer_test', '{"beneficiary":"ZENORIA TEST","iban":"TEST-NON-UTILISABLE","bic":""}');
UPDATE public.site_settings SET value = value || '{"seller_name":"Zenoria Fictive","seller_address":"1 rue Fictive 13001 Marseille","seller_siret":"00000000000000"}' WHERE key = 'billing';
SQL
)"
v F1 "reglages de depart (mode Test, paiements coupes)" "$(q "$MODE") $(q "SELECT value::text FROM public.site_settings WHERE key = 'payment_methods'")" 'false {"stripe_enabled": false, "transfer_enabled": false}'

echo "== Installation"
v I01 "installation refusee sans le verrou O3" "$(run "" $SQL/b1_production_mode_button_apply.sql)" "rc=3 B1_O3_MISSING"
q "DELETE FROM public.orders WHERE is_test" >/dev/null
v I02 "prerequis : O3 applique (mode Production)" "$(run "" $SQL/o3_production_mode_on_apply.sql) $(q "$MODE")" "rc=0 true"
v I03 "installation B1" "$(run "" $SQL/b1_production_mode_button_apply.sql)" "rc=0"
v I04 "controle B1" "$(q "$(cat $SQL/b1_production_mode_button_checks.sql)")" "B1_BUTTON_OK|t|t|t|t|t|t|true"
v I05 "seconde installation refusee" "$(run "" $SQL/b1_production_mode_button_apply.sql)" "rc=3 B1_ALREADY_APPLIED"
v I06 "aucun reglage modifie par l'installation" "$(q "$MODE") $(q "SELECT value::text FROM public.site_settings WHERE key = 'payment_methods'")" 'true {"stripe_enabled": false, "transfer_enabled": false}'

echo "== Droits"
v D01 "visiteur (role anon) : appel refuse par PostgreSQL" "$(q "SET ROLE anon; SELECT public.admin_set_production_mode(false);" | grep -qiE '(permission denied|droit refus).*admin_set_production_mode' && echo refuse || echo accepte)" "refuse"
v D02 "visiteur (role anon) : pas de droit d'execution" "$(q "SELECT has_function_privilege('anon', 'public.admin_set_production_mode(boolean)', 'EXECUTE')")" "f"
v D03 "compte connecte non admin (cliente) refuse" "$(essai "$(BOUTON false)" "$CLI")" "ERREUR MODE_FORBIDDEN"
v D04 "sans identite (aucun jeton) refuse" "$(essai "$(BOUTON false)")" "ERREUR MODE_FORBIDDEN"

echo "== Depuis le mode Production"
v P01 "meme mode demande" "$(essai "$(BOUTON true)" "$ADM")" "ERREUR MODE_UNCHANGED"
v P02 "valeur absente (NULL)" "$(essai "$(BOUTON NULL)" "$ADM")" "ERREUR MODE_INVALID"
v P03 "virement actif : retour en Test refuse" "$(dans_tx "UPDATE public.site_settings SET value = '{\"stripe_enabled\":false,\"transfer_enabled\":true}' WHERE key = 'payment_methods'" "$(BOUTON false)")" "ERREUR MODE_PAYMENTS_NOT_SUSPENDED"
# Une vraie commande en attente de virement (virement ouvert le temps de la commande, puis recoupe)
q "UPDATE public.site_settings SET value = '{\"stripe_enabled\":false,\"transfer_enabled\":true}' WHERE key = 'payment_methods'" >/dev/null
O=$(q "$CLI SELECT (public.create_transfer_order('00000000-0000-4000-8000-00000000c001', 'cliente1@recette.invalid', jsonb_build_array(jsonb_build_object('product_id', 2, 'qty', 1, 'unit_price', p.price)), p.price, 0, CASE WHEN p.price >= 100 THEN 0 ELSE 6.90 END, p.price + CASE WHEN p.price >= 100 THEN 0 ELSE 6.90 END, NULL, 'Cliente Fictive', '3 rue Fictive', NULL, '13001', 'Marseille', NULL, false) ->> 'order_id') FROM public.products p WHERE p.id = 2" | tail -1)
q "$SUSP" >/dev/null
v P04 "vraie commande en attente creee" "$(q "SELECT status || ' is_test=' || is_test FROM public.orders WHERE id = $O")" "pending_transfer is_test=false"
L0=$(q "SELECT count(*) FROM public.site_settings_log WHERE key = 'production_mode'")
v P05 "retour en mode Test avec une vraie commande en attente (autorise)" "$(q "$ADM $(BOUTON false)" | tail -1)" '{"enabled": false}'
v P06 "mode effectivement Test" "$(q "$MODE")" "false"
v P07 "journal : une ligne, auteur admin" "$(q "SELECT count(*) - $L0 FROM public.site_settings_log WHERE key = 'production_mode'") $(q "SELECT (new_value->>'enabled') || ' ' || changed_by || ' ' || coalesce(changed_by_email, '-') FROM public.site_settings_log WHERE key = 'production_mode' ORDER BY id DESC LIMIT 1")" "1 false 00000000-0000-4000-8000-00000000a001 admin@recette.invalid"
v P08 "la vraie commande garde sa nature et les vraies coordonnees" "$(q "SELECT is_test FROM public.orders WHERE id = $O") $(q "$CLI SELECT (r->>'state') || ' ' || (r->>'is_test') || ' ' || ((r->>'iban') = '$IBAN') FROM public.customer_transfer_instructions($O) r" | tail -1)" "f ok false true"

echo "== Depuis le mode Test : refus du passage en Production (aucun effet)"
S0=$(q "$SNAP")
v T01 "commande en attente presente" "$(essai "$(BOUTON true)" "$ADM")" "ERREUR MODE_PENDING_ORDERS"
v T01b "annulation de la commande en attente (fonction admin)" "$(q "$ADM SELECT public.admin_cancel_transfer_order($O, 'not_received', NULL) IS NOT NULL" | tail -1) $(q "SELECT status FROM public.orders WHERE id = $O")" "t cancelled"
v T02 "carte active (mode Test)" "$(dans_tx "UPDATE public.site_settings SET value = '{\"stripe_enabled\":true,\"transfer_enabled\":false}' WHERE key = 'payment_methods'" "$(BOUTON true)")" "ERREUR MODE_PAYMENTS_NOT_SUSPENDED"
v T03 "virement actif (mode Test)" "$(dans_tx "UPDATE public.site_settings SET value = '{\"stripe_enabled\":false,\"transfer_enabled\":true}' WHERE key = 'payment_methods'" "$(BOUTON true)")" "ERREUR MODE_PAYMENTS_NOT_SUSPENDED"
v T04 "ancienne facture de test FA-" "$(dans_tx "INSERT INTO public.orders (user_id, status, total, subtotal, is_test, payment_method, shipping_full_name) VALUES ('00000000-0000-4000-8000-00000000c001', 'paid', 1, 1, true, 'card', 'x'); INSERT INTO public.invoices (order_id, number, year, seq, vat_applicable, subtotal_ht, total_ttc, customer_name, is_test) SELECT max(id), 'FA-2026-11-00001', 2026, 1, false, 1, 1, 'x', true FROM public.orders" "$(BOUTON true)")" "ERREUR MODE_LEGACY_TEST_INVOICES"
v T05 "IBAN reel invalide" "$(dans_tx "UPDATE public.site_settings SET value = jsonb_set(value, '{iban}', '\"FR7630006000011234567890188\"') WHERE key = 'bank_transfer'" "$(BOUTON true)")" "ERREUR MODE_BANK_NOT_READY"
v T06 "IBAN reel = IBAN fictif" "$(dans_tx "UPDATE public.site_settings SET value = jsonb_set(value, '{iban}', '\"TEST-NON-UTILISABLE\"') WHERE key = 'bank_transfer'" "$(BOUTON true)")" "ERREUR MODE_BANK_NOT_READY"
v T07 "delai de paiement 0 jour (deja refuse par une contrainte de la base)" "$(q "BEGIN; UPDATE public.site_settings SET value = jsonb_set(value, '{delay_days}', '0') WHERE key = 'bank_transfer'; ROLLBACK;" | grep -qiE 'check|contrainte' && echo refuse_par_la_base || echo accepte)" "refuse_par_la_base"
v T08 "delai de grace 31 jours (deja refuse par une contrainte de la base)" "$(q "BEGIN; UPDATE public.site_settings SET value = jsonb_set(value, '{grace_days}', '31') WHERE key = 'bank_transfer'; ROLLBACK;" | grep -qiE 'check|contrainte' && echo refuse_par_la_base || echo accepte)" "refuse_par_la_base"
v T09 "coordonnees fictives absentes" "$(dans_tx "DELETE FROM public.site_settings WHERE key = 'bank_transfer_test'" "$(BOUTON true)")" "ERREUR MODE_TEST_BANK_INVALID"
v T10 "SIRET vide" "$(dans_tx "UPDATE public.site_settings SET value = jsonb_set(value, '{seller_siret}', '\"\"') WHERE key = 'billing'" "$(BOUTON true)")" "ERREUR MODE_SELLER_INCOMPLETE"
v T11 "protection MP2 desactivee" "$(dans_tx "ALTER TABLE public.orders DISABLE TRIGGER mp2_orders_is_test_immutable" "$(BOUTON true)")" "ERREUR MODE_PROTECTIONS_MISSING"
v T12 "verrou carte O3 desactive" "$(dans_tx "ALTER TABLE public.site_settings DISABLE TRIGGER o3_payment_lock" "$(BOUTON true)")" "ERREUR MODE_PROTECTIONS_MISSING"
v T13 "reglage du mode illisible (deja refuse par une contrainte de la base)" "$(q "BEGIN; UPDATE public.site_settings SET value = '{\"enabled\":\"oui\"}' WHERE key = 'production_mode'; ROLLBACK;" | grep -qiE 'check|contrainte' && echo refuse_par_la_base || echo accepte)" "refuse_par_la_base"
v T14 "meme mode demande" "$(essai "$(BOUTON false)" "$ADM")" "ERREUR MODE_UNCHANGED"
v T15 "refus sans effet (reglages identiques, mode Test)" "$(q "$SNAP") $(q "$MODE")" "$S0 false"

echo "== Passage en Production par le bouton"
v B01 "passage en Production" "$(q "$ADM $(BOUTON true)" | tail -1)" '{"enabled": true}'
v B02 "controle O3 identique a la bascule par script" "$(q "$(cat $SQL/o3_production_mode_checks.sql)")" "O3_PRODUCTION_OK|t|t|f|t|t|t|t|t"
v B03 "journal : passage en Production par l'admin" "$(q "SELECT (new_value->>'enabled') || ' ' || changed_by FROM public.site_settings_log WHERE key = 'production_mode' ORDER BY id DESC LIMIT 1")" "true 00000000-0000-4000-8000-00000000a001"
v B04 "carte toujours verrouillee en Production" "$(essai "SELECT public.admin_set_payment_method('stripe_enabled', true)::text" "$ADM")" "ERREUR CARD_REQUIRES_STRIPE_PRODUCTION"
v B05 "virement reactivable apres la bascule" "$(q "$ADM SELECT public.admin_set_payment_method('transfer_enabled', true)::text" | tail -1)" '{"stripe_enabled": false, "transfer_enabled": true}'
v B06 "nouvelle commande = commande reelle" "$(q "$CLI SELECT (public.create_transfer_order('00000000-0000-4000-8000-00000000c001', 'cliente1@recette.invalid', jsonb_build_array(jsonb_build_object('product_id', 2, 'qty', 1, 'unit_price', p.price)), p.price, 0, CASE WHEN p.price >= 100 THEN 0 ELSE 6.90 END, p.price + CASE WHEN p.price >= 100 THEN 0 ELSE 6.90 END, NULL, 'Cliente Fictive', '3 rue Fictive', NULL, '13001', 'Marseille', NULL, false) ->> 'order_id') FROM public.products p WHERE p.id = 2" | tail -1 | xargs -I{} $B/psql.exe -X -w -A -t -q -d "$CK" -c "SELECT is_test FROM public.orders WHERE id = {}" | tr -d '\r')" "f"
v B07 "virement actif : bascule refusee" "$(essai "$(BOUTON false)" "$ADM")" "ERREUR MODE_PAYMENTS_NOT_SUSPENDED"
q "$SUSP" >/dev/null

echo "== Retour arriere B1"
v R01 "retour arriere execute" "$(run "" $SQL/b1_production_mode_button_rollback.sql)" "rc=0"
v R02 "fonction supprimee, mode et verrou inchanges" "$(q "SELECT to_regprocedure('public.admin_set_production_mode(boolean)') IS NULL") $(q "$MODE") $(q "SELECT count(*) FROM pg_trigger WHERE tgname = 'o3_payment_lock'")" "t true 1"
v R03 "controle B1 apres retour arriere" "$(q "$(cat $SQL/b1_production_mode_button_checks.sql)" | cut -d'|' -f1,2)" "B1_BUTTON_KO|f"
v R04 "second retour arriere refuse" "$(run "" $SQL/b1_production_mode_button_rollback.sql)" "rc=3 B1_NOT_APPLIED"
v R05 "reinstallation possible" "$(run "" $SQL/b1_production_mode_button_apply.sql) $(q "$(cat $SQL/b1_production_mode_button_checks.sql)" | cut -d'|' -f1)" "rc=0 B1_BUTTON_OK"

echo "== Nettoyage"
qp "DROP DATABASE zenoria_b1" && echo "zenoria_b1 supprimee"
echo "== Bilan : $OK OK / $KO KO"
[ "$KO" -eq 0 ]
