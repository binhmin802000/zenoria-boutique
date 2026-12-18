// ZENORIA_M1A_PAGINATION : lecture page par page (CRM et reservations de pieces).
import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
const read = (n) => readFileSync(new URL('../' + n, import.meta.url), 'utf8');
const mod = await import('data:text/javascript;base64,' + Buffer.from(read('lib/fetchAllRows.js')).toString('base64'));
const { fetchAllRows, crmLoadFailure, PAGE_SIZE } = mod;

// Faux serveur PostgREST : renvoie au plus `cap` lignes par requete (plafond « Max rows »), sans signaler la troncature.
function fakeTable(rows, { cap = 1000, failAt = -1, throwAt = -1 } = {}) {
  const calls = [];
  const build = () => ({
    range(from, to) {
      calls.push([from, to]);
      const n = calls.length - 1;
      if (n === throwAt) return Promise.reject(new Error('reseau coupe'));
      if (n === failAt) return Promise.resolve({ data: null, error: { message: 'page refusee' } });
      const size = Math.min(to - from + 1, cap);
      return Promise.resolve({ data: rows.slice(from, from + size), error: null });
    },
  });
  return { build, calls };
}
const rows = (n) => Array.from({ length: n }, (_, i) => ({ id: i + 1 }));

test('M1a : plus de 1 000 lignes sont toutes lues (2 500 lignes = 3 pages + page vide)', async () => {
  const t = fakeTable(rows(2500));
  const res = await fetchAllRows(t.build);
  assert.equal(res.error, null);
  assert.equal(res.data.length, 2500);
  assert.deepEqual(res.data.map((r) => r.id), rows(2500).map((r) => r.id));
  assert.deepEqual(t.calls, [[0, 999], [1000, 1999], [2000, 2999], [2500, 3499]]);
});

test('M1a : plafond serveur inferieur a la page demandee (500) : rien ne manque', async () => {
  const t = fakeTable(rows(1234), { cap: 500 });
  const res = await fetchAllRows(t.build);
  assert.equal(res.data.length, 1234);
  assert.deepEqual(t.calls.map((c) => c[0]), [0, 500, 1000, 1234]);
});

test('M1a : exactement 1 000 lignes, table vide, une seule ligne', async () => {
  assert.equal((await fetchAllRows(fakeTable(rows(1000)).build)).data.length, 1000);
  const empty = await fetchAllRows(fakeTable([]).build);
  assert.deepEqual(empty, { data: [], error: null });
  assert.equal((await fetchAllRows(fakeTable(rows(1)).build)).data.length, 1);
});

test('M1a : une page en erreur => aucune liste partielle', async () => {
  const res = await fetchAllRows(fakeTable(rows(2500), { failAt: 1 }).build);
  assert.equal(res.data, null);
  assert.equal(res.error.message, 'page refusee');
  const thrown = await fetchAllRows(fakeTable(rows(2500), { throwAt: 2 }).build);
  assert.equal(thrown.data, null);
  assert.equal(thrown.error.message, 'reseau coupe');
});

test('M1a : doublon entre deux pages (ligne inseree pendant la lecture) retire', async () => {
  const data = [...rows(1000), { id: 1000 }, { id: 1001 }];
  const res = await fetchAllRows(fakeTable(data).build);
  assert.deepEqual(res.data.map((r) => r.id).slice(-3), [999, 1000, 1001]);
  assert.equal(res.data.length, 1001);
});

test('M1a : garde-fou PAGINATION_LIMIT si la table ne finit jamais', async () => {
  const endless = () => ({ range: (from) => Promise.resolve({ data: [{ id: from + 1 }], error: null }) });
  const res = await fetchAllRows(endless, { maxPages: 5 });
  assert.equal(res.data, null);
  assert.equal(res.error.message, 'PAGINATION_LIMIT');
  assert.equal(PAGE_SIZE, 1000);
});

test('M1a : message CRM si commandes, articles ou historique manquent', () => {
  assert.equal(crmLoadFailure({}), '');
  const m = crmLoadFailure({ itemsErr: { message: 'x' } });
  assert.match(m, /articles des commandes/);
  assert.match(m, /Aucune liste partielle/);
  assert.match(crmLoadFailure({ ordersErr: { message: 'a' }, historyErr: { message: 'b' } }), /commandes, historique des statuts\) \(a\)/);
});

test('M1a : CRM, reservations et compteurs passent par fetchAllRows avec un tri stable sur id', () => {
  const crm = read('components/AdminCrm.js');
  assert.match(crm, /fetchAllRows\(\(\) => supabase\.from\("orders"\)\.select\("\*"\)\.order\("created_at", \{ ascending: false \}\)\.order\("id", \{ ascending: false \}\)\)/);
  assert.match(crm, /fetchAllRows\(\(\) => supabase\.from\("order_items"\)\.select\("\*"\)\.order\("id", \{ ascending: true \}\)\)/);
  assert.match(crm, /fetchAllRows\(\(\) => supabase\.from\("order_status_history"\)\.select\("\*"\)\.order\("changed_at", \{ ascending: true \}\)\.order\("id", \{ ascending: true \}\)\)/);
  assert.ok(!crm.includes('if (!itemsErr)') && !crm.includes('if (!historyErr)'), 'les erreurs articles / historique ne sont plus ignorees');
  assert.match(crm, /const loadFailure = crmLoadFailure\(\{ ordersErr, itemsErr, historyErr \}\);/);
  for (const f of ['pages/admin.js', 'lib/adminCounters.js']) {
    const src = read(f).replace(/\s+/g, ' ');
    assert.match(src, /fetchAllRows\(\(\) => supabase \.from\("product_holds"\) \.select\("id, product_id, order_id, status, expires_at"\) \.in\("status", \["active", "consumed"\]\) \.order\("id", \{ ascending: true \}\) ?\)|fetchAllRows\(\(\) => supabase\.from\("product_holds"\)\.select\("id, product_id, order_id, status, expires_at"\)\.in\("status", \["active", "consumed"\]\)\.order\("id", \{ ascending: true \}\)\)/, f);
  }
});
