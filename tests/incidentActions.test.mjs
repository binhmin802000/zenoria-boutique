import test from "node:test";
import assert from "node:assert/strict";
import { parseIncidentAmount, reasonsFor, canOpenIncident, validateIncidentForm, validateIncidentRefund, openIncidentCount, openIncidentFor, incidentErrorMessage, INCIDENT_REASONS, incidentsLoadResult, incidentActionsBlocked } from "../lib/incidentActions.js";
// ZENORIA_L6_ETAT_INCONNU (D1 = A)
test("lecture des incidents : seul un tableau valide donne l'etat connu", () => {
  assert.deepEqual(incidentsLoadResult({ data: [{ id: 1 }], error: null }, null), { state: "ok", list: [{ id: 1 }] });
  assert.deepEqual(incidentsLoadResult({ data: [], error: null }, null), { state: "ok", list: [] });
  const cases = [
    [{ data: null, error: { code: "PGRST202", message: "Could not find the function public.admin_payment_incidents" } }, null, /pas installé/],
    [{ data: null, error: { code: "42501", message: "permission denied" } }, null, /Droits/],
    [{ data: null, error: { code: "P0001", message: "FORBIDDEN" } }, null, /Droits/],
    [{ data: null, error: { code: "", message: "Failed to fetch" } }, null, /connexion/],
    [null, new Error("network"), /connexion/],
    [{ data: null, error: null }, null, /inattendue/],
    [{ data: { id: 1 }, error: null }, null, /inattendue/],
    [null, null, /connexion/],
  ];
  for (const [res, thrown, re] of cases) {
    const r = incidentsLoadResult(res, thrown);
    assert.equal(r.state, "error", JSON.stringify(res)); assert.match(r.message, re); assert.ok(!("list" in r));
  }
});
test("actions bloquees si l'etat des incidents n'est pas connu", () => {
  const p = { payment_method: "transfer", status: "pending_transfer" }, c = { payment_method: "transfer", status: "cancelled" };
  for (const s of ["loading", "error", undefined, null, "autre"]) { assert.equal(incidentActionsBlocked(p, s), true); assert.equal(incidentActionsBlocked(c, s), true); }
  assert.equal(incidentActionsBlocked(p, "ok"), false); assert.equal(incidentActionsBlocked(c, "ok"), false);
  for (const o of [{ payment_method: "transfer", status: "paid" }, { payment_method: "transfer", status: "refunded" }, { payment_method: "card", status: "pending_transfer" }, null])
    assert.equal(incidentActionsBlocked(o, "error"), false);
});
for (const [t, w] of [["95", 95], ["95,50", 95.5], ["95.5", 95.5], [" 1 000,00 € ", 1000], ["0,01", 0.01], ["0", null], ["-5", null], ["95,001", null], ["abc", null], ["", null], ["1000000,01", null]])
  test("montant " + JSON.stringify(t), () => assert.equal(parseIncidentAmount(t), w));
const cancelled = { payment_method: "transfer", status: "cancelled" }, pending = { payment_method: "transfer", status: "pending_transfer" };
test("motifs selon l'etat", () => {
  assert.deepEqual(reasonsFor(cancelled), ["order_cancelled"]);
  assert.deepEqual(reasonsFor(pending), ["stock_unavailable", "piece_unavailable", "other"]);
  for (const o of [{ payment_method: "card", status: "cancelled" }, { payment_method: "transfer", status: "paid" }, null]) assert.deepEqual(reasonsFor(o), []);
  for (const r of [...reasonsFor(cancelled), ...reasonsFor(pending)]) assert.ok(INCIDENT_REASONS[r]);
});
test("un seul incident ouvert", () => { assert.ok(canOpenIncident(cancelled, null)); assert.ok(!canOpenIncident(cancelled, { id: 1 })); });
const f = { order: cancelled, amount: 95, receivedOn: "2026-12-16", minDay: "2026-12-10", today: "2026-12-16", reason: "order_cancelled", note: "" };
test("formulaire valide", () => assert.equal(validateIncidentForm(f), ""));
for (const [patch, re] of [[{ reason: "stock_unavailable" }, /motif/], [{ amount: null }, /montant/], [{ amount: 95.001 }, /montant/], [{ receivedOn: "" }, /date/],
  [{ receivedOn: "2026-12-17" }, /comprise/], [{ receivedOn: "2026-12-09" }, /comprise/], [{ order: pending, reason: "other", note: " " }, /Autre/], [{ note: "x".repeat(501) }, /trop longue/]])
  test("formulaire refuse " + JSON.stringify(patch).slice(0, 60), () => assert.match(validateIncidentForm({ ...f, ...patch }), re));
const rf = { date: "2026-12-16", minDay: "2026-12-15", today: "2026-12-16", reason: "rembourse", confirmed: true };
test("remboursement valide", () => assert.equal(validateIncidentRefund(rf), ""));
for (const [patch, re] of [[{ confirmed: false }, /Confirmez/], [{ confirmed: "true" }, /Confirmez/], [{ reason: " " }, /motif/], [{ date: "2026-12-14" }, /comprise/], [{ date: "2026-12-17" }, /comprise/]])
  test("remboursement refuse " + JSON.stringify(patch), () => assert.match(validateIncidentRefund({ ...rf, ...patch }), re));
test("compteur et recherche", () => {
  const l = [{ id: 1, order_id: 400, status: "open" }, { id: 2, order_id: 401, status: "resolved" }, null];
  assert.equal(openIncidentCount(l), 1); assert.equal(openIncidentCount(null), 0);
  assert.equal(openIncidentFor("400", l).id, 1); assert.equal(openIncidentFor(401, l), null);
});
test("messages : un par code, aucun generique", () => {
  const c = ["FORBIDDEN", "INCIDENT_NOT_FOUND", "INCIDENT_STATE", "INCIDENT_OPEN", "ORDER_NOT_FOUND", "ORDER_STATE", "PIECE_UNAVAILABLE:1", "STOCK_INSUFFICIENT:3", "INVALID_AMOUNT", "INVALID_DATE", "NOTE_REQUIRED", "INVALID_NOTE", "INVALID_REASON"];
  const m = c.map((x) => incidentErrorMessage({ message: x }));
  assert.equal(new Set(m).size, c.length); assert.ok(!m.some((x) => /Réessayez/.test(x))); assert.match(incidentErrorMessage(null), /Réessayez/);
});
// ZENORIA_L6_COMPTEURS (etape C) : D2 (mode effectif), E2 (inconnu != 0), E4 (commandes gelees)
import { incidentCounter, readProductionMode } from "../lib/incidentActions.js";
test("mode Production lu strictement", () => {
  assert.equal(readProductionMode({ value: { enabled: true } }), true);
  assert.equal(readProductionMode({ value: { enabled: false } }), false);
  for (const r of [null, {}, { value: null }, { value: { enabled: "true" } }, { value: {} }]) assert.equal(readProductionMode(r), null);
});
test("compteur d'incidents selon le mode effectif", () => {
  const list = [{ id: 1, order_id: 10, status: "open" }, { id: 2, order_id: 11, status: "open" }, { id: 3, order_id: 12, status: "open" }, { id: 4, order_id: 13, status: "resolved" }];
  const ordersById = new Map([[10, { is_test: true }], [11, { is_test: false }]]); // 12 : commande introuvable
  const ok = { state: "ok", list };
  const test_ = incidentCounter({ incidentsResult: ok, productionMode: false, ordersById });
  assert.equal(test_.known, true); assert.equal(test_.count, 3); assert.equal(test_.includeTest, true);
  const prod = incidentCounter({ incidentsResult: ok, productionMode: true, ordersById });
  assert.equal(prod.count, 2, "test exclu, reelle et introuvable comptees"); assert.equal(prod.includeTest, false);
  const unknownMode = incidentCounter({ incidentsResult: ok, productionMode: null, ordersById });
  assert.equal(unknownMode.count, 3, "mode illisible : tout est compte"); assert.equal(unknownMode.includeTest, true);
  for (const c of [prod, test_, unknownMode]) assert.deepEqual([...c.frozenIds].sort(), [10, 11, 12], "gelees = tous les incidents ouverts, tests compris");
  const noMap = incidentCounter({ incidentsResult: ok, productionMode: true, ordersById: null });
  assert.equal(noMap.count, 3);
});
test("compteur d'incidents : etat inconnu, jamais zero", () => {
  for (const r of [{ state: "error", message: "x" }, null, undefined, { state: "ok" }, { state: "ok", list: null }]) {
    const c = incidentCounter({ incidentsResult: r, productionMode: true, ordersById: new Map() });
    assert.equal(c.known, false); assert.equal(c.count, null); assert.equal(c.frozenIds.size, 0);
  }
});
