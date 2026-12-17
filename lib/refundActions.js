// ZENORIA_ADMIN_REFUND_V1 + ZENORIA_MP3_5B_FULL_REFUND
// ============================================================
// lib/refundActions.js
//
// Outils purs (sans import) pour le bouton « Enregistrer un remboursement » de CRM › Commandes.
// L'action appelle la fonction SQL admin_refund_order(p_order_id, p_amount, p_date, p_reason), qui :
//  - exige un compte administrateur (is_admin) et une commande payee, expediee ou livree ;
//  - MP3-5b : exige un remboursement INTEGRAL du montant reellement encaisse
//    (virement : transfer_received_amount ; carte : total) ; montant inconnu = refus ;
//  - exige une date comprise entre le jour de l'encaissement et aujourd'hui (heure de Paris) ;
//  - exige un motif de 1 a 500 caracteres (non visible par la cliente) ;
//  - passe la commande en « refunded » et ecrit une ligne d'historique.
// Elle N'APPELLE PAS Stripe : elle enregistre un remboursement deja effectue.
// Aucune remise en vente automatique. Les controles ci-dessous evitent un aller-retour inutile ; la base reste la reference.
// ============================================================
export const REFUNDABLE_STATUSES = Object.freeze(["paid", "shipped", "delivered"]);
export const REFUND_REASON_MAX = 500;
export const REFUND_AMOUNT_MAX = 1000000;
export function isRefundable(order) {
  return Boolean(order) && REFUNDABLE_STATUSES.includes(order.status);
}
const DAY_RE = /^\d{4}-\d{2}-\d{2}$/;
// Jours au format AAAA-MM-JJ (jour calendaire de Paris) : la comparaison de chaines suffit.
export function validateRefundForm({ date, minDay, today, reason }) {
  const d = String(date || "");
  if (!DAY_RE.test(d)) return "Indiquez la date du remboursement.";
  if (DAY_RE.test(String(minDay || "")) && d < minDay) return refundErrorMessage("INVALID_DATE");
  if (DAY_RE.test(String(today || "")) && d > today) return refundErrorMessage("INVALID_DATE");
  const r = String(reason || "").trim();
  if (!r) return "Indiquez le motif du remboursement.";
  if (r.length > REFUND_REASON_MAX) return "Le motif est trop long (500 caractères maximum).";
  return "";
}
// MP3-5b : montant strictement positif, au centime, plafonne.
export function isRefundMoney(n) {
  return typeof n === "number" && Number.isFinite(n) && n > 0 && n <= REFUND_AMOUNT_MAX &&
    Math.abs(n * 100 - Math.round(n * 100)) < 1e-6;
}
function toNumber(v) {
  if (v === null || v === undefined || v === "" || typeof v === "boolean") return NaN;
  return typeof v === "number" ? v : Number(v);
}
// MP3-5b : montant integral a rembourser = montant reellement encaisse. null si inconnu ou invalide.
export function refundableAmount(order) {
  if (!order) return null;
  let v = NaN;
  if (order.payment_method === "transfer") v = toNumber(order.transfer_received_amount);
  else if (order.payment_method === "card") v = toNumber(order.total);
  return isRefundMoney(v) ? Math.round(v * 100) / 100 : null;
}
// MP3-5b : instant a partir duquel un remboursement peut etre date (encaissement, sinon creation).
export function refundMinInstant(order) {
  if (!order) return null;
  const paidAt = order.payment_method === "transfer"
    ? (order.transfer_received_at || order.paid_at)
    : order.paid_at;
  return paidAt || order.created_at || null;
}
// MP3-5b : controle du remboursement integral et de la confirmation bancaire.
export function validateFullRefund({ amount, confirmed }) {
  if (amount === null || amount === undefined) return refundErrorMessage("AMOUNT_UNKNOWN");
  if (!isRefundMoney(amount)) return refundErrorMessage("INVALID_AMOUNT");
  if (confirmed !== true) return "Confirmez que le remboursement bancaire a déjà été effectué.";
  return "";
}
export function refundErrorMessage(err) {
  const msg = String((err && err.message) || err || "");
  if (/FORBIDDEN/.test(msg)) return "Action réservée aux administratrices.";
  if (/ORDER_NOT_FOUND/.test(msg)) return "Commande introuvable.";
  if (/ORDER_STATE/.test(msg)) return "Cette commande ne peut plus être marquée remboursée (statut changé). Actualisez la liste.";
  if (/INVALID_DATE/.test(msg)) return "La date du remboursement doit être comprise entre la date de l'encaissement et aujourd'hui.";
  if (/AMOUNT_UNKNOWN/.test(msg)) return "Montant encaissé inconnu : vérifiez l'encaissement avant d'enregistrer un remboursement.";
  if (/REFUND_NOT_FULL/.test(msg)) return "Seul le remboursement intégral du montant encaissé peut être enregistré.";
  if (/INVALID_AMOUNT/.test(msg)) return "Montant de remboursement invalide.";
  if (/INVALID_REASON/.test(msg)) return "Indiquez un motif (500 caractères maximum).";
  return "Action impossible pour le moment. Réessayez dans un instant.";
}
