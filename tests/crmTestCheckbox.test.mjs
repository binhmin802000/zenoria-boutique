// ZENORIA_M1C_CASE_TEST : case TEST du CRM ouvert depuis le menu = meme regle que les compteurs.
import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
const read = (n) => readFileSync(new URL('../' + n, import.meta.url), 'utf8').replace(/\r\n/g, '\n');
const counters = read('lib/adminCounters.js');
const crm = read('components/AdminCrm.js');
// Seules les deux fonctions pures sont extraites (pas de connexion, pas de React).
const pick = (name) => counters.slice(counters.indexOf('export function ' + name), counters.indexOf('\n}\n', counters.indexOf('export function ' + name)) + 2);
const { countsTestData, crmIncludeTestFromMode } = new Function(pick('countsTestData').replace(/export /g, '') + pick('crmIncludeTestFromMode').replace(/export /g, '') + 'return { countsTestData, crmIncludeTestFromMode };')();

test('M1c : mode Test -> cochee, mode Production -> decochee, illisible -> cochee', () => {
  assert.equal(crmIncludeTestFromMode(false), true);
  assert.equal(crmIncludeTestFromMode(true), false);
  assert.equal(crmIncludeTestFromMode(null), true);
  for (const m of [true, false, null]) assert.equal(crmIncludeTestFromMode(m), countsTestData(m), 'meme regle que les compteurs');
});

test('M1c : le CRM lit le mode a chaque chargement et ne suit le mode que sans choix de l Accueil ni clic', () => {
  assert.match(crm, /supabase\.from\("site_settings"\)\.select\("value"\)\.eq\("key", "production_mode"\)\.maybeSingle\(\), \/\/ ZENORIA_M1C_CASE_TEST/);
  assert.match(crm, /if \(testFollowsModeRef\.current\) setIncludeTestData\(crmIncludeTestFromMode\(modeRes && !modeRes\.error \? readProductionMode\(modeRes\.data\) : null\)\);/);
  assert.match(crm, /testFollowsModeRef\.current = !\(h && typeof h\.includeTest === "boolean"\);/);
  assert.match(crm, /onChange=\{\(e\) => \{ testFollowsModeRef\.current = false; setIncludeTestData\(e\.target\.checked\); \}\}/);
  // Le choix venu de l'Accueil reste prioritaire a l'ouverture (comportement O2 preserve)
  assert.match(crm, /return Boolean\(h && h\.includeTest\);/);
  // Le mode est lu dans le meme Promise.all que les commandes : pas d'affichage intermediaire apres chargement
  const loadAt = crm.indexOf('setIncidentsState("loading"); // ZENORIA_L6_ETAT_INCONNU');
  assert.ok(loadAt > 0);
  const start = crm.indexOf('] = await Promise.all([', loadAt);
  const all = crm.slice(start, crm.indexOf(']);', start));
  assert.ok(all.includes('"production_mode"') && all.includes('from("orders")'));
});

test('M1c : l Accueil transmet toujours son choix (O2 inchange)', () => {
  const home = read('components/AdminHome.js');
  assert.match(home, /const goOrders = \(filter, includeTest = c\.includeTest !== false\) =>/);
  assert.match(home, /setOrdersHandoff\(\{ filter, includeTest \}\);/);
});
