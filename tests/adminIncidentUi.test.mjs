// MP3-5e : verification du raccordement des ecrans d'incidents (sans navigateur).
import test from "node:test";
import assert from "node:assert/strict";
import fs from "node:fs";
const read = (p) => fs.readFileSync(new URL("../" + p, import.meta.url), "utf8");
const crm = read("components/AdminCrm.js"), home = read("components/AdminHome.js"), counters = read("lib/adminCounters.js"), admin = read("pages/admin.js");
test("CRM : panneau, badge, filtre et chargement", () => {
  assert.match(crm, /function IncidentPanel\(\{ order, incident, onDone \}\)/);
  assert.match(crm, /<IncidentPanel order=\{o\} incident=\{openIncidentFor\(o\.id, incidents\)\}/);
  assert.match(crm, /data-testid="orders-incident-badge"/);
  assert.match(crm, /statusFilter === "incident" && \(incidentsState !== "ok" \|\| !openIncidentFor\(o\.id, incidents\)\)/);
  assert.match(crm, /supabase\.rpc\("admin_payment_incidents", \{ p_status: null \}\)/);
  assert.match(crm, /!\(openIncidentFor\(o\.id, incidents\) && o\.status === "pending_transfer"\) && <TransferPanel/);
  for (const rpc of ["admin_open_payment_incident", "admin_resolve_incident_refund", "admin_resolve_incident_confirm"]) assert.ok(crm.includes('"' + rpc + '"'), rpc);
});
// ZENORIA_L6_ETAT_INCONNU (D1 = A) : etat inconnu -> actions bloquees, message, Réessayer, jamais de faux zero.
test("CRM : etat des incidents inconnu = actions bloquees", () => {
  const src = crm.replace(/\r\n/g, "\n");
  const start = src.indexOf("const loadIncidents = useCallback");
  assert.ok(start > 0, "loadIncidents present");
  const load = src.slice(start, src.indexOf("const load = useCallback", start));
  assert.match(load, /setIncidentsState\("loading"\)/);
  assert.match(load, /incidentsLoadResult\(await supabase\.rpc\("admin_payment_incidents", \{ p_status: null \}\), null\)/);
  assert.match(load, /catch \(e\)/);
  assert.match(load, /setIncidentsState\("error"\)/);
  assert.ok(!/setIncidents\(incRes/.test(src), "ancienne lecture silencieuse supprimee");
  assert.match(src, /const load = useCallback\(async \(\) => \{\n\s+setLoading\(true\);\n\s+setError\(""\);\n\s+setIncidentsState\("loading"\);/);
  assert.match(src, /useState\("loading"\); \/\/ ZENORIA_L6_ETAT_INCONNU/);
  assert.match(src, /\{incidentActionsBlocked\(o, incidentsState\) \? \(/);
  assert.match(src, /data-testid="incident-actions-blocked"/);
  assert.match(src, /data-testid="incidents-unknown-banner"/);
  assert.match(src, /onClick=\{loadIncidents\} data-testid="incidents-retry"/);
  assert.match(src, /data-testid="incidents-filter-unknown"/);
  // Le panneau de virement en attente et le panneau d'incident ne sont rendus que dans la branche « etat connu ».
  const blocked = src.slice(src.indexOf("{incidentActionsBlocked(o, incidentsState) ? ("), src.indexOf(") : (", src.indexOf("{incidentActionsBlocked(o, incidentsState) ? (")));
  assert.ok(!blocked.includes("<IncidentPanel"), "pas d'IncidentPanel quand l'etat est inconnu");
  assert.match(blocked, /o\.status === "cancelled" && <TransferPanel/);
});
// D3 : la remise en vente exige le statut « Remboursée » (ecran + SQL L5), statut impossible pendant un incident
// ouvert (incident seulement sur pending_transfer/cancelled, statut gele par le garde-fou). Aucun blocage ajoute.
test("D3 : remise en vente impossible pendant un incident", () => {
  assert.match(crm, /const refunded = order\.status === "refunded";[\s\S]*?if \(!refunded\) return null;/);
  const relistSql = read("sql/mp3_relist_apply.sql");
  assert.match(relistSql, /IF v_status IS DISTINCT FROM 'refunded' THEN RAISE EXCEPTION 'ORDER_STATE'/);
  const incSql = read("sql/mp3_payment_incident_apply.sql");
  assert.match(incSql, /v_o\.status NOT IN \('pending_transfer', 'cancelled'\) THEN RAISE EXCEPTION 'ORDER_STATE'/);
  assert.match(incSql, /BEFORE UPDATE OF status, transfer_due_at ON public\.orders/);
});
test("Accueil et menu", () => {
  assert.match(home, /key: "incidents",[\s\S]*value: o\.incidentsKnown \? o\.incidents : "\?"[\s\S]*goOrders\("incident", o\.incidentsIncludeTest\)/);
  assert.match(admin, /counters\.orders\.incidents > 0 \|\| !counters\.orders\.incidentsKnown/);
  assert.match(admin, /<AdminOrders onIncidentChanged=\{counters\.reload\} \/>/);
  assert.match(crm, /onDone=\{\(msg\) => \{ setAdminNotice\(msg\); load\(\); if \(typeof onIncidentChanged === "function"\) onIncidentChanged\(\); \}\}/);
  assert.match(counters, /menu: alerts\.length \+ toShip \+ incidentsOpen/);
  assert.match(counters, /urgent: ordersOut\.alert > 0 \|\| ordersOut\.incidents > 0 \|\| !ordersOut\.incidentsKnown/);
  assert.match(counters, /incidents: inc\.known \? inc\.count : null/);
});
// ZENORIA_L6_COMPTEURS (E2 / D1 = A) : erreur de lecture = etat inconnu signale, jamais 0 ; SQL absent inclus.
test("compteur d'incidents : resultat, SQL absent, droits, panne", async () => {
  const src = counters.replace(/\r\n/g, "\n");
  assert.ok(!src.includes("loadOpenIncidentCount"), "ancienne fonction tolerante supprimee");
  const body = src.slice(src.indexOf("async function loadOpenIncidents"), src.indexOf("// ZENORIA_L6_COMPTEURS : mode Production effectif"));
  const { incidentsLoadResult } = await import("../lib/incidentActions.js");
  const make = (res) => new Function("supabase", "incidentsLoadResult", body + "\nreturn loadOpenIncidents;")({ rpc: async () => { if (res instanceof Error) throw res; return res; } }, incidentsLoadResult);
  let failed = [];
  let r = await make({ data: [{ id: 1, status: "open" }, { id: 2, status: "open" }], error: null })(failed);
  assert.equal(r.state, "ok"); assert.equal(r.list.length, 2); assert.deepEqual(failed, []);
  for (const res of [{ data: null, error: { code: "PGRST202", message: "Could not find the function" } }, { data: null, error: { code: "42501", message: "permission denied" } }, new Error("network")]) {
    failed = []; r = await make(res)(failed);
    assert.equal(r.state, "error"); assert.ok(!("list" in r)); assert.deepEqual(failed, ["incidents d'encaissement"]);
  }
});
// ZENORIA_L6_COMPTEURS (E4) : commande gelee exclue des alertes (Accueil et CRM), uniquement si l'etat est connu.
test("alertes : commandes gelees exclues, sans double comptage", () => {
  assert.match(counters, /isAutoCancelAlert\(o\.transfer_due_at, graceDays\) && !inc\.frozenIds\.has\(Number\(o\.id\)\)/);
  assert.match(crm, /const isFrozen = \(o\) => incidentsState === "ok" && Boolean\(openIncidentFor\(o\.id, incidents\)\);/);
  assert.match(crm, /if \(statusFilter === "alert" && isFrozen\(o\)\) return false;/);
  assert.match(crm, /matchesStatus\(o, "alert", graceDays\) && !isFrozen\(o\)\)\.length/);
});

// ============================================================
// ZENORIA_L6_D1 : tests complementaires (double clic, resolution, erreurs de stock, actualisation des compteurs)
// ============================================================
const norm = (s) => s.replace(/\r\n/g, "\n");
const crmN = norm(crm), countersN = norm(counters);
const incidentSql = norm(read("sql/mp3_payment_incident_apply.sql"));

// Double clic : la fonction « run » du panneau d'incident est executee telle quelle, avec des faux etats React.
function makeRun({ incidentErrorMessage }) {
  const start = crmN.indexOf("  const run = async (call, okMessage) => {");
  const end = crmN.indexOf("  const submitOpen = () => {", start);
  assert.ok(start > 0 && end > start, "fonction run trouvee dans IncidentPanel");
  const st = { busyRef: { current: false }, busy: [], mode: [], done: [], errors: [] };
  const run = new Function("busyRef", "setBusy", "setMode", "onDone", "setError", "incidentErrorMessage", crmN.slice(start, end) + "\nreturn run;")(
    st.busyRef, (v) => st.busy.push(v), (v) => st.mode.push(v), (m) => st.done.push(m), (e) => st.errors.push(e), incidentErrorMessage);
  return { run, st };
}
test("double clic : une seule requete, verrou libere ensuite", async () => {
  const { incidentErrorMessage } = await import("../lib/incidentActions.js");
  const { run, st } = makeRun({ incidentErrorMessage });
  let calls = 0, release;
  const slow = () => { calls++; return new Promise((r) => { release = () => r({ data: { ok: true }, error: null }); }); };
  const p1 = run(slow, "ok"); const p2 = run(slow, "ok"); const p3 = run(slow, "ok");
  assert.equal(calls, 1, "deuxieme et troisieme clics ignores pendant la requete");
  assert.equal(st.busyRef.current, true);
  release(); await Promise.all([p1, p2, p3]);
  assert.equal(st.busyRef.current, false); assert.deepEqual(st.busy, [true, false]);
  assert.deepEqual(st.done, ["ok"], "onDone (rechargement + compteurs) appele une seule fois");
  await run(async () => ({ data: {}, error: null }), "ok2");
  assert.deepEqual(st.done, ["ok", "ok2"], "nouvelle action possible apres la fin de la premiere");
});
test("echec : message precis, pas d'actualisation, nouvel essai possible", async () => {
  const { incidentErrorMessage } = await import("../lib/incidentActions.js");
  const { run, st } = makeRun({ incidentErrorMessage });
  await run(async () => ({ data: null, error: { message: "STOCK_UNAVAILABLE:12" } }), "ok");
  await run(async () => { throw new Error("PIECE_UNAVAILABLE:7"); }, "ok");
  await run(async () => ({ data: null, error: { message: "INCIDENT_STATE" } }), "ok");
  assert.deepEqual(st.done, [], "onDone jamais appele en cas d'echec : compteurs et liste non rafraichis a tort");
  assert.match(st.errors[0], /Stock insuffisant/); assert.match(st.errors[1], /pièce unique/i); assert.match(st.errors[2], /déjà résolu/);
  assert.equal(st.busyRef.current, false);
});

// Resolution : les parametres envoyes par l'ecran correspondent exactement aux signatures SQL.
test("resolution : appels RPC conformes aux signatures SQL", () => {
  const sigs = {};
  for (const m of incidentSql.matchAll(/CREATE FUNCTION public\.(admin_[a-z_]+)\(([^)]*)\)/g)) {
    sigs[m[1]] = m[2].split(",").map((p) => p.trim()).filter(Boolean).map((p) => ({ name: p.split(/\s+/)[0], optional: /DEFAULT/i.test(p) }));
  }
  const calls = [...crmN.matchAll(/supabase\.rpc\("(admin_[a-z_]*incident[a-z_]*)", \{([^}]*)\}/g)].map((m) => ({ fn: m[1], keys: [...m[2].matchAll(/(p_[a-z_]+):/g)].map((k) => k[1]) }));
  const names = calls.map((c) => c.fn).sort();
  assert.deepEqual(names, ["admin_open_payment_incident", "admin_payment_incidents", "admin_resolve_incident_confirm", "admin_resolve_incident_refund"]);
  for (const c of calls) {
    const sig = sigs[c.fn]; assert.ok(sig, "fonction SQL " + c.fn);
    for (const k of c.keys) assert.ok(sig.some((p) => p.name === k), c.fn + " : parametre inconnu " + k);
    for (const p of sig.filter((p) => !p.optional)) assert.ok(c.keys.includes(p.name), c.fn + " : parametre obligatoire manquant " + p.name);
  }
  assert.match(countersN, /supabase\.rpc\("admin_payment_incidents", \{ p_status: "open" \}\)/);
  // Remboursement : confirmation obligatoire d'un remboursement deja effectue, date mini = reception du virement.
  assert.match(crmN, /validateIncidentRefund\(\{ date: refundDate, minDay: incident\.received_on, today, reason: refundReason, confirmed: checked \}\)/);
  assert.match(crmN, /disabled=\{busy \|\| !checked\} onClick=\{submitRefund\}/);
  assert.match(crmN, /disabled=\{busy \|\| !checked\} onClick=\{submitConfirm\}/);
});

// Erreurs de stock : tous les codes que la base peut lever pendant l'ouverture, la reactivation ou l'encaissement
// apres incident ont un message precis (jamais « Réessayez dans un instant »).
test("erreurs : chaque code SQL du parcours incident a un message precis", async () => {
  const { incidentErrorMessage } = await import("../lib/incidentActions.js");
  const fromSql = (txt) => [...norm(txt).matchAll(/RAISE EXCEPTION '([A-Z0-9_]+)/gi)].map((m) => m[1].toUpperCase()).filter((c) => !/^MP3_/.test(c));
  const codes = new Set([
    ...fromSql(incidentSql),
    ...fromSql(read("sql/mp3_stock_reservation_apply.sql")),   // reserve_order_items (reactivation)
    ...fromSql(read("sql/mp3_stock_consumption_apply.sql")),   // consume_order_items (encaissement)
    "PIECE_CONFLICT", "STOCK_INSUFFICIENT", "PRODUCT_UNAVAILABLE", "NOTE_REQUIRED", "INVALID_AMOUNT", "INVALID_DATE",
  ]);
  codes.delete("INVALID_STATUS"); // admin_payment_incidents(p_status) : l'ecran n'envoie que null ou 'open'
  codes.delete("INVALID_EXPIRATION"); // reserve_order_items est appelee avec NULL pour un virement : code inatteignable
  for (const c of codes) assert.doesNotMatch(incidentErrorMessage({ message: c + ":12,13" }), /Réessayez dans un instant/, c);
  assert.match(incidentErrorMessage({ message: "STOCK_UNAVAILABLE:12" }), /Stock insuffisant/);
  assert.match(incidentErrorMessage({ message: "STOCK_INSUFFICIENT:12" }), /Stock insuffisant/);
  assert.match(incidentErrorMessage({ message: "PIECE_UNAVAILABLE:7" }), /plus disponible/);
  assert.match(incidentErrorMessage({ message: "PIECE_CONFLICT:[7]" }), /autre commande/);
  assert.match(incidentErrorMessage({ message: "PRODUCT_UNAVAILABLE" }), /plus en ligne/);
  assert.match(incidentErrorMessage({ message: "RESERVATION_MISMATCH:3" }), /incohérente/);
  assert.match(incidentErrorMessage({ message: "INCIDENT_OPEN" }), /résolvez-le/);
  // Ecran de virement normal : un refus de stock ou un incident ouvert oriente vers le bloc Incident.
  const tem = crmN.slice(crmN.indexOf("function transferErrorMessage("), crmN.indexOf("\n}\n", crmN.indexOf("function transferErrorMessage(")));
  assert.match(tem, /STOCK_INSUFFICIENT\|PIECE_UNAVAILABLE\|INCIDENT_OPEN/);
  assert.match(tem, /PIECE_CONFLICT/);
});

// Actualisation des compteurs : loadAdminCounters execute avec une fausse base (aucune connexion reelle).
async function runCounters({ mode, incidents, orders, reviews = [] }) {
  const libs = await Promise.all(["paymentSettings", "pieceLock", "reviewsSettings", "dates", "incidentActions", "fetchAllRows"].map((n) => import("../lib/" + n + ".js")));
  const [ps, pl, rs, dt, ia, far] = libs; // ZENORIA_M1A_PAGINATION : fetchAllRows injecte comme les autres dependances
  const body = countersN.split("\n").filter((l) => !/^import /.test(l)).join("\n").replace(/^export /gm, "");
  const answer = (table, filters) => {
    if (table === "orders") return { data: orders, error: null };
    if (table === "reviews") return { data: reviews, error: null }; // ZENORIA_O2_COMPTEURS_MODE
    if (table === "site_settings" && filters.key === "production_mode") return mode instanceof Error ? { data: null, error: { message: "boom" } } : { data: mode === undefined ? null : { value: { enabled: mode } }, error: null };
    if (table === "site_settings") return { data: { value: { grace_days: 2 } }, error: null };
    return { data: [], error: null };
  };
  const from = (table) => { const f = {}; const b = { select: () => b, eq: (k, v) => { f[k] = v; return b; }, in: () => b, gte: () => b, order: () => b, // ZENORIA_M1B_COMPTEURS_CIBLES : gte
    range: async (lo, hi) => { const r = answer(table, f); return r.error || !Array.isArray(r.data) ? r : { data: r.data.slice(lo, hi + 1), error: null }; }, // ZENORIA_M1A_PAGINATION
    maybeSingle: async () => answer(table, f), then: (ok, ko) => Promise.resolve(answer(table, f)).then(ok, ko) }; return b; };
  const supabase = { from, rpc: async (fn, args) => { assert.equal(fn, "admin_payment_incidents"); assert.deepEqual(args, { p_status: "open" }); if (incidents instanceof Error) throw incidents; return incidents; } };
  const load = new Function("useCallback", "useEffect", "useState", "supabase", "BANK_TRANSFER_KEY", "parseBankTransfer", "autoCancelAt", "isAutoCancelAlert",
    "pieceStateFor", "REVIEWS_RULES", "loadFlaggedAccounts", "parisDay", "incidentsLoadResult", "incidentCounter", "readProductionMode", "fetchAllRows", body + "\nreturn loadAdminCounters;")(
    () => {}, () => {}, () => {}, supabase, ps.BANK_TRANSFER_KEY, ps.parseBankTransfer, ps.autoCancelAt, ps.isAutoCancelAlert,
    pl.pieceStateFor, rs.REVIEWS_RULES, async () => new Map(), dt.parisDay, ia.incidentsLoadResult, ia.incidentCounter, ia.readProductionMode, far.fetchAllRows);
  return load();
}
const { isAutoCancelAlert } = await import("../lib/paymentSettings.js");
const overdue = new Date(Date.now() - 3600000).toISOString();
const ORDERS = [
  { id: 1, status: "pending_transfer", transfer_due_at: overdue, is_test: true, total: 50 },   // gelee (incident de test)
  { id: 2, status: "pending_transfer", transfer_due_at: overdue, is_test: false, total: 60 },  // gelee (incident reel)
  { id: 3, status: "pending_transfer", transfer_due_at: overdue, is_test: true, total: 70 },   // alerte normale
  { id: 4, status: "paid", transfer_due_at: null, is_test: true, total: 80, paid_at: new Date().toISOString() },
];
const OPEN = { data: [{ id: 10, order_id: 1, status: "open" }, { id: 11, order_id: 2, status: "open" }], error: null };
test("compteurs : mode Test, commandes gelees hors alertes", async () => {
  assert.ok(isAutoCancelAlert(overdue, 2), "precondition : commande en alerte");
  const c = await runCounters({ mode: false, incidents: OPEN, orders: ORDERS });
  assert.deepEqual(c.failed, []);
  assert.equal(c.orders.incidentsKnown, true); assert.equal(c.orders.incidents, 2); assert.equal(c.orders.incidentsIncludeTest, true);
  assert.equal(c.orders.alert, 1, "seule la commande 3 reste en alerte (pas de double comptage)");
  assert.equal(c.orders.menu, 1 + 1 + 2); assert.equal(c.urgent, true);
  assert.equal(c.orders.waitingTransfer, 3, "compteur « en attente » preserve");
});
test("compteurs : mode Production, incidents de test exclus du compteur", async () => {
  const c = await runCounters({ mode: true, incidents: OPEN, orders: ORDERS });
  assert.equal(c.orders.incidents, 1); assert.equal(c.orders.incidentsIncludeTest, false);
  // ZENORIA_O2_COMPTEURS_MODE : en mode Production les commandes de test sortent aussi des alertes et des « a expedier »
  assert.equal(c.orders.alert, 0, "commande 3 (test) exclue ; commande 2 gelee hors alertes");
  assert.equal(c.orders.toShip, 0, "commande 4 (test) exclue");
  assert.equal(c.orders.waitingTransfer, 1, "seule la commande reelle 2");
  assert.equal(c.orders.menu, 0 + 0 + 1);
  assert.equal(c.includeTest, false); assert.equal(c.productionMode, true);
});
test("compteurs : SQL absent / panne = etat inconnu, jamais zero", async () => {
  for (const inc of [{ data: null, error: { code: "PGRST202", message: "Could not find the function" } }, new Error("network")]) {
    const c = await runCounters({ mode: false, incidents: inc, orders: ORDERS });
    assert.equal(c.orders.incidentsKnown, false); assert.equal(c.orders.incidents, null);
    assert.ok(c.failed.includes("incidents d'encaissement"));
    assert.equal(c.orders.alert, 3, "etat inconnu : aucune commande retiree des alertes");
    assert.equal(c.urgent, true);
  }
});
test("compteurs : mode Production illisible = tout compte et signale", async () => {
  for (const mode of [undefined, new Error("x")]) {
    const c = await runCounters({ mode, incidents: OPEN, orders: ORDERS });
    assert.equal(c.orders.incidents, 2); assert.ok(c.failed.includes("mode Production"));
  }
});

// ZENORIA_O2_COMPTEURS_MODE : commandes et avis de test comptes selon le mode Production effectif (meme regle que D2).
test("O2 : regle countsTestData (Test = comptes, Production = exclus, illisible = comptes)", async () => {
  const src = counters.replace(/\r\n/g, "\n");
  const fn = src.slice(src.indexOf("export function countsTestData"), src.indexOf("\n}\n", src.indexOf("export function countsTestData")) + 2).replace(/^export /, "");
  const countsTestData = new Function(fn + "\nreturn countsTestData;")();
  assert.equal(countsTestData(false), true);
  assert.equal(countsTestData(true), false);
  for (const v of [null, undefined, "true", 1]) assert.equal(countsTestData(v), true, "illisible : tout est compte");
  assert.ok(!/COUNT_TEST_DATA/.test(counters), "interrupteur fixe supprime");
  assert.match(counters, /select\("id, status, created_at, is_test"\)\.eq\("status", "pending"\)/);
});
const O2_ORDERS = [
  { id: 21, status: "paid", is_test: true, total: 80, paid_at: new Date().toISOString() },
  { id: 22, status: "shipped", is_test: false, total: 120, paid_at: new Date().toISOString() },
  { id: 23, status: "pending_transfer", is_test: true, transfer_due_at: new Date(Date.now() + 5 * 86400000).toISOString(), total: 30 },
];
const O2_REVIEWS = [
  { id: 1, status: "pending", created_at: new Date().toISOString(), is_test: true },
  { id: 2, status: "pending", created_at: new Date().toISOString(), is_test: false },
];
test("O2 : mode Test, commandes et avis de test compris", async () => {
  const c = await runCounters({ mode: false, incidents: { data: [], error: null }, orders: O2_ORDERS, reviews: O2_REVIEWS });
  assert.deepEqual(c.failed, []); assert.equal(c.includeTest, true); assert.equal(c.productionMode, false);
  assert.equal(c.month.revenue, 200); assert.equal(c.month.count, 2);
  assert.equal(c.orders.toShip, 1); assert.equal(c.orders.waiting, 1); assert.equal(c.orders.open, 3);
  assert.equal(c.reviews.pending, 2); assert.equal(c.todoTotal, 1 + 2);
});
test("O2 : mode Production, commandes et avis de test exclus", async () => {
  const c = await runCounters({ mode: true, incidents: { data: [], error: null }, orders: O2_ORDERS, reviews: O2_REVIEWS });
  assert.deepEqual(c.failed, []); assert.equal(c.includeTest, false);
  assert.equal(c.month.revenue, 120); assert.equal(c.month.count, 1); assert.equal(c.month.average, 120);
  assert.equal(c.orders.toShip, 0); assert.equal(c.orders.waiting, 0); assert.equal(c.orders.open, 1);
  assert.equal(c.reviews.pending, 1); assert.equal(c.todoTotal, 0 + 1);
});
test("O2 : mode Production illisible, tout compte et signale", async () => {
  for (const mode of [undefined, new Error("x")]) {
    const c = await runCounters({ mode, incidents: { data: [], error: null }, orders: O2_ORDERS, reviews: O2_REVIEWS });
    assert.ok(c.failed.includes("mode Production")); assert.equal(c.includeTest, true); assert.equal(c.productionMode, null);
    assert.equal(c.month.revenue, 200); assert.equal(c.reviews.pending, 2);
  }
});
test("O2 : Accueil, lien vers les commandes et phrase selon le mode", () => {
  const h = home.replace(/\r\n/g, "\n");
  assert.ok(!/COUNT_TEST_DATA/.test(h));
  assert.match(h, /const goOrders = \(filter, includeTest = c\.includeTest !== false\) =>/);
  assert.match(h, /c\.productionMode === true\s*\? " Mode Production : les commandes et avis de test ne sont pas comptés\."/);
  assert.match(h, /c\.productionMode === false\s*\? " Mode Test : les commandes et avis de test sont compris dans tous ces chiffres\."/);
  assert.match(h, /" Mode Production illisible : toutes les commandes sont comptées, test compris\."/);
});
