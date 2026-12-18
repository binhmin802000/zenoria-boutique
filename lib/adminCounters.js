// ZENORIA_HOME_5D_V1 : compteurs du tableau de bord (Accueil) et du menu de l'administration.
// Chaque compteur reprend la règle de l'écran qui le détaille, pour que les chiffres soient les mêmes partout :
//  - virement en alerte : même règle que CRM > Commandes (isAutoCancelAlert + délai de grâce de Moyens de paiement)
//  - avis en retard     : même règle que CRM > Avis (jours ouvrés, REVIEWS_RULES.moderationDays)
//  - demandes RGPD      : demandes de la table data_requests au statut « pending »
//  - stock              : colonne stock des bijoux en ligne ; pièces uniques = réservations (product_holds)
// Une requête qui échoue laisse son compteur à 0 et est listée dans « failed » : l'Accueil l'indique, rien ne casse.
import { useCallback, useEffect, useState } from "react";
import { supabase } from "@/lib/supabase";
import { fetchAllRows } from "@/lib/fetchAllRows"; // ZENORIA_M1A_PAGINATION
import { BANK_TRANSFER_KEY, parseBankTransfer, autoCancelAt, isAutoCancelAlert } from "@/lib/paymentSettings";
import { pieceStateFor } from "@/lib/pieceLock";
import { REVIEWS_RULES } from "@/lib/reviewsSettings";
import { loadFlaggedAccounts } from "@/lib/flaggedAccounts";
import { parisDay } from "@/lib/dates";
import { incidentsLoadResult, incidentCounter, readProductionMode } from "@/lib/incidentActions"; // ZENORIA_L6_COMPTEURS

// ZENORIA_O2_COMPTEURS_MODE : les commandes et avis de test suivent le mode Production effectif (même règle que les
// incidents, décision L6 D2) : mode Test = comptés ; mode Production = exclus ; mode illisible = tout compté et signalé.
export function countsTestData(productionMode) {
  return productionMode !== true;
}
// ZENORIA_M1C_CASE_TEST : case TEST du CRM ouvert depuis le menu = meme regle que les compteurs.
// Mode Test -> cochee ; mode Production -> decochee ; mode illisible -> cochee (tout compte, comme les compteurs, qui le signalent).
export function crmIncludeTestFromMode(productionMode) {
  return countsTestData(productionMode);
}
// Délai légal de réponse à une demande RGPD (un mois) et seuil à partir duquel la demande passe en rouge.
export const RGPD_LEGAL_DAYS = 30;
export const RGPD_ALERT_DAYS = 25;

// --- Passage d'un filtre de l'Accueil vers CRM > Commandes (lu une seule fois par AdminOrders à l'ouverture) ---
let ordersHandoff = null;
export function setOrdersHandoff(value) {
  ordersHandoff = value || null;
}
export function peekOrdersHandoff() {
  return ordersHandoff;
}
export function clearOrdersHandoff() {
  ordersHandoff = null;
}

// ZENORIA_HOME_5D2_V1 : filtre de la liste des bijoux ouvert depuis les tuiles « État du stock » de l'Accueil.
// Mêmes règles que les chiffres des tuiles : seuls les bijoux en ligne comptent ; les pièces uniques se lisent
// dans leurs réservations (pieceStateFor), les autres bijoux dans la colonne stock.
export const STOCK_FILTER_LABELS = {
  out: "Bijoux épuisés",
  last: "Dernier exemplaire",
  reserved: "Pièces uniques réservées",
  unique: "Pièces uniques",
};
export function stockFilterMatches(filter, product, holds) {
  if (!product || product.active !== true) return false;
  const unique = product.is_unique === true;
  const stock = Number(product.stock) || 0;
  if (filter === "out") return !unique && stock <= 0;
  if (filter === "last") return !unique && stock === 1;
  if (filter === "reserved") return unique && pieceStateFor(product.id, holds || []).state === "reserved";
  if (filter === "unique") return unique;
  return true;
}

export const EMPTY_COUNTERS = {
  loaded: false,
  failed: [],
  productionMode: null, // ZENORIA_O2_COMPTEURS_MODE : true / false / null (illisible)
  includeTest: true,
  orders: { alert: 0, incidents: null, incidentsKnown: false, incidentsIncludeTest: true, waiting: 0, waitingTransfer: 0, toShip: 0, open: 0, menu: 0, nextCancel: null }, // ZENORIA_MP3_5E
  reviews: { pending: 0, late: 0, oldestDays: 0, limit: REVIEWS_RULES.moderationDays },
  rgpd: { count: 0, oldestDays: 0 },
  flagged: { count: 0 },
  stock: { known: false, uniqueKnown: false, out: 0, last: 0, uniqueReserved: 0, uniqueAvailable: 0, uniqueSold: 0 },
  month: { label: "", revenue: 0, count: 0, average: 0 },
  todoTotal: 0,
  urgent: false,
};

// Jours ouvrés (lundi à vendredi) écoulés depuis une date : même calcul que l'écran Avis
function businessDaysSince(value) {
  const start = new Date(value);
  const end = new Date();
  let n = 0;
  const d = new Date(start.getFullYear(), start.getMonth(), start.getDate() + 1);
  while (d <= end) {
    const w = d.getDay();
    if (w !== 0 && w !== 6) n += 1;
    d.setDate(d.getDate() + 1);
  }
  return n;
}
function daysSince(value) {
  const t = new Date(value).getTime();
  if (Number.isNaN(t)) return 0;
  return Math.max(0, Math.floor((Date.now() - t) / 86400000));
}

async function safe(label, run, failed) {
  try {
    const res = await run();
    if (!res || res.error) {
      failed.push(label);
      return null;
    }
    return res;
  } catch (e) {
    failed.push(label);
    return null;
  }
}

// ZENORIA_M1B_COMPTEURS_CIBLES : les compteurs ne lisent plus toutes les commandes de l'historique, seulement :
//  - les commandes en cours (statuts utilises par les compteurs : virement attendu, paiement en attente, payee, expediee) ;
//  - les commandes encaissees du mois (payee / expediee / livree, paid_at depuis la veille du 1er du mois, marge fuseau) ;
//  - les commandes liees a un incident ouvert (pour savoir si elles sont de test).
// Les regles de calcul ne changent pas : les memes filtres sont reappliques ensuite, ligne par ligne.
// Chaque lecture passe par fetchAllRows (page par page, tri stable sur id) : jamais de liste tronquee.
export const COUNTER_ACTIVE_STATUSES = ["pending_transfer", "pending", "paid", "shipped"];
export const COUNTER_CASHED_STATUSES = ["paid", "shipped", "delivered"];
const COUNTER_ORDER_FIELDS = "id, status, transfer_due_at, is_test, paid_at, total";
// Borne basse (UTC) de la lecture du mois : veille du 1er du mois de Paris, pour couvrir le decalage horaire.
export function monthReadLowerBound(monthKey) {
  const t = new Date(monthKey + "-01T00:00:00Z").getTime() - 86400000;
  return new Date(t).toISOString();
}
async function loadCounterOrders(monthKey, failed) {
  const [active, cashed] = await Promise.all([
    fetchAllRows(() => supabase.from("orders").select(COUNTER_ORDER_FIELDS).in("status", COUNTER_ACTIVE_STATUSES).order("id", { ascending: true })),
    fetchAllRows(() => supabase.from("orders").select(COUNTER_ORDER_FIELDS).in("status", COUNTER_CASHED_STATUSES).gte("paid_at", monthReadLowerBound(monthKey)).order("id", { ascending: true })),
  ]).catch(() => [null, null]);
  if (!active || active.error || !cashed || cashed.error) {
    failed.push("commandes");
    return null;
  }
  return { active: active.data, cashed: cashed.data };
}
// Commandes des incidents ouverts (statut quelconque) : seule leur marque « test » est utile au compteur d'incidents.
async function loadIncidentOrders(incidentsResult, failed) {
  if (!incidentsResult || incidentsResult.state !== "ok" || !Array.isArray(incidentsResult.list)) return [];
  const ids = Array.from(new Set(incidentsResult.list.filter((i) => i && i.status === "open").map((i) => Number(i.order_id)).filter((n) => Number.isFinite(n))));
  if (ids.length === 0) return [];
  const res = await fetchAllRows(() => supabase.from("orders").select("id, is_test").in("id", ids).order("id", { ascending: true })).catch(() => null);
  if (!res || res.error) {
    failed.push("commandes des incidents");
    return [];
  }
  return res.data;
}

// ZENORIA_MP3_5E // ZENORIA_L6_COMPTEURS : lecture des incidents d'encaissement ouverts.
// Toute erreur (panne, droits, SQL absent) donne un etat INCONNU, jamais 0 (decision D1 = A).
async function loadOpenIncidents(failed) {
  let result;
  try {
    result = incidentsLoadResult(await supabase.rpc("admin_payment_incidents", { p_status: "open" }), null);
  } catch (e) {
    result = incidentsLoadResult(null, e || new Error("network"));
  }
  if (result.state !== "ok") failed.push("incidents d'encaissement");
  return result;
}
// ZENORIA_L6_COMPTEURS : mode Production effectif (site_settings.production_mode). Illisible -> null.
async function loadProductionMode(failed) {
  try {
    const res = await supabase.from("site_settings").select("value").eq("key", "production_mode").maybeSingle();
    const mode = res && !res.error ? readProductionMode(res.data) : null;
    if (mode === null) failed.push("mode Production");
    return mode;
  } catch (e) {
    failed.push("mode Production");
    return null;
  }
}
export async function loadAdminCounters() {
  const failed = [];
  const monthKey = parisDay(new Date()).slice(0, 7); // ZENORIA_M1B_COMPTEURS_CIBLES
  const [ordersRes, bankRes, reviewsRes, rgpdRes, productsRes, holdsRes, flaggedMap] = await Promise.all([
    loadCounterOrders(monthKey, failed), // ZENORIA_M1B_COMPTEURS_CIBLES
    (async () => {
      try {
        return await supabase.from("site_settings").select("value").eq("key", BANK_TRANSFER_KEY).maybeSingle();
      } catch (e) {
        return null;
      }
    })(),
    safe("avis", () => supabase.from("reviews").select("id, status, created_at, is_test").eq("status", "pending"), failed),
    safe("demandes RGPD", () => supabase.from("data_requests").select("id, status, requested_at").eq("status", "pending"), failed),
    safe("stock", () => supabase.from("products").select("id, stock, active, is_unique"), failed),
    safe("réservations", () => fetchAllRows(() => supabase.from("product_holds").select("id, product_id, order_id, status, expires_at").in("status", ["active", "consumed"]).order("id", { ascending: true })), failed), // ZENORIA_M1A_PAGINATION
    loadFlaggedAccounts(),
  ]);

  const [incidentsResult, productionMode] = await Promise.all([loadOpenIncidents(failed), loadProductionMode(failed)]); // ZENORIA_L6_COMPTEURS
  const allOrders = (ordersRes && ordersRes.active) || []; // ZENORIA_M1B_COMPTEURS_CIBLES : commandes en cours
  const incidentOrders = await loadIncidentOrders(incidentsResult, failed);
  const inc = incidentCounter({ incidentsResult, productionMode, ordersById: new Map(incidentOrders.map((o) => [Number(o.id), o])) });
  const incidentsOpen = inc.known ? inc.count : 0; // inconnu : signale par incidentsKnown=false, pas compte comme 0
  const graceDays = parseBankTransfer(bankRes && !bankRes.error && bankRes.data ? bankRes.data.value : null).grace_days;

  // --- Commandes ---
  const includeTest = countsTestData(productionMode); // ZENORIA_O2_COMPTEURS_MODE
  const orders = allOrders.filter((o) => includeTest || !o.is_test);
  const transfers = orders.filter((o) => o.status === "pending_transfer");
  // ZENORIA_L6_COMPTEURS (E4) : une commande gelee par un incident ouvert ne peut pas etre annulee : elle sort des alertes
  // (comptee une seule fois, dans les incidents). Etat des incidents inconnu : rien n'est exclu (cas sur).
  const alerts = transfers.filter((o) => isAutoCancelAlert(o.transfer_due_at, graceDays) && !inc.frozenIds.has(Number(o.id)));
  let nextCancel = null;
  let nextTime = Infinity;
  alerts.forEach((o) => {
    const raw = autoCancelAt(o.transfer_due_at, graceDays);
    const t = raw ? new Date(raw).getTime() : NaN;
    if (!Number.isNaN(t) && t < nextTime) {
      nextTime = t;
      nextCancel = raw;
    }
  });
  const toShip = orders.filter((o) => o.status === "paid").length;
  const ordersOut = {
    alert: alerts.length,
    waiting: orders.filter((o) => o.status === "pending_transfer" || o.status === "pending").length,
    waitingTransfer: transfers.length,
    toShip,
    open: orders.filter((o) => ["pending_transfer", "paid", "shipped"].includes(o.status)).length,
    incidents: inc.known ? inc.count : null, // ZENORIA_L6_COMPTEURS : null = etat inconnu
    incidentsKnown: inc.known,
    incidentsIncludeTest: inc.includeTest,
    menu: alerts.length + toShip + incidentsOpen, // ZENORIA_MP3_5E
    nextCancel,
  };

  // --- Mois en cours (date d'encaissement, jour de Paris) ---
  const monthOrders = ((ordersRes && ordersRes.cashed) || []).filter((o) => includeTest || !o.is_test); // ZENORIA_M1B_COMPTEURS_CIBLES
  const cashed = monthOrders.filter((o) => ["paid", "shipped", "delivered"].includes(o.status) && o.paid_at && parisDay(o.paid_at).slice(0, 7) === monthKey);
  const revenue = cashed.reduce((s, o) => s + Number(o.total || 0), 0);
  const month = {
    label: new Date().toLocaleDateString("fr-FR", { month: "long", year: "numeric", timeZone: "Europe/Paris" }),
    revenue,
    count: cashed.length,
    average: cashed.length ? revenue / cashed.length : 0,
  };

  // --- Avis et RGPD ---
  const pendingReviews = ((reviewsRes && reviewsRes.data) || []).filter((r) => includeTest || !r.is_test); // ZENORIA_O2_COMPTEURS_MODE
  const ages = pendingReviews.map((r) => businessDaysSince(r.created_at));
  const reviews = {
    pending: pendingReviews.length,
    late: ages.filter((n) => n > REVIEWS_RULES.moderationDays).length,
    oldestDays: ages.length ? Math.max(...ages) : 0,
    limit: REVIEWS_RULES.moderationDays,
  };
  const pendingRequests = (rgpdRes && rgpdRes.data) || [];
  const rgpd = {
    count: pendingRequests.length,
    oldestDays: pendingRequests.length ? Math.max(...pendingRequests.map((r) => daysSince(r.requested_at))) : 0,
  };

  // --- Stock : uniquement les bijoux en ligne ---
  const products = ((productsRes && productsRes.data) || []).filter((p) => p.active === true);
  const holds = (holdsRes && holdsRes.data) || [];
  const normal = products.filter((p) => p.is_unique !== true);
  const unique = products.filter((p) => p.is_unique === true);
  const states = unique.map((p) => pieceStateFor(p.id, holds).state);
  const stock = {
    known: Boolean(productsRes),
    uniqueKnown: Boolean(productsRes) && Boolean(holdsRes),
    out: normal.filter((p) => (Number(p.stock) || 0) <= 0).length,
    last: normal.filter((p) => (Number(p.stock) || 0) === 1).length,
    uniqueReserved: states.filter((s) => s === "reserved").length,
    uniqueAvailable: states.filter((s) => s === "available").length,
    uniqueSold: states.filter((s) => s === "sold").length,
  };

  const todoTotal = ordersOut.menu + reviews.pending + rgpd.count;
  return {
    loaded: true,
    failed,
    productionMode, // ZENORIA_O2_COMPTEURS_MODE
    includeTest,
    orders: ordersOut,
    reviews,
    rgpd,
    flagged: { count: flaggedMap ? flaggedMap.size : 0 },
    stock,
    month,
    todoTotal,
    urgent: ordersOut.alert > 0 || ordersOut.incidents > 0 || !ordersOut.incidentsKnown || /* ZENORIA_MP3_5E // ZENORIA_L6_COMPTEURS */ reviews.late > 0 || (rgpd.count > 0 && rgpd.oldestDays >= RGPD_ALERT_DAYS),
  };
}

// refreshKey : toute valeur qui change quand il faut relire les compteurs (par exemple l'onglet affiché)
export function useAdminCounters(enabled, refreshKey) {
  const [state, setState] = useState(EMPTY_COUNTERS);
  const [tick, setTick] = useState(0);
  useEffect(() => {
    if (!enabled) return undefined;
    let alive = true;
    loadAdminCounters().then((c) => {
      if (alive) setState(c);
    });
    return () => {
      alive = false;
    };
  }, [enabled, refreshKey, tick]);
  const reload = useCallback(() => setTick((t) => t + 1), []);
  return { ...state, reload };
}
