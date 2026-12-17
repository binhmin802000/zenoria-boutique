import test from "node:test";
import assert from "node:assert/strict";
import { pendingByProduct, pendingFor, productNeedsRelist, parseRelistQty, stockChanged } from "../lib/relistPending.js";
const rows = [
  { product_id: 2, order_id: 301, is_unique: false, remaining: 1 },
  { product_id: 2, order_id: 300, is_unique: false, remaining: 2 },
  { product_id: 1, order_id: 300, is_unique: true, remaining: 1 },
  { product_id: 4, order_id: 302, is_unique: true, remaining: 2 },
  { product_id: 5, order_id: 0, is_unique: false, remaining: 1 },
  { product_id: 6, order_id: 9, is_unique: false, remaining: 0 },
  null, { product_id: "7", order_id: 9, remaining: 1 }];
test("regroupement par bijou", () => {
  const m = pendingByProduct(rows);
  assert.deepEqual([...m.keys()].sort(), [1, 2]);
  assert.equal(m.get(2).remaining, 3);
  assert.deepEqual(m.get(2).orders.map((o) => o.order_id), [300, 301]);
});
test("entrees absentes", () => { assert.equal(pendingByProduct(null).size, 0); assert.equal(pendingFor(null, new Map()), null); assert.equal(pendingFor({ id: 1 }, null), null); });
test("signal", () => {
  const m = pendingByProduct(rows);
  assert.ok(productNeedsRelist({ id: 2 }, m));
  assert.ok(productNeedsRelist({ id: "1" }, m));
  assert.ok(!productNeedsRelist({ id: 3 }, m));
});
for (const [t, max, want] of [["1", 3, 1], ["3", 3, 3], [" 2 ", 3, 2], ["4", 3, null], ["0", 3, null], ["-1", 3, null], ["1.5", 3, null], ["", 3, null], ["abc", 3, null], ["1", 0, null]])
  test(`quantite ${JSON.stringify(t)} max ${max}`, () => assert.equal(parseRelistQty(t, max), want));
test("stock : nouveau bijou toujours envoye", () => assert.ok(stockChanged({ id: null, stock: 0 })));
test("stock : non modifie => non envoye", () => assert.ok(!stockChanged({ id: 2, stock: 4, _stockBaseline: 4 })));
test("stock : saisi en texte identique => non envoye", () => assert.ok(!stockChanged({ id: 2, stock: "4", _stockBaseline: 4 })));
test("stock : modifie => envoye", () => assert.ok(stockChanged({ id: 2, stock: "6", _stockBaseline: 4 })));
