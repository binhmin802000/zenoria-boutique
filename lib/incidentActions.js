// ZENORIA_MP3_5D_INCIDENTS
// ============================================================
// lib/incidentActions.js : outils purs (sans import) pour les incidents d'encaissement.
// SQL : admin_open_payment_incident, admin_resolve_incident_refund, admin_resolve_incident_confirm,
// admin_payment_incidents. La base reste la reference (verrous, droits, regles).
// Un virement recu n'est jamais perdu : il est enregistre dans un incident tant qu'il ne peut pas
// etre encaisse normalement. Aucune facture tant que l'incident n'est pas resolu par encaissement.
// ============================================================
export const INCIDENT_NOTE_MAX = 500;
export const INCIDENT_REASONS = Object.freeze({
  order_cancelled: "Commande déjà annulée",
  stock_unavailable: "Stock insuffisant",
  piece_unavailable: "Pièce unique déjà réservée ou vendue",
  other: "Autre motif",
});
const DAY_RE = /^\d{4}-\d{2}-\d{2}$/;
const money = (n) => typeof n === "number" && Number.isFinite(n) && n > 0 && n <= 1000000 && Math.abs(n * 100 - Math.round(n * 100)) < 1e-6;
// Saisie « 95,50 » ou « 95.5 » -> nombre au centime, sinon null (jamais d'arrondi silencieux).
export function parseIncidentAmount(text) {
  const t = String(text ?? "").trim().replace(/\s+/g, "").replace(/€$/, "").replace(",", ".");
  if (!/^\d{1,7}(\.\d{1,2})?$/.test(t)) return null;
  const n = Number(t);
  return money(n) ? n : null;
}
// Motifs proposes selon l'etat de la commande (meme regle que le SQL).
export function reasonsFor(order) {
  if (!order || order.payment_method !== "transfer") return [];
  if (order.status === "cancelled") return ["order_cancelled"];
  if (order.status === "pending_transfer") return ["stock_unavailable", "piece_unavailable", "other"];
  return [];
}
export function canOpenIncident(order, openIncident) {
  return reasonsFor(order).length > 0 && !openIncident;
}
export function validateIncidentForm({ order, amount, receivedOn, minDay, today, reason, note }) {
  if (!reasonsFor(order).includes(reason)) return "Choisissez un motif.";
  if (amount === null || !money(amount)) return "Saisissez le montant reçu (au centime).";
  const d = String(receivedOn || "");
  if (!DAY_RE.test(d)) return "Indiquez la date de réception du virement.";
  if ((DAY_RE.test(String(minDay || "")) && d < minDay) || (DAY_RE.test(String(today || "")) && d > today)) return incidentErrorMessage("INVALID_DATE");
  const n = String(note ?? "").trim();
  if (n.length > INCIDENT_NOTE_MAX) return incidentErrorMessage("INVALID_NOTE");
  if (reason === "other" && !n) return incidentErrorMessage("NOTE_REQUIRED");
  return "";
}
export function validateIncidentRefund({ date, minDay, today, reason, confirmed }) {
  const d = String(date || "");
  if (!DAY_RE.test(d)) return "Indiquez la date du remboursement.";
  if ((DAY_RE.test(String(minDay || "")) && d < minDay) || (DAY_RE.test(String(today || "")) && d > today)) return incidentErrorMessage("INVALID_DATE");
  const r = String(reason ?? "").trim();
  if (!r) return "Indiquez le motif du remboursement.";
  if (r.length > INCIDENT_NOTE_MAX) return "Le motif est trop long (500 caractères maximum).";
  if (confirmed !== true) return "Confirmez que le virement a déjà été remboursé.";
  return "";
}
export function openIncidentCount(list) {
  return Array.isArray(list) ? list.filter((i) => i && i.status === "open").length : 0;
}
export function openIncidentFor(orderId, list) {
  if (!Array.isArray(list)) return null;
  return list.find((i) => i && i.status === "open" && Number(i.order_id) === Number(orderId)) || null;
}
export function incidentErrorMessage(err) {
  const m = String((err && err.message) || err || "");
  if (/FORBIDDEN/.test(m)) return "Action réservée aux administratrices.";
  if (/INCIDENT_NOT_FOUND/.test(m)) return "Incident introuvable.";
  if (/INCIDENT_STATE/.test(m)) return "Cet incident est déjà résolu. Actualisez la commande.";
  if (/INCIDENT_OPEN/.test(m)) return "Un incident d'encaissement est ouvert : résolvez-le avant toute autre action sur cette commande.";
  if (/ORDER_NOT_FOUND/.test(m)) return "Commande introuvable.";
  if (/ORDER_STATE/.test(m)) return "L'état de la commande ne permet pas cette action. Actualisez la commande.";
  if (/PIECE_UNAVAILABLE/.test(m)) return "Une pièce unique n'est plus disponible : encaissement impossible. Remboursez le virement.";
  if (/STOCK_UNAVAILABLE|STOCK_INSUFFICIENT/.test(m)) return "Stock insuffisant : régularisez le stock ou remboursez le virement.";
  if (/INVALID_AMOUNT/.test(m)) return "Montant reçu invalide (au centime, supérieur à 0).";
  if (/INVALID_DATE/.test(m)) return "La date doit être comprise entre la commande (ou la réception du virement) et aujourd'hui.";
  if (/NOTE_REQUIRED/.test(m)) return "Pour le motif « Autre », une note est obligatoire.";
  if (/INVALID_NOTE/.test(m)) return "La note est trop longue (500 caractères maximum).";
  if (/INVALID_REASON/.test(m)) return "Motif invalide pour cette commande.";
  return "Action impossible pour le moment. Réessayez dans un instant.";
}
