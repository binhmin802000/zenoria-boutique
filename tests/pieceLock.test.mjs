// Tests de lib/pieceLock.js (ZENORIA_ADMIN_RELIST_SIGNAL_V1) — se lancent avec : node tests/pieceLock.test.mjs
import { pieceStateFor, pieceBadgeLabel, pieceNeedsRelist, relistFilterMatches, RELIST_LABEL } from "../lib/pieceLock.js";
let ok = true;
const check = (c, m) => {
  ok = ok && c;
  console.log((c ? "OK " : "KO ") + m);
};
const NOW = Date.UTC(2026, 11, 15, 12, 0, 0);
const U = (id, extra) => ({ id, is_unique: true, active: true, ...extra });
// 1. Libellé et états existants inchangés
check(RELIST_LABEL === "À remettre en vente", "libellé = « À remettre en vente »");
check(pieceBadgeLabel("sold") === "Vendue" && pieceBadgeLabel("reserved") === "Réservée" && pieceBadgeLabel("available") === "Unique", "libellés existants inchangés");
check(pieceStateFor(1, [{ product_id: 1, order_id: 10, status: "consumed" }], NOW).state === "sold", "pieceStateFor : consumed = sold (inchangé)");
check(pieceStateFor(1, [], NOW).state === "available", "pieceStateFor : aucune réservation = available (inchangé)");
// 2. pieceNeedsRelist
const sold = { state: "sold", orderId: 10 };
check(pieceNeedsRelist(sold, { id: 10, status: "refunded" }) === true, "vendue + commande remboursée : à remettre en vente");
for (const s of ["paid", "shipped", "delivered", "cancelled", "pending"]) check(pieceNeedsRelist(sold, { id: 10, status: s }) === false, "vendue + commande " + s + " : non");
check(pieceNeedsRelist({ state: "reserved", orderId: 10 }, { id: 10, status: "refunded" }) === false, "réservée + commande remboursée : non");
check(pieceNeedsRelist({ state: "available", orderId: null }, { id: 10, status: "refunded" }) === false, "disponible : non");
check(pieceNeedsRelist(sold, undefined) === false, "commande inconnue : non");
check(pieceNeedsRelist(sold, { id: 10 }) === false, "commande sans statut : non");
check(pieceNeedsRelist(null, { status: "refunded" }) === false, "info absente : non");
// 3. relistFilterMatches
const holds = [
  { product_id: 1, order_id: 10, status: "consumed" },
  { product_id: 2, order_id: 11, status: "consumed" },
  { product_id: 3, order_id: 12, status: "active", expires_at: null },
];
const orders = { 10: { id: 10, status: "refunded" }, 11: { id: 11, status: "delivered" }, 12: { id: 12, status: "refunded" } };
check(relistFilterMatches(U(1), holds, orders, NOW) === true, "filtre : pièce 1 (vendue, remboursée) incluse");
check(relistFilterMatches(U(2), holds, orders, NOW) === false, "filtre : pièce 2 (vendue, livrée) exclue");
check(relistFilterMatches(U(3), holds, orders, NOW) === false, "filtre : pièce 3 (réservée) exclue");
check(relistFilterMatches(U(4), holds, orders, NOW) === false, "filtre : pièce 4 (libre) exclue");
check(relistFilterMatches({ id: 1, is_unique: false }, holds, orders, NOW) === false, "filtre : bijou non unique exclu");
check(relistFilterMatches(U(1, { active: false }), holds, orders, NOW) === true, "filtre : pièce masquée mais à remettre en vente incluse");
check(relistFilterMatches(U(1), holds, {}, NOW) === false, "filtre : commandes non chargées = exclue");
check(relistFilterMatches(U(1), holds, null, NOW) === false, "filtre : commandes nulles = exclue");
check(relistFilterMatches(null, holds, orders, NOW) === false, "filtre : produit nul exclu");
check(relistFilterMatches(U(1), [], orders, NOW) === false, "filtre : plus de réservation (déjà remise en vente) = exclue");
console.log(ok ? "\nTOUS LES TESTS OK" : "\nECHEC");
process.exit(ok ? 0 : 1);
