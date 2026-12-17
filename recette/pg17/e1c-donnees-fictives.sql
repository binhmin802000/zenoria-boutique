-- Zenoria E1c-2 : donnees FICTIVES de recette (aucune donnee reelle). A executer dans zenoria_recette.
-- Adresses en .invalid (jamais deliverables), IBAN de test, montants arbitraires.
\set ON_ERROR_STOP 1
BEGIN;
-- Comptes fictifs (auth simule)
INSERT INTO auth.users (id, aud, role, email, created_at, updated_at, is_sso_user, is_anonymous) VALUES
 ('00000000-0000-4000-8000-00000000a001', 'authenticated', 'authenticated', 'admin@recette.invalid',   now(), now(), false, false),
 ('00000000-0000-4000-8000-00000000c001', 'authenticated', 'authenticated', 'cliente1@recette.invalid', now(), now(), false, false),
 ('00000000-0000-4000-8000-00000000c002', 'authenticated', 'authenticated', 'cliente2@recette.invalid', now(), now(), false, false);
INSERT INTO public.admin_users (user_id) VALUES ('00000000-0000-4000-8000-00000000a001');

-- Actions faites "en tant qu'administratrice" (jeton simule)
SELECT set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-8000-00000000a001","email":"admin@recette.invalid","role":"authenticated"}', true);

-- Reglages minimaux : mode Test, virement actif, carte inactive
INSERT INTO public.site_settings (key, value) VALUES
 ('production_mode', '{"enabled": false}'),
 ('payment_methods', '{"transfer_enabled": true, "stripe_enabled": false}'),
 ('shipping',        '{"enabled": true, "threshold": 100, "fee": 6.90}'),
 ('bank_transfer',   '{"delay_days": 3, "beneficiary": "ZENORIA TEST", "iban": "TEST-NON-UTILISABLE", "bic": ""}'),
 ('billing',         '{"vat_enabled": false, "seller_name": "Zenoria Recette (fictif)"}');

-- Bijoux fictifs
INSERT INTO public.products (slug, name, family, collection, energy, price, stock, is_unique) VALUES
 ('recette-bague-unique',    'Bague fictive (piece unique)',   'Bagues',    'Recette', 'Calme', 120.00, 1, true),
 ('recette-bracelet-stock',  'Bracelet fictif (stock 5)',      'Bracelets', 'Recette', 'Joie',   45.00, 5, false),
 ('recette-collier-unique',  'Collier fictif (piece unique)',  'Colliers',  'Recette', 'Force',  89.00, 1, true),
 ('recette-boucles-stock1',  'Boucles fictives (stock 1)',     'Boucles',   'Recette', 'Paix',   30.00, 1, false);
COMMIT;

-- Commandes fictives par virement, creees par la vraie fonction (mode Test => is_test = true)
BEGIN;
SELECT set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-8000-00000000c001","email":"cliente1@recette.invalid","role":"authenticated"}', true);
-- O1 : cliente 1, bracelet 45,00 + port 6,90 = 51,90
SELECT 'O1 ' || public.create_transfer_order('00000000-0000-4000-8000-00000000c001', 'cliente1@recette.invalid',
  jsonb_build_array(jsonb_build_object('product_id', (SELECT id FROM public.products WHERE slug = 'recette-bracelet-stock'), 'qty', 1, 'unit_price', 45.00)),
  45.00, 0, 6.90, 51.90, NULL, 'Cliente Un', '1 rue Fictive', NULL, '75001', 'Paris', NULL, true)::text;
-- O3 : cliente 1, collier unique 89,00 + port 6,90 = 95,90
SELECT 'O3 ' || public.create_transfer_order('00000000-0000-4000-8000-00000000c001', 'cliente1@recette.invalid',
  jsonb_build_array(jsonb_build_object('product_id', (SELECT id FROM public.products WHERE slug = 'recette-collier-unique'), 'qty', 1, 'unit_price', 89.00)),
  89.00, 0, 6.90, 95.90, NULL, 'Cliente Un', '1 rue Fictive', NULL, '75001', 'Paris', NULL, true)::text;
COMMIT;
BEGIN;
SELECT set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-8000-00000000c002","email":"cliente2@recette.invalid","role":"authenticated"}', true);
-- O2 : cliente 2, bague unique 120,00, port offert (seuil 100) = 120,00
SELECT 'O2 ' || public.create_transfer_order('00000000-0000-4000-8000-00000000c002', 'cliente2@recette.invalid',
  jsonb_build_array(jsonb_build_object('product_id', (SELECT id FROM public.products WHERE slug = 'recette-bague-unique'), 'qty', 1, 'unit_price', 120.00)),
  120.00, 0, 0, 120.00, NULL, 'Cliente Deux', '2 rue Fictive', NULL, '69001', 'Lyon', NULL, true)::text;
COMMIT;
