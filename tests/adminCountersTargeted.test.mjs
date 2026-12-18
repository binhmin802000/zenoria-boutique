// ZENORIA_M1B_COMPTEURS_CIBLES : lecture ciblee des compteurs = memes chiffres que l'ancienne lecture de toutes les commandes.
// Fausse base (aucune connexion reelle) qui applique les filtres in / gte / eq et un plafond de 1 000 lignes par requete.
import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
const read = (n) => readFileSync(new URL('../' + n, import.meta.url), 'utf8');
const counters = read('lib/adminCounters.js').replace(/\r\n/g, '\n');
const libs = await Promise.all(['paymentSettings', 'pieceLock', 'reviewsSettings', 'dates', 'incidentActions', 'fetchAllRows'].map((n) => import('../lib/' + n + '.js')));
const [ps, pl, rs, dt, ia, far] = libs;

function makeDb({ orders, incidents, mode, cap = 1000, failOrders = false }) {
  const log = [];
  const from = (table) => {
    const q = { table, in: [], gte: [], eq: {} };
    const rows = () => {
      if (table === 'orders') {
        if (failOrders) return { data: null, error: { message: 'panne' } };
        let r = orders.filter((o) => q.in.every(([k, v]) => v.includes(o[k])) && q.gte.every(([k, v]) => o[k] !== null && o[k] >= v));
        r = [...r].sort((a, b) => a.id - b.id);
        return { data: r, error: null };
      }
      if (table === 'site_settings' && q.eq.key === 'production_mode') return { data: { value: { enabled: mode } }, error: null };
      if (table === 'site_settings') return { data: { value: { grace_days: 2 } }, error: null };
      return { data: [], error: null };
    };
    const b = {
      select: () => b, order: () => b,
      in: (k, v) => { q.in.push([k, v]); return b; },
      gte: (k, v) => { q.gte.push([k, v]); return b; },
      eq: (k, v) => { q.eq[k] = v; return b; },
      maybeSingle: async () => rows(),
      range: async (lo, hi) => {
        log.push({ table, in: q.in, gte: q.gte, lo });
        const r = rows();
        if (r.error) return r;
        return { data: r.data.slice(lo, Math.min(hi + 1, lo + cap)), error: null };
      },
      then: (ok, ko) => Promise.resolve(rows()).then((r) => (table === 'orders' ? { data: r.data && r.data.slice(0, cap), error: r.error } : r)).then(ok, ko),
    };
    return b;
  };
  const supabase = { from, rpc: async () => incidents };
  return { supabase, log };
}
function loadCounters(supabase) {
  const body = counters.split('\n').filter((l) => !/^import /.test(l)).join('\n').replace(/^export /gm, '');
  return new Function('useCallback', 'useEffect', 'useState', 'supabase', 'BANK_TRANSFER_KEY', 'parseBankTransfer', 'autoCancelAt', 'isAutoCancelAlert',
    'pieceStateFor', 'REVIEWS_RULES', 'loadFlaggedAccounts', 'parisDay', 'incidentsLoadResult', 'incidentCounter', 'readProductionMode', 'fetchAllRows',
    body + '\nreturn { loadAdminCounters, monthReadLowerBound };')(
    () => {}, () => {}, () => {}, supabase, ps.BANK_TRANSFER_KEY, ps.parseBankTransfer, ps.autoCancelAt, ps.isAutoCancelAlert,
    pl.pieceStateFor, rs.REVIEWS_RULES, async () => new Map(), dt.parisDay, ia.incidentsLoadResult, ia.incidentCounter, ia.readProductionMode, far.fetchAllRows);
}

// Reference : ancien calcul, sur TOUTES les commandes (regles de lib/adminCounters.js avant M1b).
function reference(orders, incidents, mode) {
  const includeTest = mode !== true;
  const byId = new Map(orders.map((o) => [o.id, o]));
  const open = incidents.filter((i) => i.status === 'open');
  const frozen = new Set(open.map((i) => i.order_id));
  const incCount = mode === true ? open.filter((i) => !(byId.get(i.order_id) && byId.get(i.order_id).is_test === true)).length : open.length;
  const os = orders.filter((o) => includeTest || !o.is_test);
  const transfers = os.filter((o) => o.status === 'pending_transfer');
  const alerts = transfers.filter((o) => ps.isAutoCancelAlert(o.transfer_due_at, 2) && !frozen.has(o.id));
  const toShip = os.filter((o) => o.status === 'paid').length;
  const monthKey = dt.parisDay(new Date()).slice(0, 7);
  const cashed = os.filter((o) => ['paid', 'shipped', 'delivered'].includes(o.status) && o.paid_at && dt.parisDay(o.paid_at).slice(0, 7) === monthKey);
  return {
    alert: alerts.length, waiting: os.filter((o) => ['pending_transfer', 'pending'].includes(o.status)).length, waitingTransfer: transfers.length,
    toShip, open: os.filter((o) => ['pending_transfer', 'paid', 'shipped'].includes(o.status)).length, incidents: incCount,
    menu: alerts.length + toShip + incCount, revenue: Math.round(cashed.reduce((s, o) => s + o.total, 0) * 100) / 100, count: cashed.length,
  };
}

// 2 600 commandes : tous les statuts, test / reelles, encaissees ce mois, le mois dernier, a la frontiere du mois.
const STATUSES = ['pending', 'paid', 'shipped', 'delivered', 'cancelled', 'refunded', 'expired', 'pending_transfer'];
const now = Date.now();
const monthStart = new Date(dt.parisDay(new Date()).slice(0, 7) + '-01T00:00:00+01:00').getTime(); // minuit de Paris (hiver)
function dataset() {
  const out = [];
  for (let i = 1; i <= 2600; i++) {
    const status = STATUSES[i % STATUSES.length];
    const cashedish = ['paid', 'shipped', 'delivered', 'refunded'].includes(status);
    const when = [now - 3600000, monthStart + 60000, monthStart - 60000, now - 40 * 86400000][i % 4]; // ce mois, juste apres, juste avant, ancien
    out.push({ id: i, status, is_test: i % 3 === 0, total: (i % 97) + 0.59,
      paid_at: cashedish ? new Date(Math.min(when, now)).toISOString() : null,
      transfer_due_at: status === 'pending_transfer' ? new Date(now + (i % 2 ? -7200000 : 86400000)).toISOString() : null });
  }
  return out;
}
const ORDERS = dataset();
const INCIDENTS = { data: [{ id: 1, order_id: 8, status: 'open' }, { id: 2, order_id: 3, status: 'open' }, { id: 3, order_id: 2500, status: 'open' }, { id: 4, order_id: 16, status: 'resolved' }], error: null };

for (const mode of [true, false]) {
  test(`M1b : mode ${mode ? 'Production' : 'Test'}, 2 600 commandes, plafond 1 000 : memes chiffres qu'avant`, async () => {
    const { supabase, log } = makeDb({ orders: ORDERS, incidents: INCIDENTS, mode });
    const c = await loadCounters(supabase).loadAdminCounters();
    const ref = reference(ORDERS, INCIDENTS.data, mode);
    assert.deepEqual(c.failed, []);
    const got = { alert: c.orders.alert, waiting: c.orders.waiting, waitingTransfer: c.orders.waitingTransfer, toShip: c.orders.toShip, open: c.orders.open,
      incidents: c.orders.incidents, menu: c.orders.menu, revenue: Math.round(c.month.revenue * 100) / 100, count: c.month.count };
    assert.deepEqual(got, ref);
    assert.ok(ref.waiting > 1000 / 4 && ref.count > 0, 'jeu de donnees significatif');
    // Aucune lecture des commandes sans filtre de statut ou d'identifiant
    const ordersReads = log.filter((l) => l.table === 'orders');
    assert.ok(ordersReads.length > 0 && ordersReads.every((l) => l.in.length === 1), 'toute lecture des commandes est ciblee');
  });
}

test('M1b : plafond serveur a 300 lignes : toujours les memes chiffres', async () => {
  const { supabase } = makeDb({ orders: ORDERS, incidents: INCIDENTS, mode: true, cap: 300 });
  const c = await loadCounters(supabase).loadAdminCounters();
  const ref = reference(ORDERS, INCIDENTS.data, true);
  assert.equal(c.orders.waiting, ref.waiting);
  assert.equal(c.month.count, ref.count);
});

test('M1b : panne de lecture des commandes => signalee, compteurs a 0 (comme avant)', async () => {
  const { supabase } = makeDb({ orders: ORDERS, incidents: INCIDENTS, mode: true, failOrders: true });
  const c = await loadCounters(supabase).loadAdminCounters();
  assert.ok(c.failed.includes('commandes'));
  assert.equal(c.orders.waiting, 0);
  assert.equal(c.month.count, 0);
});

test('M1b : borne basse du mois = veille du 1er (marge fuseau Paris)', () => {
  const { monthReadLowerBound } = loadCounters(makeDb({ orders: [], incidents: { data: [], error: null }, mode: true }).supabase);
  assert.equal(monthReadLowerBound('2026-12'), '2026-11-30T00:00:00.000Z');
  assert.equal(monthReadLowerBound('2027-03'), '2027-02-28T00:00:00.000Z');
  assert.ok(!/from\("orders"\)\.select\("id, status, transfer_due_at, is_test, paid_at, total"\),/.test(counters), "plus de lecture de toutes les commandes");
});
