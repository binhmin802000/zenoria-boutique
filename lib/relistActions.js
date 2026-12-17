// ZENORIA_MP3_5C_RELIST
// ============================================================
// lib/relistActions.js — outils purs (sans import) pour la remise en vente apres remboursement.
// SQL : admin_relist_status(p_order_id) pour la lecture, admin_relist_items(p_order_id, p_items, p_note)
// pour l'action (p_items = [{ product_id, qty }] en individuel, null en global).
// Aucune remise en vente automatique : action volontaire apres controle du bijou retourne.
// La base reste la reference (verrous, quantites restantes, droits administrateur).
// ============================================================
export const RELIST_NOTE_MAX = 500;
const posInt = (n) => Number.isSafeInteger(n) && n > 0;

// Lignes encore remettables en vente, a partir de admin_relist_status. Ignore toute ligne incoherente.
export function relistableLines(status) {
  if (!status || status.relistable !== true || !Array.isArray(status.lines)) return [];
  return status.lines.filter((l) => l && posInt(l.product_id) && Number.isInteger(l.remaining) && l.remaining > 0
    && Number.isInteger(l.purchased) && l.remaining <= l.purchased && (!l.is_unique || l.remaining === 1));
}
export function remainingCount(status) {
  return relistableLines(status).reduce((s, l) => s + l.remaining, 0);
}
export function needsRelist(status) {
  return remainingCount(status) > 0;
}

// Selection individuelle -> p_items. Refuse plutot que corriger : jamais de quantite modifiee en silence.
export function buildRelistItems(status, selection) {
  const lines = new Map(relistableLines(status).map((l) => [l.product_id, l]));
  if (!Array.isArray(selection) || selection.length === 0) return { ok: false, code: "INVALID_ITEMS" };
  const seen = new Set(), items = [];
  for (const s of selection) {
    const id = s && s.product_id, qty = s && s.qty;
    if (!posInt(id) || seen.has(id)) return { ok: false, code: "INVALID_ITEMS" };
    if (!posInt(qty)) return { ok: false, code: "INVALID_ITEMS" };
    const line = lines.get(id);
    if (!line) return { ok: false, code: "NOT_RELISTABLE" };
    if (qty > line.remaining) return { ok: false, code: "RELIST_QTY_EXCEEDED" };
    seen.add(id);
    items.push({ product_id: id, qty });
  }
  return { ok: true, items };
}
export function normalizeRelistNote(note) {
  const n = String(note ?? "").trim();
  if (n.length > RELIST_NOTE_MAX) return { ok: false, code: "INVALID_NOTE" };
  return { ok: true, note: n || null };
}
export function relistErrorMessage(err) {
  const m = String((err && err.message) || err || "");
  if (/FORBIDDEN/.test(m)) return "Droits insuffisants pour remettre en vente.";
  if (/ORDER_NOT_FOUND/.test(m)) return "Commande introuvable.";
  if (/ORDER_STATE/.test(m)) return "Cette commande n'est pas (ou plus) au statut « Remboursée ».";
  if (/NOTHING_TO_RELIST/.test(m)) return "Il n'y a plus rien à remettre en vente pour cette commande.";
  if (/NOT_RELISTABLE/.test(m)) return "Ce bijou n'est pas à remettre en vente pour cette commande.";
  if (/RELIST_QTY_EXCEEDED/.test(m)) return "Quantité supérieure à ce qui reste à remettre en vente. Actualisez la commande.";
  if (/INVALID_NOTE/.test(m)) return "La note est trop longue (500 caractères maximum).";
  if (/INVALID_ITEMS/.test(m)) return "Sélection invalide. Actualisez la commande.";
  if (/STOCK_INVALID|RELIST_STATE|CONCURRENT_CHANGE/.test(m)) return "Le stock de ce bijou est incohérent : vérifiez sa fiche avant de réessayer.";
  return "Remise en vente impossible pour le moment. Réessayez dans un instant.";
}
