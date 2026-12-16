// ZENORIA_MP3_5C_PART2
// ============================================================
// lib/relistPending.js — outils purs (sans import) pour Produits > Bijoux.
// Source : admin_relist_pending() = [{ product_id, order_id, is_unique, remaining }],
// une ligne par commande remboursee dont des exemplaires restent a remettre en vente.
// Le signal « À remettre en vente » reste affiche tant que remaining > 0 (decision Q-MP3-11).
// ============================================================
const posInt = (n) => Number.isSafeInteger(n) && n > 0;
// Map product_id -> { remaining, orders: [{ order_id, remaining, is_unique }] }. Ignore toute ligne incoherente.
export function pendingByProduct(rows) {
  const map = new Map();
  if (!Array.isArray(rows)) return map;
  for (const r of rows) {
    if (!r || !posInt(r.product_id) || !posInt(r.order_id) || !posInt(r.remaining)) continue;
    if (r.is_unique === true && r.remaining !== 1) continue;
    const e = map.get(r.product_id) || { remaining: 0, orders: [] };
    e.remaining += r.remaining;
    e.orders.push({ order_id: r.order_id, remaining: r.remaining, is_unique: r.is_unique === true });
    map.set(r.product_id, e);
  }
  for (const e of map.values()) e.orders.sort((a, b) => a.order_id - b.order_id);
  return map;
}
export function pendingFor(product, pending) {
  if (!product || !(pending instanceof Map)) return null;
  return pending.get(Number(product.id)) || null;
}
export function productNeedsRelist(product, pending) {
  const e = pendingFor(product, pending);
  return Boolean(e) && e.remaining > 0;
}
// Saisie d'une quantite : entier de 1 a max, sinon null (jamais de correction silencieuse).
export function parseRelistQty(text, max) {
  const t = String(text ?? "").trim();
  if (!/^\d{1,4}$/.test(t) || !posInt(max)) return null;
  const n = Number(t);
  return n >= 1 && n <= max ? n : null;
}
// Le stock n'est envoye a l'enregistrement de la fiche que s'il a ete modifie dans le formulaire :
// une remise en vente faite entre l'ouverture et l'enregistrement n'est jamais ecrasee.
export function stockChanged(form) {
  if (!form || !form.id) return true;
  return String(form.stock ?? "") !== String(form._stockBaseline ?? "");
}
