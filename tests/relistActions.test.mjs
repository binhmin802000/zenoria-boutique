import test from "node:test";
import assert from "node:assert/strict";
import { relistableLines, remainingCount, needsRelist, buildRelistItems, normalizeRelistNote, relistErrorMessage } from "../lib/relistActions.js";
const st = { relistable: true, lines: [
  { product_id: 1, is_unique: true, purchased: 1, relisted: 0, remaining: 1 },
  { product_id: 2, is_unique: false, purchased: 3, relisted: 2, remaining: 1 },
  { product_id: 3, is_unique: false, purchased: 2, relisted: 2, remaining: 0 }] };
test("lignes restantes", () => assert.deepEqual(relistableLines(st).map((l) => l.product_id), [1, 2]));
test("total restant", () => assert.equal(remainingCount(st), 2));
test("commande non remboursee : rien", () => { assert.equal(remainingCount({ ...st, relistable: false }), 0); assert.equal(needsRelist({ ...st, relistable: false }), false); });
test("lignes incoherentes ignorees", () => {
  const bad = { relistable: true, lines: [{ product_id: 1, is_unique: true, purchased: 1, remaining: 2 }, { product_id: 5, purchased: 1, remaining: 3 }, null, { product_id: "6", purchased: 1, remaining: 1 }] };
  assert.equal(remainingCount(bad), 0);
});
test("statut absent", () => { assert.equal(needsRelist(null), false); assert.equal(needsRelist({ relistable: true }), false); });
test("selection valide", () => assert.deepEqual(buildRelistItems(st, [{ product_id: 2, qty: 1 }, { product_id: 1, qty: 1 }]), { ok: true, items: [{ product_id: 2, qty: 1 }, { product_id: 1, qty: 1 }] }));
for (const [sel, code] of [
  [[], "INVALID_ITEMS"], [null, "INVALID_ITEMS"], [[{ product_id: 2, qty: 0 }], "INVALID_ITEMS"], [[{ product_id: 2, qty: 1.5 }], "INVALID_ITEMS"],
  [[{ product_id: "2", qty: 1 }], "INVALID_ITEMS"], [[{ product_id: 2, qty: 1 }, { product_id: 2, qty: 1 }], "INVALID_ITEMS"],
  [[{ product_id: 3, qty: 1 }], "NOT_RELISTABLE"], [[{ product_id: 9, qty: 1 }], "NOT_RELISTABLE"],
  [[{ product_id: 2, qty: 2 }], "RELIST_QTY_EXCEEDED"], [[{ product_id: 1, qty: 2 }], "RELIST_QTY_EXCEEDED"]])
  test("selection refusee " + JSON.stringify(sel), () => assert.equal(buildRelistItems(st, sel).code, code));
test("note", () => {
  assert.deepEqual(normalizeRelistNote("  "), { ok: true, note: null });
  assert.deepEqual(normalizeRelistNote(" retour ok "), { ok: true, note: "retour ok" });
  assert.equal(normalizeRelistNote("x".repeat(501)).code, "INVALID_NOTE");
});
test("messages : un par code, aucun generique", () => {
  const codes = ["FORBIDDEN", "ORDER_NOT_FOUND", "ORDER_STATE", "NOTHING_TO_RELIST", "NOT_RELISTABLE:3", "RELIST_QTY_EXCEEDED:2", "INVALID_NOTE", "INVALID_ITEMS", "STOCK_INVALID:2"];
  const m = codes.map((c) => relistErrorMessage({ message: c }));
  assert.equal(new Set(m).size, codes.length);
  assert.ok(!m.some((x) => /Réessayez/.test(x)));
  assert.match(relistErrorMessage(null), /Réessayez/);
});
