// MP3-5b : remboursement integral du montant reellement encaisse.
import test from "node:test";
import assert from "node:assert/strict";
import { refundableAmount, refundMinInstant, validateFullRefund, isRefundMoney, refundErrorMessage } from "../lib/refundActions.js";
const tr = (amount, extra = {}) => ({ payment_method: "transfer", total: 100, transfer_received_amount: amount, ...extra });
test("virement exact : 100", () => assert.equal(refundableAmount(tr(100)), 100));
test("virement inferieur : 95", () => assert.equal(refundableAmount(tr(95)), 95));
test("virement superieur : 105", () => assert.equal(refundableAmount(tr(105)), 105));
test("montant PostgREST en chaine", () => assert.equal(refundableAmount(tr("95.50")), 95.5));
for (const v of [null, undefined, "", 0, -5, "abc", 99.999, true, NaN, Infinity, 1000000.01])
  test("virement inconnu ou invalide : " + String(v), () => assert.equal(refundableAmount(tr(v)), null));
test("carte : total", () => assert.equal(refundableAmount({ payment_method: "card", total: 64 }), 64));
test("moyen inconnu : bloque", () => assert.equal(refundableAmount({ payment_method: "cheque", total: 64 }), null));
test("commande absente", () => assert.equal(refundableAmount(null), null));
test("virement : jamais le total a la place du recu", () => assert.equal(refundableAmount(tr(null, { total: 100 })), null));
test("date min : encaissement virement", () => assert.equal(refundMinInstant(tr(100, { created_at: "c", paid_at: "p", transfer_received_at: "r" })), "r"));
test("date min : repli paid_at puis creation", () => {
  assert.equal(refundMinInstant(tr(100, { created_at: "c", paid_at: "p" })), "p");
  assert.equal(refundMinInstant({ payment_method: "card", created_at: "c" }), "c");
});
test("validation : montant inconnu", () => assert.match(validateFullRefund({ amount: null, confirmed: true }), /inconnu/));
test("validation : confirmation obligatoire", () => assert.match(validateFullRefund({ amount: 95, confirmed: false }), /Confirmez/));
test("validation : confirmation stricte", () => assert.notEqual(validateFullRefund({ amount: 95, confirmed: "true" }), ""));
test("validation : montant au centime", () => assert.notEqual(validateFullRefund({ amount: 95.001, confirmed: true }), ""));
test("validation : conforme", () => assert.equal(validateFullRefund({ amount: 105, confirmed: true }), ""));
test("money", () => { assert.ok(isRefundMoney(0.01)); assert.ok(!isRefundMoney(0)); assert.ok(!isRefundMoney("5")); });
test("nouveaux codes SQL traduits", () => {
  for (const c of ["AMOUNT_UNKNOWN", "REFUND_NOT_FULL"]) assert.doesNotMatch(refundErrorMessage({ message: c }), /Réessayez/);
  assert.notEqual(refundErrorMessage("AMOUNT_UNKNOWN"), refundErrorMessage("REFUND_NOT_FULL"));
});
