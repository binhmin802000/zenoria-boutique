// ZENORIA_ADMIN_REFUND_V1
// ============================================================
// lib/refundActions.js
//
// Outils purs (sans import) pour le bouton « Enregistrer un remboursement » de CRM › Commandes.
// L'action appelle la fonction SQL admin_refund_order(p_order_id, p_amount, p_date, p_reason), qui :
//  - exige un compte administrateur (is_admin) et une commande payee, expediee ou livree ;
//  - exige une date comprise entre le jour de la commande et aujourd'hui (heure de Paris) ;
//  - exige un montant > 0 et <= total, et un motif de 1 a 500 caracteres ;
//  - passe la commande en « refunded » et ecrit une ligne d'historique.
// Elle N'APPELLE PAS Stripe : elle enregistre un remboursement deja effectue.
// Les controles ci-dessous evitent un aller-retour inutile ; la base reste la reference.
// ============================================================

export const REFUNDABLE_STATUSES = Object.freeze(["paid", "shipped", "delivered"]);
export const REFUND_REASON_MAX = 500;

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

export function refundErrorMessage(err) {
  const msg = String((err && err.message) || err || "");
  if (/FORBIDDEN/.test(msg)) return "Action réservée aux administratrices.";
  if (/ORDER_NOT_FOUND/.test(msg)) return "Commande introuvable.";
  if (/ORDER_STATE/.test(msg)) return "Cette commande ne peut plus être marquée remboursée (statut changé). Actualisez la liste.";
  if (/INVALID_DATE/.test(msg)) return "La date du remboursement doit être comprise entre la date de la commande et aujourd'hui.";
  if (/INVALID_AMOUNT/.test(msg)) return "Montant de remboursement invalide.";
  if (/INVALID_REASON/.test(msg)) return "Indiquez un motif (500 caractères maximum).";
  return "Action impossible pour le moment. Réessayez dans un instant.";
}
