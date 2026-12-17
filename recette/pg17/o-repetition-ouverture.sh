#!/usr/bin/env bash
# Utilisation (Git Bash) : bash recette/pg17/o-repetition-ouverture.sh   (serveur de recette demarre au prealable)
# Zenoria : repetition complete de la fenetre de maintenance d'ouverture, dans l'ordre reel :
#   paiements suspendus -> liste du stock -> O1 -> O1b -> correction du stock -> O3 -> virement reactive
#   -> retour arriere complet (O3, O1b, O1) et comparaison avec l'etat de depart
#   -> nouvelle ouverture -> premiere vraie commande n 1 et facture FA-AAAA-MM-00001.
# Travaille UNIQUEMENT sur une copie jetable zenoria_rep de zenoria_recette (donnees fictives), supprimee a la fin.
# Les scripts O1/O1b sont lus sur leur branche (lot-o1-purge-factures-test) sans modifier Git.
set -u
R=${ZENORIA_PG17:-$HOME/pg17-recette}
B=$R/pgsql/bin
REPO=$(git -C "$(dirname "$0")" rev-parse --show-toplevel)
O1BR=${ZENORIA_O1_BRANCH:-lot-o1-purge-factures-test}
export PGPASSFILE="$(cygpath -w "$R/secret/pgpass.conf")"; unset PGPASSWORD
CP="host=127.0.0.1 port=55432 user=recette_admin dbname=postgres connect_timeout=5"
CK="host=127.0.0.1 port=55432 user=recette_admin dbname=zenoria_rep connect_timeout=5"
T=$(mktemp -d)
for f in o1_test_invoices_purge_apply o1_test_invoices_purge_checks o1_test_invoices_purge_rollback \
         o1b_test_data_stock_list o1b_test_data_purge_apply o1b_test_data_purge_checks o1b_test_data_purge_rollback; do
  git -C "$REPO" show "$O1BR:sql/$f.sql" > "$T/$f.sql" || { echo "ARRET : $f.sql introuvable sur $O1BR"; exit 1; }
done
for f in o3_production_mode_on_apply o3_production_mode_checks o3_production_mode_off_rollback; do cp "$REPO/sql/$f.sql" "$T/$f.sql"; done
echo "scripts : O1/O1b depuis $O1BR ($(git -C "$REPO" rev-parse --short "$O1BR")), O3 depuis $(git -C "$REPO" branch --show-current) ($(git -C "$REPO" rev-parse --short HEAD))"
q()  { $B/psql.exe -X -w -A -t -q -v ON_ERROR_STOP=1 -d "$CK" -c "$1" 2>&1 | tr -d '\r' | sed -E 's/^psql:[^ ]* //'; }
qp() { $B/psql.exe -X -w -A -t -q -v ON_ERROR_STOP=1 -d "$CP" -c "$1" 2>&1 | tr -d '\r'; }
run() {
  local out; out=$($B/psql.exe -X -w -A -t -q -v ON_ERROR_STOP=1 -d "$CK" -f "$T/$1.sql" 2>&1; echo "RC=$?")
  local rc; rc=$(printf '%s\n' "$out" | grep -o 'RC=[0-9]*' | tail -1 | cut -d= -f2)
  local err; err=$(printf '%s\n' "$out" | tr -d '\r' | grep -o 'ERREUR: *[A-Z0-9_]*\|ERROR: *[A-Z0-9_]*' | head -1 | sed -E 's/^(ERREUR|ERROR): *//')
  echo "rc=$rc${err:+ $err}"
}
OK=0; KO=0
v() { if [ "$3" = "$4" ]; then OK=$((OK+1)); echo "OK  $1 $2 : $3"; else KO=$((KO+1)); echo "KO  $1 $2 : $3  (attendu : $4)"; fi; }
ADM="SELECT set_config('request.jwt.claims', '{\"sub\":\"00000000-0000-4000-8000-00000000a001\",\"role\":\"authenticated\"}', false);"
CLI="SELECT set_config('request.jwt.claims', '{\"sub\":\"00000000-0000-4000-8000-00000000c001\",\"role\":\"authenticated\"}', false);"
IBAN=FR7630006000011234567890189
MM=""
TABLES="orders order_items order_status_history product_holds stock_holds order_item_relists reviews data_requests invoices"
snap() { local r=""; for t in $TABLES; do r="$r $(q "SELECT md5(coalesce(string_agg(x::text, '|' ORDER BY x.id), '')) FROM public.$t x" | cut -c1-8)"; done; echo "$r"; }
counts() { q "SELECT (SELECT count(*) FROM public.orders) || '/' || (SELECT count(*) FROM public.invoices) || '/' || (SELECT count(*) FROM public.reviews) || '/' || (SELECT count(*) FROM public.data_requests) || '/' || (SELECT count(*) FROM public.customer_favorites)"; }
setpay() { q "$ADM SELECT public.admin_set_payment_method('$1', $2)::text" | tail -1; }

echo "== Copie jetable"
qp "SELECT count(*) FROM pg_database WHERE datname = 'zenoria_rep'" | grep -qx 0 || { echo "ARRET : zenoria_rep existe deja"; exit 1; }
qp "CREATE DATABASE zenoria_rep TEMPLATE zenoria_recette" && echo "zenoria_rep creee depuis zenoria_recette" || exit 1

echo "== Etat de depart fictif, a l'image de la production (mode Test, virement actif, carte coupee)"
q "$(cat <<SQL
DELETE FROM public.orders WHERE is_test;
UPDATE public.site_settings SET value = '{"beneficiary":"ZENORIA FICTIVE","iban":"$IBAN","bic":"","delay_days":3,"grace_days":2}' WHERE key = 'bank_transfer';
INSERT INTO public.site_settings (key, value) VALUES ('bank_transfer_test', '{"beneficiary":"ZENORIA TEST","iban":"TEST-NON-UTILISABLE","bic":""}');
UPDATE public.site_settings SET value = value || '{"seller_name":"Zenoria Fictive","seller_address":"1 rue Fictive 13001 Marseille","seller_siret":"00000000000000"}' WHERE key = 'billing';
UPDATE public.site_settings SET value = '{"stripe_enabled":false,"transfer_enabled":true}' WHERE key = 'payment_methods';
DO \$\$
DECLARE y int := extract(year FROM now() AT TIME ZONE 'Europe/Paris')::int; o bigint; n int; sh bigint;
BEGIN
 -- commande de test livree : 2 bracelets (stock 5 -> 3), la bague unique vendue, historique, remise en vente, 2 avis publies
 INSERT INTO public.orders (user_id, status, subtotal, total, is_test, payment_method, paid_at, shipping_full_name)
 VALUES ('00000000-0000-4000-8000-00000000c001', 'delivered', 120, 120, true, 'card', now() - interval '20 days', 'Cliente fictive') RETURNING id INTO o;
 INSERT INTO public.order_items (order_id, product_id, product_name, product_price, qty) VALUES (o, 2, 'Bracelet', 30, 2), (o, 1, 'Bague', 60, 1);
 INSERT INTO public.order_status_history (order_id, status, changed_at, note, customer_visible) VALUES (o, 'paid', now() - interval '20 days', 'note fictive', true);
 INSERT INTO public.stock_holds (product_id, order_id, qty, status) VALUES (2, o, 2, 'consumed') RETURNING id INTO sh;
 UPDATE public.products SET stock = 3 WHERE id = 2;
 INSERT INTO public.product_holds (product_id, order_id, status) VALUES (1, o, 'consumed');
 INSERT INTO public.order_item_relists (order_id, product_id, stock_hold_id, qty, note, actor_email) VALUES (o, 2, sh, 1, 'remise fictive', 'admin@recette.invalid');
 INSERT INTO public.reviews (order_id, product_id, user_id, rating, display_name, order_date, status, is_test, published_at)
 VALUES (o, 2, '00000000-0000-4000-8000-00000000c001', 5, 'Cliente R.', now() - interval '20 days', 'published', true, now()),
        (o, 1, '00000000-0000-4000-8000-00000000c001', 4, 'Cliente R.', now() - interval '20 days', 'published', true, now());
 -- 29 commandes de test payees et facturees : 28 anciennes FA- (avant MP8) et 1 TEST-FA-
 FOR n IN 1..29 LOOP
   INSERT INTO public.orders (user_id, status, subtotal, total, is_test, payment_method, paid_at, shipping_full_name)
   VALUES ('00000000-0000-4000-8000-00000000c002', 'paid', 40 + n, 40 + n, true, 'card', now(), 'Cliente fictive') RETURNING id INTO o;
   INSERT INTO public.invoices (order_id, number, year, seq, issued_at, vat_applicable, subtotal_ht, vat_amount, shipping, discount, total_ttc, customer_name, is_test, payment_method, paid_at)
   VALUES (o, CASE WHEN n < 29 THEN 'FA-' ELSE 'TEST-FA-' END || y || '-' || CASE WHEN n < 29 THEN '11' ELSE '12' END || '-' || lpad(n::text, 5, '0'),
           y, n, now(), false, 40 + n, 0, 0, 0, 40 + n, 'Cliente fictive', true, 'card', now());
 END LOOP;
 INSERT INTO public.invoice_counters (year, is_test, last_seq) VALUES (y, true, 29), (y, false, 0) ON CONFLICT (year, is_test) DO UPDATE SET last_seq = excluded.last_seq;
 INSERT INTO public.data_requests (user_id, type) VALUES ('00000000-0000-4000-8000-00000000c001', 'export'), ('00000000-0000-4000-8000-00000000c002', 'deletion');
 INSERT INTO public.customer_favorites (user_id, product_id) VALUES ('00000000-0000-4000-8000-00000000c001', 2), ('00000000-0000-4000-8000-00000000c002', 4);
END \$\$;
SQL
)"
MM=$(q "SELECT to_char(now() AT TIME ZONE 'Europe/Paris', 'YYYY-MM')")
S0=$(snap); C0=$(counts); MAX0=$(q "SELECT max(id) FROM public.orders")
v D1 "commandes/factures/avis/demandes RGPD/favoris" "$C0" "30/29/2/2/2"
v D2 "mode et paiements" "$(q "SELECT (SELECT value::text FROM public.site_settings WHERE key = 'production_mode') || ' ' || (SELECT value::text FROM public.site_settings WHERE key = 'payment_methods')")" '{"enabled": false} {"stripe_enabled": false, "transfer_enabled": true}'

ouverture() {
  local p=$1
  echo "== [$p] Fenetre de maintenance"
  v ${p}1 "virement coupe (interrupteur admin)" "$(setpay transfer_enabled false)" '{"stripe_enabled": false, "transfer_enabled": false}'
  v ${p}2 "liste du stock (a conserver)" "$(q "$(cat $T/o1b_test_data_stock_list.sql)" | cut -d'|' -f2- | tr '\n' ' ' | sed 's/ $//')" "Bague fictive (piece unique)|piece unique|t|1|0||redevient disponible Bracelet fictif (stock 5)|normal|t|3|2|5|a verifier"
  v ${p}3 "O1 purge des factures de test" "$(run o1_test_invoices_purge_apply)" "rc=0"
  v ${p}4 "O1 controle" "$(q "$(cat $T/o1_test_invoices_purge_checks.sql)" | cut -d'|' -f1-4)" "O1_PURGE_OK|29|0|0"
  v ${p}5 "O1b purge des donnees de test" "$(run o1b_test_data_purge_apply)" "rc=0"
  v ${p}6 "O1b controle" "$(q "$(cat $T/o1b_test_data_purge_checks.sql)")" "O1B_PURGE_OK|30|2|2|0|t|3|2|4"
  q "UPDATE public.products SET stock = 5 WHERE id = 2" >/dev/null
  v ${p}7 "stock corrige a la main (bracelet), bague disponible" "$(q "SELECT stock FROM public.products WHERE id = 2") $(q "SELECT state FROM public.public_piece_states() AS s(id, state) WHERE id = 1")" "5 available"
  v ${p}8 "O3 bascule en Production" "$(run o3_production_mode_on_apply)" "rc=0"
  v ${p}9 "O3 controle" "$(q "$(cat $T/o3_production_mode_checks.sql)")" "O3_PRODUCTION_OK|t|t|f|t|t|t|t|t"
  v ${p}10 "virement reactive = OUVERTURE" "$(setpay transfer_enabled true)" '{"stripe_enabled": false, "transfer_enabled": true}'
  v ${p}11 "carte refusee en Production" "$(q "$ADM SELECT public.admin_set_payment_method('stripe_enabled', true)" 2>&1 | grep -o 'CARD_REQUIRES_STRIPE_PRODUCTION' | head -1)" "CARD_REQUIRES_STRIPE_PRODUCTION"
  v ${p}12 "comptes, favoris et catalogue conserves" "$(q "SELECT (SELECT count(*) FROM auth.users) || '/' || (SELECT count(*) FROM public.customer_favorites) || '/' || (SELECT count(*) FROM public.products)")" "3/2/4"
}

ouverture A

echo "== Retour arriere complet (ordre inverse : O3, O1b, O1)"
v X1 "virement coupe" "$(setpay transfer_enabled false)" '{"stripe_enabled": false, "transfer_enabled": false}'
v X2 "O3 retour en mode Test" "$(run o3_production_mode_off_rollback)" "rc=0"
v X3 "O1b retour arriere" "$(run o1b_test_data_purge_rollback)" "rc=0"
v X4 "O1 retour arriere" "$(run o1_test_invoices_purge_rollback)" "rc=0"
v X5 "donnees identiques a l'etat de depart (9 tables)" "$(snap)" "$S0"
v X6 "comptages identiques, numerotation reprise apres $MAX0" "$(counts) $(q "SELECT CASE WHEN is_called THEN last_value + 1 ELSE last_value END FROM $(q "SELECT pg_get_serial_sequence('public.orders', 'id')")")" "$C0 $((MAX0+1))"
v X7 "mode Test, sauvegardes supprimees, verrou toujours present" "$(q "SELECT (SELECT value::text FROM public.site_settings WHERE key = 'production_mode') || ' ' || (to_regnamespace('o1_backup') IS NULL AND to_regnamespace('o1b_backup') IS NULL) || ' ' || (SELECT count(*) FROM pg_trigger WHERE tgname = 'o3_payment_lock')")" '{"enabled": false} true 1'
v X8 "stock : la correction manuelle n'est pas annulee (a reverifier)" "$(q "SELECT stock FROM public.products WHERE id = 2")" "5"
q "UPDATE public.products SET stock = 3 WHERE id = 2" >/dev/null
setpay transfer_enabled true >/dev/null

ouverture B

echo "== Premiere vraie commande (copie jetable)"
O=$(q "$CLI SELECT (public.create_transfer_order('00000000-0000-4000-8000-00000000c001', 'cliente1@recette.invalid', jsonb_build_array(jsonb_build_object('product_id', 1, 'qty', 1, 'unit_price', p.price)), p.price, 0, CASE WHEN p.price >= 100 THEN 0 ELSE 6.90 END, p.price + CASE WHEN p.price >= 100 THEN 0 ELSE 6.90 END, NULL, 'Cliente Fictive', '3 rue Fictive', NULL, '13001', 'Marseille', NULL, false) ->> 'order_id') FROM public.products p WHERE p.id = 1" | tail -1)
v P1 "premiere commande = n 1, reelle, en attente de virement" "$O $(q "SELECT status || ' is_test=' || is_test FROM public.orders WHERE id = 1")" "1 pending_transfer is_test=false"
v P2 "coordonnees reelles remises a la cliente" "$(q "$CLI SELECT (r->>'state') || ' ' || (r->>'is_test') || ' ' || ((r->>'iban') = '$IBAN') FROM public.customer_transfer_instructions(1) r" | tail -1)" "ok false true"
v P3 "bague (piece unique redevenue disponible) reservee" "$(q "SELECT state FROM public.public_piece_states() AS s(id, state) WHERE id = 1")" "reserved"
v P4 "reception confirmee : facture" "$(q "$ADM SELECT public.admin_confirm_transfer(1, (SELECT total FROM public.orders WHERE id = 1), (now() AT TIME ZONE 'Europe/Paris')::date, NULL) ->> 'invoice_number'" | tail -1)" "FA-$MM-00001"
v P5 "compteurs de factures (reel 1, test inchange 29)" "$(q "SELECT string_agg(is_test || '=' || last_seq, ',' ORDER BY is_test) FROM public.invoice_counters WHERE year = extract(year FROM now() AT TIME ZONE 'Europe/Paris')")" "false=1,true=29"

echo "== Nettoyage"
qp "DROP DATABASE zenoria_rep" && echo "zenoria_rep supprimee"
rm -rf "$T"
echo "== Bilan : $OK OK / $KO KO"
[ "$KO" -eq 0 ]
