// ZENORIA_B2_BOUTON_MODE : bouton Mode Production / Test (Accueil › Configuration).
import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
const read = (n) => readFileSync(new URL('../' + n, import.meta.url), 'utf8');
const source = read('lib/productionModeActions.js');
const mock = 'const supabase={rpc:async (...args)=>globalThis.__rpc(...args)};';
assert.ok(source.includes('import { supabase } from "@/lib/supabase";'));
const mod = await import('data:text/javascript;base64,' + Buffer.from(source.replace('import { supabase } from "@/lib/supabase";', mock)).toString('base64'));
const { setProductionMode, productionModeErrorMessage, productionModeOverviewItem, PRODUCTION_MODE_MESSAGES: M, PRODUCTION_MODE_MISSING_MESSAGE, PRODUCTION_MODE_UNKNOWN_MESSAGE } = mod;
const OFF = { stripe_enabled: false, transfer_enabled: false };

test('B2 : appel unique a admin_set_production_mode avec le bon parametre', async () => {
  const calls = [];
  globalThis.__rpc = async (name, args) => { calls.push([name, args]); return { data: { enabled: true } }; };
  assert.deepEqual(await setProductionMode(true), { enabled: true });
  globalThis.__rpc = async (name, args) => { calls.push([name, args]); return { data: { enabled: false } }; };
  assert.deepEqual(await setProductionMode(false), { enabled: false });
  assert.deepEqual(calls, [['admin_set_production_mode', { p_enabled: true }], ['admin_set_production_mode', { p_enabled: false }]]);
});

test('B2 : valeur non booleenne refusee sans appel', async () => {
  let n = 0; globalThis.__rpc = async () => { n++; return { data: { enabled: true } }; };
  for (const v of [null, undefined, 'true', 1]) await assert.rejects(setProductionMode(v), new RegExp(M.MODE_INVALID));
  assert.equal(n, 0);
});

test('B2 : chaque refus SQL devient un message clair, sans code technique', async () => {
  for (const [code, msg] of Object.entries(M)) {
    globalThis.__rpc = async () => ({ error: { message: code, code: 'P0001' } });
    await assert.rejects(setProductionMode(true), (e) => e.message === msg && !/MODE_/.test(e.message));
  }
});

test('B2 : codes proches non confondus (MODE_INVALID / PRODUCTION_MODE_INVALID / MODE_SETTING_INVALID)', () => {
  assert.equal(productionModeErrorMessage({ message: 'MODE_SETTING_INVALID' }), M.MODE_SETTING_INVALID);
  assert.equal(productionModeErrorMessage({ message: 'PRODUCTION_MODE_INVALID' }), PRODUCTION_MODE_UNKNOWN_MESSAGE);
  assert.equal(productionModeErrorMessage({ message: 'MODE_PENDING_ORDERS' }), M.MODE_PENDING_ORDERS);
});

test('B2 : fonction absente en base (SQL B1 non installe) et erreur inconnue', async () => {
  globalThis.__rpc = async () => ({ error: { code: 'PGRST202', message: 'Could not find the function public.admin_set_production_mode(p_enabled) in the schema cache' } });
  await assert.rejects(setProductionMode(true), (e) => e.message === PRODUCTION_MODE_MISSING_MESSAGE);
  globalThis.__rpc = async () => ({ error: { message: 'Failed to fetch' } });
  await assert.rejects(setProductionMode(true), (e) => e.message === PRODUCTION_MODE_UNKNOWN_MESSAGE);
});

test('B2 : reponse incoherente refusee (mode renvoye different du mode demande)', async () => {
  globalThis.__rpc = async () => ({ data: { enabled: false } });
  await assert.rejects(setProductionMode(true), (e) => e.message === PRODUCTION_MODE_UNKNOWN_MESSAGE);
  globalThis.__rpc = async () => ({ data: null });
  await assert.rejects(setProductionMode(true), (e) => e.message === PRODUCTION_MODE_UNKNOWN_MESSAGE);
});

test('B2 : element Configuration en mode Test, paiements coupes', () => {
  const it = productionModeOverviewItem(false, OFF);
  assert.equal(it.id, 'production_mode');
  assert.equal(it.flag, false);
  assert.equal(it.sensitive, true);
  assert.equal(it.disabled, false);
  assert.equal(it.description, undefined);
  assert.match(it.warningText, /Passage en mode Production/);
  assert.match(it.warningText, /vraies coordonnées bancaires/);
});

test('B2 : element Configuration en mode Production, paiements coupes', () => {
  const it = productionModeOverviewItem(true, OFF);
  assert.equal(it.flag, true);
  assert.equal(it.disabled, false);
  assert.match(it.warningText, /Retour en mode Test/);
  assert.match(it.warningText, /gardent leur nature/);
});

test('B2 : interrupteur bloque tant que la carte ou le virement est actif, avec explication', () => {
  for (const pm of [{ stripe_enabled: false, transfer_enabled: true }, { stripe_enabled: true, transfer_enabled: false }, null, {}]) {
    for (const mode of [true, false]) {
      const it = productionModeOverviewItem(mode, pm);
      assert.equal(it.disabled, true);
      assert.match(it.description, /coupez d'abord la carte bancaire et le virement/);
    }
  }
});

test('B2 : mode illisible = interrupteur inutilisable, aucune valeur inventee', () => {
  for (const mode of [undefined, null, 'true', 1]) {
    const it = productionModeOverviewItem(mode, OFF);
    assert.equal(it.flag, null);
    assert.equal(it.warningText, undefined);
    assert.equal(it.sub, 'Réglage illisible.');
  }
});

test('B2 : branchements de l ecran (Configuration, SensitiveSwitch, aucune ecriture directe)', () => {
  const cfg = read('components/AdminConfig.js');
  const overview = read('lib/configOverview.js');
  assert.ok(cfg.includes('if (id === "production_mode")'));
  assert.ok(cfg.includes('await setProductionMode(next);'));
  assert.ok(cfg.includes('disabled={it.flag === null || it.disabled === true}'));
  assert.ok(overview.includes('productionModeOverviewItem(mode, pm)'));
  assert.ok(!overview.includes('textItem("bank_mode"'));
  // L'ecran n'ecrit jamais production_mode en direct : seul l'appel RPC existe.
  for (const f of ['components/AdminConfig.js', 'lib/configOverview.js', 'lib/productionModeActions.js', 'components/AdminPaymentMethods.js']) {
    assert.ok(!/from\([^)]*\)\s*\.\s*(update|upsert|insert|delete)\([^)]*production_mode/.test(read(f)), f);
  }
  assert.ok(source.includes('supabase.rpc("admin_set_production_mode", { p_enabled: next })'));
});
