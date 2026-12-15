// Tests de lib/refundActions.js (ZENORIA_ADMIN_REFUND_V1) — se lancent avec : node tests/refundActions.test.mjs
import { isRefundable, validateRefundForm, refundErrorMessage, REFUNDABLE_STATUSES } from "../lib/refundActions.js";
let ok = true;
const check = (c, m) => {
  ok = ok && c;
  console.log((c ? "OK " : "KO ") + m);
};
// 1. Statuts remboursables
check(REFUNDABLE_STATUSES.join() === "paid,shipped,delivered", "statuts remboursables = paid, shipped, delivered");
for (const s of ["paid", "shipped", "delivered"]) check(isRefundable({ status: s }) === true, "remboursable : " + s);
for (const s of ["pending", "pending_transfer", "cancelled", "expired", "refunded"]) check(isRefundable({ status: s }) === false, "non remboursable : " + s);
check(isRefundable(null) === false, "commande absente : non remboursable");
// 2. Formulaire
const base = { date: "2026-12-15", minDay: "2026-12-15", today: "2026-12-15", reason: "Test recette" };
check(validateRefundForm(base) === "", "formulaire valide accepté");
check(validateRefundForm({ ...base, date: "" }) !== "", "date vide refusée");
check(validateRefundForm({ ...base, date: "15/12/2026" }) !== "", "date mal formée refusée");
check(/comprise/.test(validateRefundForm({ ...base, date: "2026-12-16" })), "date future refusée");
check(/comprise/.test(validateRefundForm({ ...base, date: "2026-12-14" })), "date antérieure à la commande refusée");
check(validateRefundForm({ ...base, reason: "   " }) !== "", "motif vide (espaces) refusé");
check(validateRefundForm({ ...base, reason: "x".repeat(500) }) === "", "motif de 500 caractères accepté");
check(validateRefundForm({ ...base, reason: "x".repeat(501) }) !== "", "motif de 501 caractères refusé");
check(validateRefundForm({ ...base, minDay: "2026-12-01", date: "2026-12-10" }) === "", "date intermédiaire acceptée");
// 3. Messages d'erreur SQL
const codes = ["FORBIDDEN", "ORDER_NOT_FOUND", "ORDER_STATE", "INVALID_DATE", "INVALID_AMOUNT", "INVALID_REASON"];
const msgs = codes.map((c) => refundErrorMessage({ message: c }));
check(new Set(msgs).size === codes.length, "un message distinct par code SQL");
check(!msgs.some((m) => /Réessayez/.test(m)), "aucun code connu ne tombe sur le message générique");
check(/Réessayez/.test(refundErrorMessage(new Error("network"))), "erreur inconnue : message générique");
check(refundErrorMessage("ORDER_STATE") === msgs[2], "accepte aussi une chaîne");
check(/Réessayez/.test(refundErrorMessage(null)), "erreur nulle : message générique");
console.log(ok ? "\nTOUS LES TESTS OK" : "\nECHEC");
process.exit(ok ? 0 : 1);
