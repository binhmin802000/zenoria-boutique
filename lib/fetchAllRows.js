// ZENORIA_M1A_PAGINATION : lecture complete d'une table, page par page.
// Supabase (PostgREST) ne renvoie jamais plus d'un plafond de lignes par requete (« Max rows », 1 000 par defaut),
// sans signaler la troncature. Cette fonction enchaine les pages jusqu'a une page VIDE : elle reste juste meme si
// le plafond reel du serveur est inferieur a la taille de page demandee.
// Regles :
//  - buildQuery() doit renvoyer une requete NEUVE, triee sur une cle unique (ex. .order("id")), sinon les pages
//    peuvent se chevaucher ou laisser des trous ;
//  - toute erreur sur une page renvoie { data: null, error } : jamais de liste partielle ;
//  - les doublons eventuels (ligne ajoutee pendant la lecture) sont retires grace a dedupeKey.
export const PAGE_SIZE = 1000;
export const MAX_PAGES = 500; // 500 000 lignes : garde-fou contre une boucle sans fin

export async function fetchAllRows(buildQuery, { pageSize = PAGE_SIZE, maxPages = MAX_PAGES, dedupeKey = "id" } = {}) {
  const rows = [];
  const seen = dedupeKey ? new Set() : null;
  let from = 0;
  for (let page = 0; page < maxPages; page++) {
    let res;
    try {
      res = await buildQuery().range(from, from + pageSize - 1);
    } catch (e) {
      return { data: null, error: e instanceof Error ? e : new Error(String(e)) };
    }
    if (!res || res.error) return { data: null, error: (res && res.error) || new Error("PAGE_UNAVAILABLE") };
    const batch = Array.isArray(res.data) ? res.data : [];
    if (batch.length === 0) return { data: rows, error: null };
    for (const row of batch) {
      if (seen && row && row[dedupeKey] !== undefined && row[dedupeKey] !== null) {
        if (seen.has(row[dedupeKey])) continue;
        seen.add(row[dedupeKey]);
      }
      rows.push(row);
    }
    from += batch.length;
  }
  return { data: null, error: new Error("PAGINATION_LIMIT") };
}

// ZENORIA_M1A_PAGINATION : message d'erreur du CRM si une des trois lectures echoue ("" si tout est lu).
// Sans articles ou sans historique, une commande serait affichee incomplete : on prefere ne rien afficher.
export function crmLoadFailure({ ordersErr, itemsErr, historyErr } = {}) {
  const parts = [];
  if (ordersErr) parts.push("commandes");
  if (itemsErr) parts.push("articles des commandes");
  if (historyErr) parts.push("historique des statuts");
  if (parts.length === 0) return "";
  const first = ordersErr || itemsErr || historyErr;
  const detail = first && first.message ? " (" + first.message + ")" : "";
  return "Impossible de charger toutes les données (" + parts.join(", ") + ")" + detail + ". Aucune liste partielle n'est affichée : cliquez sur Actualiser.";
}
