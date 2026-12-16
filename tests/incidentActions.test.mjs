import test from "node:test";
import assert from "node:assert/strict";
import { parseIncidentAmount, reasonsFor, canOpenIncident, validateIncidentForm, validateIncidentRefund, openIncidentCount, openIncidentFor, incidentErrorMessage, INCIDENT_REASONS } from "../lib/incidentActions.js";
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
