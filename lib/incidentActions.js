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
// ZENORIA_L6_ETAT_INCONNU (decision D1 = A) : une lecture des incidents qui echoue n'est JAMAIS « zero incident ».
// Resultat de admin_payment_incidents -> { state: "ok", list } ou { state: "error", message }.
export function incidentsLoadResult(res, thrown) {
  if (!thrown && res && !res.error && Array.isArray(res.data)) return { state: "ok", list: res.data };
  const e = thrown || (res && res.error) || null;
  const m = String((e && ((e.code || "") + " " + (e.message || ""))) || "");
  if (/PGRST202|could not find the function|schema cache|does not exist/i.test(m))
    return { state: "error", message: "Le module des incidents d'encaissement n'est pas installé sur la base (SQL L6 absent)." };
  if (/FORBIDDEN|42501|permission denied/i.test(m))
    return { state: "error", message: "Droits insuffisants pour lire les incidents d'encaissement." };
  if (!thrown && res && !res.error) return { state: "error", message: "Réponse inattendue lors de la lecture des incidents d'encaissement." };
  return { state: "error", message: "Les incidents d'encaissement n'ont pas pu être chargés (connexion ou serveur indisponible)." };
}
// Actions sensibles (virement en attente, ouverture/resolution d'incident) bloquees tant que l'etat
// des incidents n'est pas connu avec certitude : chargement en cours, panne, droits, SQL absent.
export function incidentActionsBlocked(order, incidentsState) {
  if (!order || order.payment_method !== "transfer") return false;
  if (!["pending_transfer", "cancelled"].includes(order.status)) return false;
  return incidentsState !== "ok";
}
// ZENORIA_L6_COMPTEURS (etape C) : compteur d'incidents ouverts pour l'Accueil et le menu.
//  - E2 / D1 : lecture en erreur (panne, droits, SQL absent) -> known=false, count=null (jamais 0).
//  - E3 / D2 : en mode Production effectif, les incidents des commandes de TEST ne sont pas comptes
//    (ils restent consultables dans CRM > Commandes). Mode illisible ou commande introuvable -> compte (cas sur).
//  - E4 : frozenIds = commandes gelees par un incident ouvert (toutes), a exclure des alertes d'annulation.
// productionMode : true (Production), false (Test) ou null (illisible). ordersById : Map(id -> { is_test }).
export function readProductionMode(row) {
  const v = row && row.value;
  return v && typeof v.enabled === "boolean" ? v.enabled : null;
}
export function incidentCounter({ incidentsResult, productionMode, ordersById }) {
  if (!incidentsResult || incidentsResult.state !== "ok" || !Array.isArray(incidentsResult.list))
    return { known: false, count: null, frozenIds: new Set(), includeTest: productionMode !== true };
  const open = incidentsResult.list.filter((i) => i && i.status === "open");
  const frozenIds = new Set(open.map((i) => Number(i.order_id)));
  const map = ordersById instanceof Map ? ordersById : new Map();
  const counted = productionMode === true
    ? open.filter((i) => { const o = map.get(Number(i.order_id)); return !(o && o.is_test === true); })
    : open;
  return { known: true, count: counted.length, frozenIds, includeTest: productionMode !== true };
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
  // ZENORIA_L6_ERREURS_STOCK : codes reels de reserve_order_items / consume_order_items / admin_confirm_transfer
  // (reactivation et encaissement apres incident). Rien n'est modifie en base quand ils sont leves.
  if (/PIECE_CONFLICT/.test(m)) return "Une pièce unique de cette commande est déjà réservée ou vendue par une autre commande : encaissement impossible. Remboursez le virement.";
  if (/PRODUCT_UNAVAILABLE/.test(m)) return "Un bijou de cette commande n'est plus en ligne : remettez-le en ligne ou remboursez le virement.";
  if (/RESERVATION_MISSING|RESERVATION_MISMATCH|UNIQUE_QTY|INVALID_ITEMS/.test(m)) return "La réservation des bijoux de cette commande est incohérente : rien n'a été modifié. Actualisez la commande ; si le problème persiste, remboursez le virement.";
  if (/INVALID_AMOUNT/.test(m)) return "Montant reçu invalide (au centime, supérieur à 0).";
  if (/INVALID_DATE/.test(m)) return "La date doit être comprise entre la commande (ou la réception du virement) et aujourd'hui.";
  if (/NOTE_REQUIRED/.test(m)) return "Pour le motif « Autre », une note est obligatoire.";
  if (/INVALID_NOTE/.test(m)) return "La note est trop longue (500 caractères maximum).";
  if (/INVALID_REASON/.test(m)) return "Motif invalide pour cette commande.";
  return "Action impossible pour le moment. Réessayez dans un instant.";
}
