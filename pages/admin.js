import React, { useEffect, useRef, useState } from "react";
import Head from "next/head";
import { Plus, Pencil, Trash2, X, LogOut, Tag, Package, ArrowLeft, Upload, Film, Users, Sparkles, Gauge, Wrench, Activity, Settings, LogIn, Clock, Palette, ShoppingBag, ChevronDown, ChevronLeft, ChevronRight, ShieldCheck, CreditCard, FileText, SlidersHorizontal, Menu } from "lucide-react"; // ZENORIA_ADMIN_NAV_5A_V1 : icônes du groupe Réglages, Menu ajouté par ZENORIA_ADMIN_MOBILE_MENU_V1
import { supabase, getMediaUrl, uploadProductMedia, deleteProductMedia } from "@/lib/supabase";
import AuthModal from "@/components/AuthModal";
import AdminConnections from "@/components/AdminConnections";
import PhotoCropper from "@/components/PhotoCropper";
import VideoCropper from "@/components/VideoCropper";
import AdminSiteMedia from "@/components/AdminSiteMedia";
import AdminQuotas, { QuotaBanner, useQuotaStatus, computeQuotaAlerts } from "@/components/AdminQuotas";
import AdminMaintenance, { MaintenanceBanner, useMaintenanceStatus, isMaintenanceActive } from "@/components/AdminMaintenance";
import AdminHealth from "@/components/AdminHealth";
import AdminFamilies, { useFamilies, FamilyBadge } from "@/components/AdminFamilies";
import AdminBanners from "@/components/AdminBanners";
import { isoToParisLocal } from "@/lib/parisTime";
import { formatOrderReference } from "@/lib/orderDisplay"; // ZENORIA_PIECE_UNIQUE_STEP3_V1
import { parsePieceLockError, pieceLockMessage, pieceStateFor, pieceBadgeLabel, relistErrorMessage, pieceNeedsRelist, relistFilterMatches, RELIST_LABEL } from "@/lib/pieceLock"; // ZENORIA_ADMIN_RELIST_SIGNAL_V1
import { pendingByProduct, pendingFor, productNeedsRelist, parseRelistQty, stockChanged } from "@/lib/relistPending"; // ZENORIA_MP3_5C_PART2
import { relistErrorMessage as relistItemsErrorMessage } from "@/lib/relistActions"; // ZENORIA_MP3_5C_PART2
import { legacyFamilyText, validateDominantColors, cleanDominantColors, DOMINANT_MAX, DOMINANT_NAME_MAX } from "@/lib/families";
import { promoCodeStatus, validatePromoDates, formatParis } from "@/lib/banners";
import { CrmAccounts, AdminOrders } from "@/components/AdminCrm";
import AdminBilling from "@/components/AdminBilling"; // ZENORIA_ADMIN_NAV_5A_V1 : déplacé depuis l'onglet Commandes
import AdminPaymentMethods from "@/components/AdminPaymentMethods"; // ZENORIA_ADMIN_NAV_5A_V1 : déplacé depuis l'onglet Commandes
// ZENORIA_REVIEWS_STEP2_V1 : onglet « Avis »
import AdminReviews from "@/components/AdminReviews";
import AdminDataRequests from "@/components/AdminDataRequests";
import { Star as ReviewsTabIcon } from "lucide-react";
// ZENORIA_HOME_5D_V1 : Accueil (tableau de bord) et compteurs du menu
import { Home as HomeIcon, LayoutDashboard } from "lucide-react";
import AdminHome from "@/components/AdminHome";
// ZENORIA_CONFIG_C1_V1 : onglet Accueil › Configuration (lecture seule)
import AdminConfig from "@/components/AdminConfig";
import { ToggleRight } from "lucide-react";
import StatCards from "@/components/StatCards"; // ZENORIA_BANNERS_5F1_V1
import { useAdminCounters, stockFilterMatches, STOCK_FILTER_LABELS } from "@/lib/adminCounters"; // ZENORIA_HOME_5D2_V1
import { fetchAllRows } from "@/lib/fetchAllRows"; // ZENORIA_M1A_PAGINATION
import { ADMIN_NAV, DEFAULT_NAV, parseAdminHash, buildAdminHash, isAuthCallbackHash, technicalAlertLevel } from "@/lib/adminNav";
import { worstLevel } from "@/lib/quota";

// ============================================================
// PAGE D'ADMINISTRATION — /admin
//
// Accès réservé : il faut être connecté ET figurer dans la table
// "admin_users" de Supabase (voir supabase_admin_schema.sql).
// Toutes les lectures/écritures passent par les politiques de
// sécurité (RLS) définies côté base de données.
//
// Les photos et vidéos sont envoyées directement depuis cette page
// vers Supabase Storage (voir supabase_storage_setup.sql) : plus
// besoin de déposer des fichiers dans le code du site.
//
// L'onglet « Connexions » lit les comptes et le journal des connexions
// via deux fonctions SQL réservées aux administrateurs
// (voir supabase_admin_connections.sql).
//
// L'onglet « Contenu du site » gère la vidéo de la bannière d'accueil et la photo de
// Savoir-faire (voir supabase_site_media.sql). L'onglet « Quotas » surveille Supabase et
// Vercel, avec un bandeau d'alerte en haut de chaque onglet (voir supabase_admin_quotas.sql).
//
// L'onglet « Maintenance » met la boutique en pause ou coupe le site (voir supabase_maintenance.sql
// et middleware.js). L'onglet « Santé » teste la chaîne complète et affiche le journal des erreurs
// des visiteurs (voir supabase_admin_diagnostic.sql).
//
// NAVIGATION : quatre groupes (Produits, CRM, Réglages, Technique), chacun avec ses onglets. La structure est
// décrite dans lib/adminNav.js et la position est conservée dans l'adresse (par exemple /admin#technique/sante).
// ============================================================

const MAX_FILE_MB = 95; // marge sous la limite de 100 Mo du bucket

const emptyProduct = {
  id: null,
  slug: "",
  name: "",
  family_id: null,
  neighbour_family_id: null,
  collection: "",
  energy: "",
  price: "",
  promo_price: "",
  stock: 0, // ZENORIA_STOCK_UI_V1 : pas de stock par défaut, c'est l'administration qui le saisit
  pitch: "",
  dominant_colors: [],
  photos: [],
  video: "",
  color: "from-rose-300 via-pink-100 to-white",
  stone: "💎",
  is_unique: false, // ZENORIA_PIECE_UNIQUE_STEP3_V1
  active: true,
};

const emptyPromo = {
  code: "",
  type: "percent",
  value: "",
  label: "",
  starts_at: "",
  ends_at: "",
  active: true,
};

// Les familles (saisons) viennent de la base de données : onglet Familles, liste lue par useFamilies().

// Liste fermée de dégradés de couleur (utilisés comme visuel de secours si une
// photo ne charge pas). On utilise une liste fermée plutôt qu'un champ libre
// car ce sont des classes Tailwind : seules celles écrites explicitement dans
// le code du site peuvent être générées au moment de la mise en ligne.
const GRADIENT_OPTIONS = [
  { label: "Bleu océan", value: "from-cyan-200 via-sky-100 to-blue-300" },
  { label: "Bleu saphir", value: "from-blue-700 via-indigo-300 to-slate-100" },
  { label: "Bleu violet", value: "from-indigo-400 via-violet-200 to-sky-100" },
  { label: "Bleu clair", value: "from-sky-300 via-blue-100 to-white" },
  { label: "Chocolat", value: "from-amber-900 via-orange-200 to-stone-100" },
  { label: "Citron", value: "from-yellow-300 via-lime-100 to-white" },
  { label: "Rose tendre", value: "from-rose-300 via-pink-100 to-white" },
  { label: "Rose bonbon", value: "from-pink-400 via-rose-100 to-fuchsia-100" },
  { label: "Vert nature", value: "from-emerald-400 via-green-100 to-lime-100" },
  { label: "Violet profond", value: "from-purple-500 via-violet-200 to-white" },
];

const TIME_ZONE = "Europe/Paris";

function formatDateTime(value) {
  if (!value) return null;
  return new Date(value).toLocaleString("fr-FR", { dateStyle: "short", timeStyle: "short", timeZone: TIME_ZONE });
}

// Une ligne du suivi : « Créée le 10/10/2026 14:30 · adresse@exemple.fr ».
// Les collections créées avant la mise en place du suivi n'ont pas d'auteur enregistré.
function TraceLine({ label, at, by, missing }) {
  const date = formatDateTime(at);
  if (!date) return <div className="leading-4 text-[#8b737e]">{missing}</div>;
  return (
    <div className="leading-4">
      <span className="text-[#8b737e]">{label} </span>
      <span className="whitespace-nowrap">{date}</span>
      <span className="text-[#8b737e]"> · {by ? by : "auteur non enregistré"}</span>
    </div>
  );
}

function Tracking({ p }) {
  return (
    <div className="text-[11px] text-[#54434c] space-y-1" data-testid="tracking">
      <TraceLine label="Créée le" at={p.created_at} by={p.created_by_email} missing="Création : date non enregistrée" />
      <TraceLine label="Modifiée le" at={p.updated_at} by={p.updated_by_email} missing="Jamais modifiée" />
      <TraceLine
        label={p.active ? "En ligne depuis le" : "Dernière mise en ligne le"}
        at={p.published_at}
        by={p.published_by_email}
        missing={p.active ? "En ligne : date de mise en ligne non enregistrée" : "Jamais mise en ligne"}
      />
    </div>
  );
}

function formatEUR(n) {
  if (n === null || n === undefined || n === "") return "—";
  return Number(n).toLocaleString("fr-FR", { style: "currency", currency: "EUR" });
}

const GROUP_ICONS = { accueil: HomeIcon, produits: Package, crm: Users, reglages: SlidersHorizontal, technique: Settings }; // ZENORIA_HOME_5D_V1
const TAB_ICONS = {
  tableau: LayoutDashboard, // ZENORIA_HOME_5D_V1
  configuration: ToggleRight, // ZENORIA_CONFIG_C1_V1
  avis: ReviewsTabIcon,
  collections: Package,
  familles: Palette,
  promos: Tag,
  site: Sparkles,
  comptes: Users,
  commandes: ShoppingBag,
    paiement: CreditCard, // ZENORIA_ADMIN_NAV_5A_V1
  facturation: FileText,
  rgpd: ShieldCheck,
  connexions: LogIn,
  quotas: Gauge,
  maintenance: Wrench,
  sante: Activity,
};

export default function AdminPage() {
  const [authLoading, setAuthLoading] = useState(true);
  const [user, setUser] = useState(null);
  const [isAdmin, setIsAdmin] = useState(null);
  const [authModalOpen, setAuthModalOpen] = useState(false);
  const authUserIdRef = useRef(undefined); // ZENORIA_ADMIN_AUTH_STABLE_FOCUS_V1 : undefined = session initiale non traitee

  // Navigation en deux niveaux : groupe (Produits, CRM, Technique), puis onglet. La position est conservée dans
  // l'adresse (par exemple /admin#technique/sante) : un rechargement de la page ou un lien gardent le même écran.
  const [nav, setNav] = useState(DEFAULT_NAV);
  const [navReady, setNavReady] = useState(false);
  const lastSubByGroup = useRef({}); // chaque groupe se souvient de son dernier onglet
  const subBarRef = useRef(null);
  // ZENORIA_NAV_5H_V1 : menu replié par défaut ; il se déplie au survol du bord gauche et se replie au clic. « Épinglé » = gardé ouvert en permanence.
  const [sidebarPinned, setSidebarPinned] = useState(false);
  const [sidebarHover, setSidebarHover] = useState(false);
  const [mobileMenuOpen, setMobileMenuOpen] = useState(false); // ZENORIA_ADMIN_MOBILE_MENU_V1 : menu mobile (hamburger), independant du survol desktop
  const sidebarCollapsed = !(sidebarPinned || sidebarHover || mobileMenuOpen); // vrai quand seules les icônes sont affichées
  const sidebarTimer = useRef(null);
  // ZENORIA_ADMIN_MOBILE_MENU_FIX_V1 : les interactions de survol sont réservées aux pointeurs desktop précis.
  // Chrome Android peut synthétiser mouseenter après un toucher et rouvrir le menu qui vient d'être fermé.
  const canUseSidebarHover = () =>
    typeof window !== "undefined" &&
    window.matchMedia("(min-width: 640px) and (hover: hover) and (pointer: fine)").matches;
  const queueSidebarOpen = () => {
    if (!canUseSidebarHover()) return;
    if (sidebarTimer.current) clearTimeout(sidebarTimer.current);
    sidebarTimer.current = setTimeout(() => setSidebarHover(true), 120); // court délai : pas d'ouverture par accident
  };
  const queueSidebarClose = () => {
    if (!canUseSidebarHover()) return;
    if (sidebarTimer.current) clearTimeout(sidebarTimer.current);
    sidebarTimer.current = setTimeout(() => setSidebarHover(false), 300);
  };
  const closeSidebarNow = () => {
    if (sidebarTimer.current) clearTimeout(sidebarTimer.current);
    sidebarTimer.current = null;
    setSidebarHover(false);
    setMobileMenuOpen(false); // ZENORIA_ADMIN_MOBILE_MENU_V1
  };
  useEffect(() => {
    const onKey = (e) => {
      if (e.key === "Escape") {
        if (sidebarTimer.current) clearTimeout(sidebarTimer.current);
        sidebarTimer.current = null;
        setSidebarHover(false);
        setMobileMenuOpen(false); // ZENORIA_ADMIN_MOBILE_MENU_V1
      }
    };
    window.addEventListener("keydown", onKey);
    return () => {
      window.removeEventListener("keydown", onKey);
      if (sidebarTimer.current) clearTimeout(sidebarTimer.current);
    };
  }, []);
  // ZENORIA_ADMIN_MOBILE_MENU_FIX_V1 : toute navigation ferme le tiroir mobile, même si le navigateur produit des événements souris synthétiques.
  useEffect(() => {
    if (typeof window !== "undefined" && window.matchMedia("(max-width: 639px)").matches) {
      if (sidebarTimer.current) clearTimeout(sidebarTimer.current);
      sidebarTimer.current = null;
      setSidebarHover(false);
      setMobileMenuOpen(false);
    }
  }, [nav.group, nav.sub]);
  // Empêche le document derrière le tiroir de défiler tout en conservant le défilement du panneau.
  useEffect(() => {
    if (!mobileMenuOpen || typeof document === "undefined") return undefined;
    const previous = document.body.style.overflow;
    document.body.style.overflow = "hidden";
    return () => { document.body.style.overflow = previous; };
  }, [mobileMenuOpen]);
  const [rgpdPendingCount, setRgpdPendingCount] = useState(0);
  const [stockFilter, setStockFilter] = useState(""); // ZENORIA_HOME_5D2_V1 : filtre de la liste des bijoux (venu de l'Accueil)
  const tab = nav.sub;

  const goTo = (group, sub) => {
    const g = ADMIN_NAV.find((x) => x.id === group);
    if (!g) return;
    const target = sub && g.tabs.some((t) => t.id === sub) ? sub : lastSubByGroup.current[group] || g.tabs[0].id;
    lastSubByGroup.current[group] = target;
    setStockFilter(""); // ZENORIA_HOME_5D2_V1 : un clic sur le menu retire le filtre de stock
    setNav({ group, sub: target });
  };

  // ZENORIA_HOME_5D2_V1 : ouvre la liste des bijoux filtrée (tuiles de l'Accueil) ; la liste est relue pour rester cohérente avec les chiffres
  const openStock = (filter) => {
    goTo("produits", "collections");
    setStockFilter(filter);
    loadProducts();
  };
  const [products, setProducts] = useState([]);
  const [productsLoading, setProductsLoading] = useState(true);
  const [promoCodes, setPromoCodes] = useState([]);
  const [promosLoading, setPromosLoading] = useState(true);

  const [productForm, setProductForm] = useState(null);
  const [promoForm, setPromoForm] = useState(null);
  const [saving, setSaving] = useState(false);
  const [formError, setFormError] = useState("");
  const [toast, setToast] = useState("");
  // ZENORIA_PIECE_UNIQUE_STEP3_V1 : pièces uniques (réservations lues pour l'administratrice)
  const [pieceHolds, setPieceHolds] = useState([]);
  const [holdOrders, setHoldOrders] = useState({});
  const [uniqueWarning, setUniqueWarning] = useState(null);
  const [relistPending, setRelistPending] = useState(() => new Map()); // ZENORIA_MP3_5C_PART2
  const [relistQty, setRelistQty] = useState({});
  const relistBusy = useRef(false);
  const needsRelistAny = (p) => relistFilterMatches(p, pieceHolds, holdOrders) || (p.is_unique !== true && productNeedsRelist(p, relistPending));
  const visibleProducts = stockFilter === "relist" ? products.filter((p) => needsRelistAny(p)) : stockFilter ? products.filter((p) => stockFilterMatches(stockFilter, p, pieceHolds)) : products; // ZENORIA_HOME_5D2_V1 · ZENORIA_ADMIN_RELIST_SIGNAL_V1

  // Upload de médias (photos / vidéo)
  const [uploadingPhoto, setUploadingPhoto] = useState(false);
  const [uploadingVideo, setUploadingVideo] = useState(false);
  const [mediaError, setMediaError] = useState("");

  // Fenêtre de cadrage des photos : { file, index, total } tant qu'une photo est en cours de cadrage
  const [cropRequest, setCropRequest] = useState(null);
  const cropResolver = useRef(null);

  // Fenêtre de cadrage et de traitement d'une vidéo : { id, file } tant qu'elle est ouverte
  const [videoRequest, setVideoRequest] = useState(null);
  const videoResolver = useRef(null);

  // Quotas Supabase / Vercel : chargés une fois pour le bandeau d'alerte et l'onglet « Quotas »
  const quota = useQuotaStatus(isAdmin === true);
  // Familles (saisons) : lues dans la base, utilisées par la fiche collection, le tableau et l'onglet Familles
  const familiesStatus = useFamilies(isAdmin === true);
  const familyById = (id) => familiesStatus.families.find((f) => String(f.id) === String(id)) || null;
  const quotaLevel = worstLevel(computeQuotaAlerts(quota));
  // ZENORIA_HOME_5D_V1 : compteurs de l'Accueil et du menu (relus à chaque changement d'onglet)
  const counters = useAdminCounters(isAdmin === true, nav.sub);
  // Le badge RGPD du menu est chargé dès l'ouverture (avant, il restait à 0 tant que l'onglet RGPD n'avait pas été ouvert)
  useEffect(() => {
    if (counters.loaded) setRgpdPendingCount(counters.rgpd.count);
  }, [counters.loaded, counters.rgpd.count]);

  // Maintenance : chargée une fois pour le bandeau d'alerte et l'onglet « Maintenance »
  const maintenance = useMaintenanceStatus(isAdmin === true);
  const maintenanceActive = isMaintenanceActive(maintenance.row, Date.now());

  // Le groupe « Technique » affiche le pire niveau d'alerte de ses onglets : une alerte ne doit jamais rester cachée dans un onglet fermé
  const techLevel = technicalAlertLevel(quotaLevel, maintenanceActive && maintenance.row ? maintenance.row.mode : "off");
  const currentGroup = ADMIN_NAV.find((g) => g.id === nav.group) || ADMIN_NAV[0];

  // --- Navigation : lecture de l'adresse au chargement et quand elle change (lien, bouton Précédent) ---
  useEffect(() => {
    const apply = () => {
      const parsed = parseAdminHash(window.location.hash);
      if (parsed) {
        lastSubByGroup.current[parsed.group] = parsed.sub;
        setNav(parsed);
      }
    };
    apply();
    setNavReady(true);
    window.addEventListener("hashchange", apply);
    return () => window.removeEventListener("hashchange", apply);
  }, []);

  // --- Navigation : écriture de la position dans l'adresse ---
  useEffect(() => {
    if (!navReady) return;
    const current = window.location.hash;
    if (isAuthCallbackHash(current)) return; // lien de connexion reçu par e-mail : on n'y touche pas
    const wanted = buildAdminHash(nav.group, nav.sub);
    if (current !== wanted) window.history.replaceState(window.history.state, "", window.location.pathname + window.location.search + wanted); // on garde l'état interne de Next.js
  }, [nav, navReady]);

  // --- Navigation : l'onglet actif reste visible dans la barre (utile sur téléphone) ---
  useEffect(() => {
    const bar = subBarRef.current;
    const active = bar && bar.querySelector('[aria-selected="true"]');
    if (active) bar.scrollTo({ left: Math.max(0, active.offsetLeft - (bar.clientWidth - active.offsetWidth) / 2) });
  }, [nav, isAdmin, authLoading]);

  // --- Authentification + vérification du rôle admin ---
  useEffect(() => {
    let active = true;

    const checkAdmin = async (currentUser) => {
      if (!currentUser) {
        if (active) {
          setIsAdmin(false);
          setAuthLoading(false);
        }
        return;
      }
      const { data } = await supabase
        .from("admin_users")
        .select("user_id")
        .eq("user_id", currentUser.id)
        .maybeSingle();
      if (active) {
        setIsAdmin(Boolean(data));
        setAuthLoading(false);
      }
    };

    const applyAuthUser = (currentUser, showLoading) => {
      const nextUserId = currentUser ? currentUser.id : null;

      // ZENORIA_ADMIN_AUTH_STABLE_FOCUS_V1
      // Supabase peut reemettre SIGNED_IN ou TOKEN_REFRESHED au retour de focus.
      // Si l'utilisateur ne change pas, ne pas remonter l'ecran Chargement :
      // cela detacherait le champ fichier avant son evenement change.
      if (authUserIdRef.current === nextUserId) return;

      authUserIdRef.current = nextUserId;
      setUser(currentUser);
      if (showLoading) setAuthLoading(true);
      checkAdmin(currentUser);
    };

    supabase.auth.getSession().then(({ data }) => {
      const currentUser = data.session ? data.session.user : null;
      applyAuthUser(currentUser, false);
    });

    const { data: listener } = supabase.auth.onAuthStateChange((_event, session) => {
      const currentUser = session ? session.user : null;
      applyAuthUser(currentUser, true);
    });

    return () => {
      active = false;
      listener.subscription.unsubscribe();
    };
  }, []);

  // ZENORIA_PIECE_UNIQUE_STEP3_V1 : réservations actives et pièces vendues, avec leur commande (pour la référence ZEN-...)
  // Une panne de lecture n'empêche pas d'afficher la liste : on affiche simplement sans état de réservation.
  const loadPieceHolds = async () => {
    supabase.rpc("admin_relist_pending").then((res) => setRelistPending(res && !res.error ? pendingByProduct(res.data) : new Map())); // ZENORIA_MP3_5C_PART2 : signal des bijoux normaux
    try {
      // ZENORIA_M1A_PAGINATION : toutes les reservations, page par page, tri stable sur id
      const { data: holds, error: holdsErr } = await fetchAllRows(() =>
        supabase
          .from("product_holds")
          .select("id, product_id, order_id, status, expires_at")
          .in("status", ["active", "consumed"])
          .order("id", { ascending: true })
      );
      if (holdsErr || !holds) {
        setPieceHolds([]);
        setHoldOrders({});
        return;
      }
      setPieceHolds(holds);
      const ids = Array.from(new Set(holds.map((h) => h.order_id)));
      if (ids.length === 0) {
        setHoldOrders({});
        return;
      }
      const { data: ords, error: ordsErr } = await supabase.from("orders").select("id, status, created_at").in("id", ids);
      if (ordsErr || !ords) {
        setHoldOrders({});
        return;
      }
      const map = {};
      ords.forEach((o) => {
        map[o.id] = o;
      });
      setHoldOrders(map);
    } catch {
      setPieceHolds([]);
      setHoldOrders({});
    }
  };
  // Message lisible pour une erreur de blocage de la base ("" si ce n'est pas une erreur de blocage)
  const pieceLockText = (message, action) => {
    const parsed = parsePieceLockError(message);
    if (!parsed) return "";
    const order = parsed.orderId ? holdOrders[parsed.orderId] || { id: parsed.orderId } : null;
    return pieceLockMessage(parsed, order ? formatOrderReference(order) : "", action);
  };
  // ZENORIA_MP3_5C_PART2 : remise en vente ciblee (un seul bijou, quantite choisie), apres controle physique confirme.
  const relistPiece = async (orderId, productId, qty) => {
    if (relistBusy.current) return;
    if (!window.confirm("Confirmez-vous avoir contrôlé physiquement ce bijou et qu'il peut être remis en vente ?")) return;
    relistBusy.current = true;
    try {
      const { error } = await supabase.rpc("admin_relist_items", { p_order_id: orderId, p_items: [{ product_id: productId, qty }], p_note: null });
      if (error) { window.alert(relistItemsErrorMessage(error)); return; }
      setToast(qty > 1 ? qty + " exemplaires remis en vente." : "Bijou remis en vente.");
      setRelistQty({});
      const { data: fresh } = await supabase.from("products").select("stock").eq("id", productId).maybeSingle();
      if (fresh) setProductForm((f) => (f && f.id === productId ? { ...f, stock: fresh.stock, _stockBaseline: fresh.stock } : f));
      await loadProducts();
    } finally {
      relistBusy.current = false;
    }
  };
  const loadProducts = async () => {
    setProductsLoading(true);
    const { data, error } = await supabase.from("products").select("*").order("id");
    if (!error && data) setProducts(data);
    await loadPieceHolds(); // ZENORIA_PIECE_UNIQUE_STEP3_V1
    setProductsLoading(false);
  };

  const loadPromoCodes = async () => {
    setPromosLoading(true);
    const { data, error } = await supabase.from("promo_codes").select("*").order("code");
    if (!error && data) setPromoCodes(data);
    setPromosLoading(false);
  };

  useEffect(() => {
    if (isAdmin) {
      loadProducts();
      loadPromoCodes();
    }
  }, [isAdmin]);
  // ZENORIA_ADMIN_RELIST_SIGNAL_V1 : un remboursement enregistre dans CRM > Commandes doit etre visible des l'ouverture de l'onglet Bijoux
  useEffect(() => {
    if (isAdmin && tab === "collections") loadPieceHolds();
  }, [isAdmin, tab]);

  useEffect(() => {
    if (!toast) return;
    const t = setTimeout(() => setToast(""), 3000);
    return () => clearTimeout(t);
  }, [toast]);

  const handleLogout = async () => {
    await supabase.auth.signOut();
  };

  // --- Formulaire produit ---
  const openNewProduct = () => {
    setFormError("");
    setMediaError("");
    setProductForm({ ...emptyProduct });
  };

  const openEditProduct = (p) => {
    setUniqueWarning(null); // ZENORIA_PIECE_UNIQUE_STEP3_V1
    setFormError("");
    setMediaError("");
    setProductForm({
      ...p,
      price: p.price ?? "",
      promo_price: p.promo_price ?? "",
      _stockBaseline: p.stock, // ZENORIA_MP3_5C_PART2
      photos: Array.isArray(p.photos) ? p.photos : [],
      dominant_colors: Array.isArray(p.dominant_colors) ? p.dominant_colors : [],
    });
  };

  const closeProductForm = () => { setUniqueWarning(null); setProductForm(null); }; // ZENORIA_PIECE_UNIQUE_STEP3_V1

  // --- Couleurs dominantes de la bague (0 à 3) : lues par le quiz couleurs ---
  const addDominantColor = () => {
    setProductForm((f) => (f.dominant_colors.length >= DOMINANT_MAX ? f : { ...f, dominant_colors: [...f.dominant_colors, { name: "", hex: "#a0764f" }] }));
  };
  const updateDominantColor = (idx, field, value) => {
    setProductForm((f) => ({ ...f, dominant_colors: f.dominant_colors.map((c, i) => (i === idx ? { ...c, [field]: value } : c)) }));
  };
  const removeDominantColor = (idx) => {
    setProductForm((f) => ({ ...f, dominant_colors: f.dominant_colors.filter((_, i) => i !== idx) }));
  };

  // --- Cadrage des photos (fenêtre de cadrage avant l'envoi) ---
  // Ouvre la fenêtre pour une photo et attend le choix de l'administratrice.
  const askCrop = (file, index, total) =>
    new Promise((resolve) => {
      cropResolver.current = resolve;
      setCropRequest({ file, index, total });
    });

  const finishCrop = (result) => {
    setCropRequest(null);
    if (cropResolver.current) cropResolver.current(result);
    cropResolver.current = null;
  };

  // --- Upload de photos ---
  // Pour chaque photo : cadrage dans la fenêtre, puis recadrage + filigrane + compression + envoi.
  const handlePhotoUpload = async (e) => {
    const files = Array.from(e.target.files || []);
    e.target.value = ""; // permet de resélectionner le même fichier plus tard
    if (!files.length) return;

    if (!productForm.slug.trim()) {
      setMediaError("Renseignez d'abord l'identifiant (slug) avant d'ajouter des photos.");
      return;
    }

    // Contrôle de tous les fichiers avant d'ouvrir la première fenêtre de cadrage
    for (const file of files) {
      if (!file.type.startsWith("image/")) {
        setMediaError(`« ${file.name} » n'est pas une image.`);
        return;
      }
      if (file.size > MAX_FILE_MB * 1024 * 1024) {
        setMediaError(`« ${file.name} » dépasse ${MAX_FILE_MB} Mo.`);
        return;
      }
    }

    setMediaError("");
    setUploadingPhoto(true);
    try {
      for (let i = 0; i < files.length; i++) {
        const file = files[i];
        const result = await askCrop(file, i + 1, files.length);
        if (result.action === "cancel") break; // on arrête : les photos déjà envoyées sont conservées
        if (result.action === "skip") continue;
        const path = await uploadProductMedia(
          file,
          productForm.slug.trim(),
          result.action === "crop" ? { crop: result.crop } : {}
        );
        // Ajoutée tout de suite à la liste : rien n'est perdu si une photo suivante échoue
        setProductForm((f) => ({ ...f, photos: [...f.photos, path] }));
      }
    } catch (err) {
      setMediaError("Échec de l'envoi : " + err.message);
    } finally {
      setUploadingPhoto(false);
    }
  };

  const removePhoto = (idx) => {
    const path = productForm.photos[idx];
    setProductForm((f) => ({ ...f, photos: f.photos.filter((_, i) => i !== idx) }));
    deleteProductMedia(path);
  };

  // --- Cadrage et traitement des vidéos ---
  // Ouvre la fenêtre pour une vidéo et attend le résultat : vidéo traitée à envoyer, ou abandon.
  const askVideo = (file) =>
    new Promise((resolve) => {
      videoResolver.current = resolve;
      setVideoRequest({ id: Date.now(), file });
    });

  const finishVideo = (result) => {
    setVideoRequest(null);
    if (videoResolver.current) videoResolver.current(result);
    videoResolver.current = null;
  };

  // --- Upload de vidéo ---
  // La vidéo passe d'abord par la fenêtre de cadrage : recadrage, 720p, compression, sans le son,
  // filigrane en bas à gauche. C'est la vidéo TRAITÉE qui est envoyée, jamais l'original.
  const handleVideoUpload = async (e) => {
    const file = e.target.files && e.target.files[0];
    e.target.value = "";
    if (!file) return;

    if (!productForm.slug.trim()) {
      setMediaError("Renseignez d'abord l'identifiant (slug) avant d'ajouter une vidéo.");
      return;
    }
    if (!file.type.startsWith("video/")) {
      setMediaError(`« ${file.name} » n'est pas une vidéo.`);
      return;
    }
    if (file.size > MAX_FILE_MB * 1024 * 1024) {
      setMediaError(`La vidéo dépasse ${MAX_FILE_MB} Mo.`);
      return;
    }

    setMediaError("");
    setUploadingVideo(true);
    try {
      const result = await askVideo(file);
      if (result.action !== "use") return; // abandon : rien n'est envoyé
      const path = await uploadProductMedia(result.file, productForm.slug.trim());
      setProductForm((f) => ({ ...f, video: path }));
    } catch (err) {
      setMediaError("Échec de l'envoi : " + err.message);
    } finally {
      setUploadingVideo(false);
    }
  };

  const removeVideo = () => {
    const path = productForm.video;
    setProductForm((f) => ({ ...f, video: "" }));
    deleteProductMedia(path);
  };

  const saveProduct = async (e) => {
    e.preventDefault();
    setFormError("");

    if (!productForm.slug.trim() || !productForm.name.trim() || !productForm.price) {
      setFormError("Le nom, l'identifiant (slug) et le prix sont obligatoires.");
      return;
    }

    const colorError = validateDominantColors(productForm.dominant_colors);
    if (colorError) {
      setFormError(colorError);
      return;
    }
    const chosenFamily = familyById(productForm.family_id);
    if (!chosenFamily) {
      setFormError("Choisissez une famille pour cette collection.");
      return;
    }
    if (productForm.neighbour_family_id && String(productForm.neighbour_family_id) === String(productForm.family_id)) {
      setFormError("La saison voisine doit être différente de la famille de la collection.");
      return;
    }
    // ZENORIA_PIECE_UNIQUE_STEP3_V1 : avertissement (non bloquant) quand on coche « Pièce unique » sur une bague déjà commandée
    if (productForm.id && productForm.is_unique === true) {
      const before = products.find((x) => x.id === productForm.id);
      const alreadyAsked = uniqueWarning && uniqueWarning.productId === productForm.id;
      if (before && before.is_unique !== true && !alreadyAsked) {
        try {
          const { data: stats, error: statsErr } = await supabase.rpc("admin_product_order_stats", { p_product_id: productForm.id });
          if (!statsErr && stats && (Number(stats.sold_orders) > 0 || Number(stats.open_orders) > 0)) {
            setUniqueWarning({
              productId: productForm.id,
              sold: Number(stats.sold_orders) || 0,
              open: Number(stats.open_orders) || 0,
              last: stats.last_sold_at || null,
            });
            return;
          }
        } catch {
          // l'avertissement est facultatif : l'enregistrement continue
        }
      }
    }
    const payload = {
      slug: productForm.slug.trim(),
      name: productForm.name.trim(),
      family_id: Number(productForm.family_id),
      neighbour_family_id: productForm.neighbour_family_id ? Number(productForm.neighbour_family_id) : null,
      // L'ancien libellé (« Collection Bleus »...) n'est écrit qu'à la création, la colonne étant obligatoire : le site actuel le lit encore, et une collection existante garde le sien.
      ...(productForm.id ? {} : { family: legacyFamilyText(chosenFamily.name) }),
      collection: productForm.collection.trim(),
      energy: productForm.energy.trim(),
      price: Number(productForm.price),
      promo_price: productForm.promo_price === "" ? null : Number(productForm.promo_price),
      ...(stockChanged(productForm) ? { stock: Number(productForm.stock) || 0 } : {}), // ZENORIA_MP3_5C_PART2 : ne jamais ecraser une remise en vente
      pitch: productForm.pitch,
      dominant_colors: cleanDominantColors(productForm.dominant_colors),
      photos: productForm.photos,
      video: productForm.video || null,
      color: productForm.color,
      stone: productForm.stone,
      active: productForm.active,
      is_unique: productForm.is_unique === true, // ZENORIA_PIECE_UNIQUE_STEP3_V1
    };

    setSaving(true);
    const result = productForm.id
      ? await supabase.from("products").update(payload).eq("id", productForm.id)
      : await supabase.from("products").insert(payload);
    setSaving(false);

    if (result.error) {
      // ZENORIA_PIECE_UNIQUE_RESET_V1 : un refus de blocage n'a rien enregistre, la case reprend la valeur reelle de la base
      const lockInfo = parsePieceLockError(result.error.message);
      if (lockInfo && lockInfo.kind === "locked" && productForm.id) {
        const persisted = products.find((x) => x.id === productForm.id);
        if (persisted) setProductForm((f) => (f ? { ...f, is_unique: persisted.is_unique === true } : f));
      }
      setFormError(
        result.error.message.includes("duplicate")
          ? "Cet identifiant (slug) est déjà utilisé par une autre collection."
          : pieceLockText(result.error.message) || "Erreur lors de l'enregistrement : " + result.error.message
      );
      return;
    }

    setToast(productForm.id ? "Bijou mis à jour." : "Bijou créé."); // ZENORIA_RENAME_COLLECTION_BIJOU_V1
    setProductForm(null);
    loadProducts();
  };

  const deleteProduct = async (p) => {
    if (!window.confirm(`Supprimer définitivement « ${p.name} » ? Cette action est irréversible.`)) return;
    const { error } = await supabase.from("products").delete().eq("id", p.id);
    if (error) {
      window.alert(pieceLockText(error.message, "delete") || "Suppression impossible : " + error.message);
      return;
    }
    if (!error) {
      setToast("Bijou supprimé."); // ZENORIA_RENAME_COLLECTION_BIJOU_V1
      loadProducts();
    }
  };

  const toggleActive = async (p) => {
    const { error } = await supabase.from("products").update({ active: !p.active }).eq("id", p.id);
    if (error) window.alert(pieceLockText(error.message, "toggle") || "Modification impossible : " + error.message);
    loadProducts();
  };

  // --- Formulaire code promo ---
  const openNewPromo = () => {
    setFormError("");
    setPromoForm({ ...emptyPromo });
  };
  const openEditPromo = (p) => {
    setFormError("");
    setPromoForm({ ...p, starts_at: isoToParisLocal(p.starts_at), ends_at: isoToParisLocal(p.ends_at) });
  };
  const closePromoForm = () => setPromoForm(null);

  const savePromo = async (e) => {
    e.preventDefault();
    setFormError("");

    if (!promoForm.code.trim() || !promoForm.label.trim()) {
      setFormError("Le code et le libellé sont obligatoires.");
      return;
    }

    const dates = validatePromoDates(promoForm.starts_at, promoForm.ends_at);
    if (dates.error) {
      setFormError(dates.error);
      return;
    }
    const payload = {
      code: promoForm.code.trim().toUpperCase(),
      type: promoForm.type,
      value: Number(promoForm.value) || 0,
      label: promoForm.label.trim(),
      starts_at: dates.startsAt,
      ends_at: dates.endsAt,
      active: promoForm.active,
    };

    setSaving(true);
    const isRename = promoForm.originalCode && promoForm.originalCode !== payload.code;
    let result;
    if (isRename) {
      await supabase.from("promo_codes").delete().eq("code", promoForm.originalCode);
      result = await supabase.from("promo_codes").insert(payload);
    } else if (promoForm.originalCode) {
      result = await supabase.from("promo_codes").update(payload).eq("code", payload.code);
    } else {
      result = await supabase.from("promo_codes").insert(payload);
    }
    setSaving(false);
    if (isRename && !result.error) {
      // Les bandeaux qui utilisaient l'ancien nom du code suivent le renommage
      try {
        await supabase.from("banners").update({ code: payload.code }).eq("code", promoForm.originalCode);
      } catch (err) {
        // table des bandeaux absente : rien à mettre à jour
      }
    }

    if (result.error) {
      setFormError(
        result.error.message.includes("duplicate")
          ? "Ce code promo existe déjà."
          : "Erreur lors de l'enregistrement : " + result.error.message
      );
      return;
    }

    setToast(promoForm.originalCode ? "Code promo mis à jour." : "Code promo créé.");
    setPromoForm(null);
    loadPromoCodes();
  };

  const deletePromo = async (p) => {
    let usedBy = 0;
    try {
      const { count } = await supabase.from("banners").select("id", { count: "exact", head: true }).eq("code", p.code);
      usedBy = count || 0;
    } catch (err) {
      usedBy = 0;
    }
    const warning = usedBy > 0 ? " Attention : " + usedBy + " bandeau(x) utilise(nt) ce code." : "";
    if (!window.confirm("Supprimer le code « " + p.code + " » ?" + warning)) return;
    const { error } = await supabase.from("promo_codes").delete().eq("code", p.code);
    if (!error) {
      setToast("Code promo supprimé.");
      loadPromoCodes();
    }
  };

  // ============================================================
  // RENDU
  // ============================================================

  if (authLoading) {
    return (
      <div className="min-h-screen grid place-items-center bg-[#fbf8f4] text-[#342b32]">
        <p className="text-sm text-[#8b737e]">Chargement...</p>
      </div>
    );
  }

  if (!user) {
    return (
      <div className="min-h-screen grid place-items-center bg-[#fbf8f4] text-[#342b32] p-6">
        <Head><title>Administration — Zenoria</title></Head>
        <div className="text-center max-w-sm">
          <div className="font-serif text-3xl mb-3">Administration Zenoria</div>
          <p className="text-sm text-[#70656a] mb-6">Connectez-vous avec votre compte administrateur pour accéder au back-office.</p>
          <button
            onClick={() => setAuthModalOpen(true)}
            className="rounded-full bg-[#8f6075] hover:bg-[#71485b] text-white px-6 h-11 text-sm"
          >
            Se connecter
          </button>
          <div className="mt-6">
            <a href="/" className="text-xs text-[#8b737e] underline">Retour au site</a>
          </div>
        </div>
        <AuthModal open={authModalOpen} onClose={() => setAuthModalOpen(false)} />
      </div>
    );
  }

  if (!isAdmin) {
    return (
      <div className="min-h-screen grid place-items-center bg-[#fbf8f4] text-[#342b32] p-6">
        <Head><title>Administration — Zenoria</title></Head>
        <div className="text-center max-w-sm">
          <div className="font-serif text-3xl mb-3">Accès réservé</div>
          <p className="text-sm text-[#70656a] mb-2">Vous êtes connecté(e) en tant que <strong>{user.email}</strong>,</p>
          <p className="text-sm text-[#70656a] mb-6">mais ce compte n&apos;a pas les droits d&apos;administration sur Zenoria.</p>
          <button onClick={handleLogout} className="text-sm text-[#8f6075] underline">Se déconnecter</button>
          <div className="mt-4">
            <a href="/" className="text-xs text-[#8b737e] underline">Retour au site</a>
          </div>
        </div>
      </div>
    );
  }

  return (
    <div className="min-h-screen bg-[#fbf8f4] text-[#342b32]">
      <Head><title>Administration — Zenoria</title></Head>

      <header className="sticky top-0 z-30 bg-white/95 backdrop-blur border-b border-[#eadfe4]">
        <div className="max-w-6xl mx-auto px-5 h-16 flex items-center justify-between">
          <div className="flex items-center gap-3">
            <a href="/" className="h-9 w-9 grid place-items-center rounded-full hover:bg-[#f0e6ea]" aria-label="Retour au site">
              <ArrowLeft size={18} />
            </a>
            {/* ZENORIA_ADMIN_MOBILE_MENU_V1 : bouton hamburger, visible uniquement sur mobile */}
            <button
              type="button"
              onClick={() => setMobileMenuOpen((v) => !v)}
              data-testid="mobile-menu-toggle"
              aria-label={mobileMenuOpen ? "Fermer le menu" : "Ouvrir le menu"}
              className="h-9 w-9 grid place-items-center rounded-full hover:bg-[#f0e6ea] sm:hidden"
            >
              <Menu size={18} />
            </button>
            <div className="font-serif text-xl">Administration Zenoria</div>
          </div>
          <div className="flex items-center gap-4">
            <span className="text-xs text-[#8b737e] hidden sm:inline">{user.email}</span>
            <button onClick={handleLogout} className="flex items-center gap-1.5 text-sm text-[#8f6075] hover:text-[#71485b]">
              <LogOut size={15} /> Se déconnecter
            </button>
          </div>
        </div>
      </header>

      <div className="max-w-6xl mx-auto flex gap-6 items-start px-5">
        <aside
          data-testid="admin-sidebar-accordion"
          aria-label="Navigation de l'administration"
          className={`${mobileMenuOpen ? "fixed inset-0 z-50 bg-black/40" : "hidden"} sm:block sm:static sm:bg-transparent sm:z-20 sm:shrink-0 sm:sticky sm:top-20 sm:self-start ${sidebarPinned ? "sm:w-60" : "sm:w-14"}`} /* ZENORIA_ADMIN_MOBILE_MENU_V1 */
          onMouseEnter={queueSidebarOpen}
          onMouseLeave={queueSidebarClose}
          onPointerDown={(e) => {
            if (e.pointerType !== "mouse") {
              if (sidebarTimer.current) clearTimeout(sidebarTimer.current);
              sidebarTimer.current = null;
              setSidebarHover(false);
            }
          }} // ZENORIA_ADMIN_MOBILE_MENU_FIX_V1 : aucun survol résiduel après un toucher
          onClick={(e) => { if (e.target === e.currentTarget) closeSidebarNow(); }} // ZENORIA_ADMIN_MOBILE_MENU_V1 : clic sur le fond (mobile) ferme le menu
        >
          {/* ZENORIA_NAV_5H_V1 : zone sensible le long du bord gauche de l'écran (le menu s'y déplie) */}
          {!sidebarPinned && (
            <div aria-hidden="true" data-testid="sidebar-hotzone" className="fixed left-0" style={{ top: 64, bottom: 0, width: "max(12px, calc((100vw - 72rem) / 2 + 76px))" }} />
          )}
          <div
            data-testid="sidebar-panel"
            className={!sidebarPinned && !sidebarCollapsed ? "absolute -left-2 -top-2 z-30 w-64 rounded-2xl bg-[#fbf8f4] p-2 shadow-xl ring-1 ring-[#eadfe4]" : "relative"}
          >
          <button
            type="button"
            onClick={() => {
              setSidebarPinned((v) => !v);
              setSidebarHover(false);
            }}
            data-testid="sidebar-toggle"
            aria-label={sidebarPinned ? "Rétablir le repli automatique du menu" : "Garder le menu ouvert"}
            title={sidebarPinned ? "Rétablir le repli automatique du menu" : "Garder le menu ouvert"}
            className="mb-3 flex items-center justify-center h-8 w-8 rounded-full bg-[#f5edf1] hover:bg-[#ead9e1] text-[#54434c] transition"
          >
            {sidebarPinned ? <ChevronLeft size={16} /> : <ChevronRight size={16} />}
          </button>

          <div role="tablist" aria-label="Sections de l'administration" data-testid="group-bar" className="flex flex-col gap-1.5">
            {ADMIN_NAV.map((g) => {
              const GroupIcon = GROUP_ICONS[g.id];
              const activeGroup = nav.group === g.id;
              const level = g.id === "technique" ? techLevel : "ok";
              return (
                <div key={g.id} className="flex flex-col gap-0.5">
                  <button
                    type="button"
                    role="tab"
                    aria-selected={activeGroup}
                    aria-expanded={activeGroup}
                    data-testid={`group-${g.id}`}
                    onClick={() => {
                      goTo(g.id);
                      if (g.tabs.length === 1) closeSidebarNow(); // groupe sans sous-onglet (Accueil) : on y va et le menu se replie
                    }}
                    className={`relative flex items-center gap-2 rounded-full px-3.5 h-10 text-sm font-medium transition whitespace-nowrap w-full ${
                      activeGroup ? "bg-[#8f6075] text-white shadow-sm" : "bg-[#f5edf1] text-[#54434c] hover:bg-[#ead9e1]"
                    }`}
                  >
                    <GroupIcon size={16} />
                    {!sidebarCollapsed && <span className="flex-1 text-left truncate">{g.label}</span>}
                    {level !== "ok" && (
                      <span
                        data-testid={`group-dot-${g.id}`}
                        data-level={level}
                        className={`h-2.5 w-2.5 rounded-full ring-2 shrink-0 ${activeGroup ? "ring-[#8f6075]" : "ring-[#f5edf1]"} ${level === "critical" ? "bg-red-500" : "bg-amber-400"}`}
                        aria-label={level === "critical" ? "Alerte critique dans ce groupe" : "Point d'attention dans ce groupe"}
                      />
                    )}
                    {/* ZENORIA_HOME_5D_V1 : ce qui attend l'administratrice (groupes Accueil et CRM) */}
                    {(g.id === "accueil" || g.id === "crm") && counters.todoTotal > 0 && (
                      <span
                        data-testid={"group-count-" + g.id}
                        className={(sidebarCollapsed ? "absolute -top-1 -right-1 " : "") + "min-w-[18px] h-[18px] px-1 rounded-full text-[10px] font-medium flex items-center justify-center shrink-0 " + (activeGroup ? "bg-white text-[#8f6075]" : counters.urgent ? "bg-red-600 text-white" : "bg-[#8f6075] text-white")}
                        aria-label={counters.todoTotal + " élément(s) à traiter"}
                      >
                        {counters.todoTotal}
                      </span>
                    )}
                    {!sidebarCollapsed && (activeGroup ? <ChevronDown size={14} className="shrink-0" /> : <ChevronRight size={14} className="shrink-0" />)}
                  </button>

                  {activeGroup && !sidebarCollapsed && (
                    <div
                      ref={subBarRef}
                      role="tablist"
                      aria-label={`Onglets ${g.label}`}
                      data-testid="sub-bar"
                      className="flex flex-col gap-0.5 pl-4 mt-1"
                    >
                      {g.tabs.map((t) => {
                        const TabIcon = TAB_ICONS[t.id];
                        const activeTab = nav.sub === t.id;
                        return (
                          <button
                            key={t.id}
                            type="button"
                            role="tab"
                            aria-selected={activeTab}
                            data-testid={`sub-${t.id}`}
                            onClick={() => {
                              goTo(g.id, t.id);
                              closeSidebarNow();
                            }}
                            className={`flex items-center gap-1.5 rounded-full px-3.5 h-8 text-[13px] transition whitespace-nowrap w-full ${
                              activeTab ? "bg-[#f0e6ea] text-[#412f3b] font-medium ring-1 ring-[#d9c5cc]" : "text-[#54434c] hover:bg-[#f5edf1]"
                            }`}
                          >
                            <TabIcon size={14} className="shrink-0" /> <span className="truncate">{t.label}</span>
                            {/* ZENORIA_HOME_5D_V1 : compteurs des onglets Commandes, Avis et Comptes */}
                            {t.id === "commandes" && (counters.orders.menu > 0 || (counters.loaded && !counters.orders.incidentsKnown)) && ( /* ZENORIA_L6_COMPTEURS */
                              <span
                                data-testid="orders-menu-badge"
                                className={"min-w-[18px] h-[18px] px-1 rounded-full text-white text-[10px] font-medium flex items-center justify-center shrink-0 " + ((counters.orders.alert > 0 || counters.orders.incidents > 0 || !counters.orders.incidentsKnown) ? "bg-red-600" /* ZENORIA_MP3_5E // ZENORIA_L6_COMPTEURS */ : "bg-[#8f6075]")}
                                aria-label={counters.orders.incidentsKnown ? counters.orders.menu + " commande(s) à traiter" : counters.orders.menu + " commande(s) à traiter, état des incidents d'encaissement inconnu"}
                              >
                                {counters.orders.incidentsKnown || counters.orders.menu > 0 ? counters.orders.menu : ""}{!counters.orders.incidentsKnown && "!"}
                              </span>
                            )}
                            {t.id === "avis" && counters.reviews.pending > 0 && (
                              <span
                                data-testid="reviews-menu-badge"
                                className={"min-w-[18px] h-[18px] px-1 rounded-full text-white text-[10px] font-medium flex items-center justify-center shrink-0 " + (counters.reviews.late > 0 ? "bg-red-600" : "bg-[#8f6075]")}
                                aria-label={counters.reviews.pending + " avis à modérer"}
                              >
                                {counters.reviews.pending}
                              </span>
                            )}
                            {t.id === "comptes" && counters.flagged.count > 0 && (
                              <span data-testid="flagged-menu-dot" className="h-2 w-2 rounded-full shrink-0 bg-red-500" aria-label="Compte à surveiller" />
                            )}
                            {t.id === "quotas" && quotaLevel !== "ok" && (
                              <span
                                data-testid="quota-dot"
                                data-level={quotaLevel}
                                className={`h-2 w-2 rounded-full shrink-0 ${quotaLevel === "critical" ? "bg-red-500" : "bg-amber-400"}`}
                                aria-label={quotaLevel === "critical" ? "Quota critique" : "Quota à surveiller"}
                              />
                            )}
                            {t.id === "rgpd" && rgpdPendingCount > 0 && (
                              <span
                                data-testid="rgpd-pending-badge"
                                className="min-w-[18px] h-[18px] px-1 rounded-full bg-[#8f6075] text-white text-[10px] font-medium flex items-center justify-center shrink-0"
                                aria-label={`${rgpdPendingCount} demande(s) RGPD en attente`}
                              >
                                {rgpdPendingCount}
                              </span>
                            )}
                            {t.id === "maintenance" && maintenanceActive && (
                              <span
                                data-testid="maintenance-dot"
                                className={`h-2 w-2 rounded-full shrink-0 ${maintenance.row && maintenance.row.mode === "full" ? "bg-red-500" : "bg-amber-400"}`}
                                aria-label={maintenance.row && maintenance.row.mode === "full" ? "Maintenance totale active" : "Boutique en pause"}
                              />
                            )}
                          </button>
                        );
                      })}
                    </div>
                  )}
                </div>
              );
            })}
          </div>
        </div>
        </aside>

        <main className="flex-1 min-w-0 py-8" onMouseDownCapture={closeSidebarNow} onFocusCapture={closeSidebarNow}>
        {tab !== "maintenance" && <MaintenanceBanner status={maintenance} onOpen={() => goTo("technique", "maintenance")} />}

        {tab !== "quotas" && <QuotaBanner status={quota} onOpen={() => goTo("technique", "quotas")} />}

        {toast && (
          <div className="mb-5 rounded-xl bg-emerald-50 text-emerald-700 px-4 py-3 text-sm">{toast}</div>
        )}

        {tab === "collections" && (
          <>
            <div className="flex justify-between items-center mb-5">
              <div>
                <h1 className="font-serif text-2xl">Bijoux</h1> {/* ZENORIA_RENAME_COLLECTION_BIJOU_V1 */}
                <p className="text-sm text-[#8b737e]">{products.length} bijou{products.length > 1 ? "x" : ""} au catalogue</p> {/* ZENORIA_RENAME_COLLECTION_BIJOU_V1 */}
              </div>
              <button
                onClick={openNewProduct}
                className="flex items-center gap-1.5 rounded-full bg-[#8f6075] hover:bg-[#71485b] text-white px-4 h-10 text-sm"
              >
                <Plus size={16} /> Nouveau bijou {/* ZENORIA_RENAME_COLLECTION_BIJOU_V1 */}
              </button>
            </div>

            {/* ZENORIA_BANNERS_5F1_V1 : bandeau de chiffres (mêmes règles et mêmes chiffres que les tuiles de l'Accueil) ; un clic filtre la liste */}
            {(() => {
              const count = (k) => products.filter((p) => stockFilterMatches(k, p, pieceHolds)).length;
              const uniqueStates = products.filter((p) => stockFilterMatches("unique", p, pieceHolds)).map((p) => pieceStateFor(p.id, pieceHolds).state);
              const toggle = (k) => setStockFilter(stockFilter === k ? "" : k);
              const relistCount = products.filter((p) => needsRelistAny(p)).length; // ZENORIA_ADMIN_RELIST_SIGNAL_V1
              const showRelist = !productsLoading && (relistCount > 0 || stockFilter === "relist");
              const v = (n) => (productsLoading ? "—" : n);
              return (
                <>
                  <StatCards
                    testId="products-cards"
                    className={"grid grid-cols-2 gap-3 mb-2 " + (showRelist ? "lg:grid-cols-5" : "lg:grid-cols-4")}
                    cards={[
                      { key: "out", value: v(count("out")), label: "Bijoux épuisés", sub: "visibles sur le site, stock à 0", tone: !productsLoading && count("out") > 0 ? "red" : "", onClick: () => toggle("out"), active: stockFilter === "out" },
                      { key: "last", value: v(count("last")), label: "Dernier exemplaire", sub: "stock à 1", onClick: () => toggle("last"), active: stockFilter === "last" },
                      { key: "reserved", value: v(count("reserved")), label: "Pièces uniques réservées", sub: "en cours de commande", onClick: () => toggle("reserved"), active: stockFilter === "reserved" },
                      { key: "unique", value: v(uniqueStates.filter((s) => s === "available").length + " / " + uniqueStates.filter((s) => s === "sold").length), label: "Pièces uniques (disponibles / vendues)", sub: "bijoux en ligne", onClick: () => toggle("unique"), active: stockFilter === "unique" },
                        ...(showRelist ? [{ key: "relist", value: v(relistCount), label: RELIST_LABEL, sub: "bijou remboursé, à contrôler", onClick: () => toggle("relist"), active: stockFilter === "relist" }] : []),
                    ]}
                  />
                  <p className="text-[11px] leading-4 text-[#8b737e] mb-5">Seuls les bijoux visibles sur le site sont comptés. Un clic sur une carte filtre la liste ; un second clic retire le filtre.</p>
                </>
              );
            })()}
            {/* ZENORIA_HOME_5D2_V1 : filtre de stock venu de l'Accueil */}
            {stockFilter && !productsLoading && (
              <div data-testid="stock-filter-banner" className="mb-4 flex flex-wrap items-center gap-3 rounded-xl bg-[#f5edf1] px-4 py-2.5 text-[13px] text-[#54434c]">
                <span>
                  Filtre : <b>{(stockFilter === "relist" ? RELIST_LABEL : STOCK_FILTER_LABELS[stockFilter]) || stockFilter}</b> · {visibleProducts.length} collection{visibleProducts.length > 1 ? "s" : ""}
                  {visibleProducts.length === 0 && " : aucune collection ne correspond."}
                </span>
                <button type="button" onClick={() => setStockFilter("")} data-testid="stock-filter-clear" className="text-[#8f6075] underline">
                  Afficher toutes les collections
                </button>
              </div>
            )}
            {productsLoading ? (
              <p className="text-sm text-[#8b737e]">Chargement des collections...</p>
            ) : (
              <div className="bg-white rounded-2xl border border-[#eee2e5] overflow-x-auto" data-testid="products-table-scroll"> {/* ZENORIA_ADMIN_BIJOUX_SCROLL_V1 : le tableau defile horizontalement sur mobile (avant : overflow-hidden coupait les colonnes Statut et Actions) */}
                <table className="w-full text-sm">
                  <thead>
                    <tr className="bg-[#f5edf1] text-left text-[#8b737e]">
                      <th className="px-4 py-3 font-medium">Bijou</th> {/* ZENORIA_RENAME_COLLECTION_BIJOU_V1 */}
                      <th className="px-4 py-3 font-medium hidden md:table-cell">Famille</th>
                      <th className="px-4 py-3 font-medium">Prix</th>
                      <th className="px-4 py-3 font-medium">Stock</th>
                      <th className="px-4 py-3 font-medium">Statut</th>
                      <th className="px-4 py-3 font-medium hidden lg:table-cell">Suivi</th>
                      <th className="px-4 py-3 font-medium text-right">Actions</th>
                    </tr>
                  </thead>
                  <tbody>
                    {visibleProducts.map((p) => (
                      <tr key={p.id} className="border-t border-[#eee2e5]">
                        <td className="px-4 py-3">
                          <div className="flex items-center gap-3">
                            <div className="h-10 w-10 shrink-0 rounded-lg overflow-hidden bg-[#f5edf1]">
                              {p.photos && p.photos[0] ? (
                                /* eslint-disable-next-line @next/next/no-img-element */
                                <img src={getMediaUrl(p.photos[0], p.slug)} alt="" className="w-full h-full object-cover" />
                              ) : (
                                <div className="w-full h-full grid place-items-center text-sm">{p.stone}</div>
                              )}
                            </div>
                            <div>
                              <div className="font-medium">{p.name}</div>
                              <div className="text-xs text-[#8b737e]">{p.collection}</div>
                              {p.is_unique === true && (() => {
                                const stInfo = pieceStateFor(p.id, pieceHolds);
                                  const st = stInfo.state;
                                  const needsRelist = pieceNeedsRelist(stInfo, holdOrders[stInfo.orderId]); // ZENORIA_ADMIN_RELIST_SIGNAL_V1
                                return (
                                  <span className={"inline-block mt-1 rounded-full px-2 py-0.5 text-[10px] " + (needsRelist ? "bg-[#8f6075] text-white" : st === "sold" ? "bg-[#eeeaec] text-[#6b5f66]" : st === "reserved" ? "bg-amber-50 text-amber-800" : "bg-[#f7efdf] text-[#8a6116]")} data-testid="unique-badge">
                                    {needsRelist ? RELIST_LABEL : pieceBadgeLabel(st)}{stockFilter === "reserved" && st === "reserved" ? " · " + formatOrderReference(holdOrders[pieceStateFor(p.id, pieceHolds).orderId] || { id: pieceStateFor(p.id, pieceHolds).orderId }) : ""}
                                  </span>
                                );
                              })()}
                            </div>
                          </div>
                        </td>
                        <td className="px-4 py-3 hidden md:table-cell text-[#54434c]">
                          <FamilyBadge family={familyById(p.family_id)} loading={familiesStatus.loading} />
                        </td>
                        <td className="px-4 py-3">
                          {p.promo_price ? (
                            <>
                              <span className="line-through text-[#b0a3a9] mr-1.5">{formatEUR(p.price)}</span>
                              <span className="text-emerald-700 font-medium">{formatEUR(p.promo_price)}</span>
                            </>
                          ) : (
                            formatEUR(p.price)
                          )}
                        </td>
                        <td className="px-4 py-3">{p.is_unique === true ? "—" : p.stock}{p.is_unique !== true && productNeedsRelist(p, relistPending) && <span data-testid="relist-stock-badge" className="block mt-1 w-max rounded-full bg-[#8f6075] text-white px-2 py-0.5 text-[10px]">{RELIST_LABEL} · {pendingFor(p, relistPending).remaining}</span>}</td>
                        <td className="px-4 py-3">
                          <button
                            onClick={() => toggleActive(p)}
                            className={`rounded-full px-3 py-1 text-xs ${p.active ? "bg-emerald-50 text-emerald-700" : "bg-[#f0e6ea] text-[#8b737e]"}`}
                          >
                            {p.active ? "En ligne" : "Masquée"}
                          </button>
                        </td>
                        <td className="px-4 py-3 hidden lg:table-cell align-top">
                          <Tracking p={p} />
                        </td>
                        <td className="px-4 py-3">
                          <div className="flex justify-end gap-1.5">
                            <button onClick={() => openEditProduct(p)} className="h-8 w-8 grid place-items-center rounded-full hover:bg-[#f0e6ea]" aria-label={`Modifier ${p.name}`}>
                              <Pencil size={15} />
                            </button>
                            <button onClick={() => deleteProduct(p)} className="h-8 w-8 grid place-items-center rounded-full hover:bg-[#f0e6ea] text-red-600" aria-label={`Supprimer ${p.name}`}>
                              <Trash2 size={15} />
                            </button>
                          </div>
                        </td>
                      </tr>
                    ))}
                  </tbody>
                </table>
              </div>
            )}
          </>
        )}

        {tab === "promos" && (
          <>
            <div className="flex justify-between items-center mb-5">
              <div>
                <h1 className="font-serif text-2xl">Codes promo</h1>
                <p className="text-sm text-[#8b737e]">{promoCodes.length} code{promoCodes.length > 1 ? "s" : ""} configuré{promoCodes.length > 1 ? "s" : ""}</p>
              </div>
              <button
                onClick={openNewPromo}
                className="flex items-center gap-1.5 rounded-full bg-[#8f6075] hover:bg-[#71485b] text-white px-4 h-10 text-sm"
              >
                <Plus size={16} /> Nouveau code
              </button>
            </div>

            {promosLoading ? (
              <p className="text-sm text-[#8b737e]">Chargement des codes promo...</p>
            ) : (
              <div className="bg-white rounded-2xl border border-[#eee2e5] overflow-hidden">
                <table className="w-full text-sm">
                  <thead>
                    <tr className="bg-[#f5edf1] text-left text-[#8b737e]">
                      <th className="px-4 py-3 font-medium">Code</th>
                      <th className="px-4 py-3 font-medium">Avantage</th>
                      <th className="px-4 py-3 font-medium">Période</th>
                      <th className="px-4 py-3 font-medium">Statut</th>
                      <th className="px-4 py-3 font-medium text-right">Actions</th>
                    </tr>
                  </thead>
                  <tbody>
                    {promoCodes.map((p) => (
                      <tr key={p.code} className="border-t border-[#eee2e5]">
                        <td className="px-4 py-3 font-medium">{p.code}</td>
                        <td className="px-4 py-3 text-[#54434c]">{p.label}</td>
                        <td className="px-4 py-3 text-xs text-[#54434c]">
                          {p.starts_at || p.ends_at ? (
                            <>
                              <span className="whitespace-nowrap">{p.starts_at ? formatParis(p.starts_at) : "dès maintenant"}</span>
                              <span className="text-[#b0a3a9]"> → </span>
                              <span className="whitespace-nowrap">{p.ends_at ? formatParis(p.ends_at) : "sans fin"}</span>
                            </>
                          ) : (
                            <span className="text-[#8b737e]">Sans limite de dates</span>
                          )}
                        </td>
                        <td className="px-4 py-3">
                          <span className={"rounded-full px-3 py-1 text-xs " + promoCodeStatus(p, Date.now()).style}>
                            {promoCodeStatus(p, Date.now()).label}
                          </span>
                        </td>
                        <td className="px-4 py-3">
                          <div className="flex justify-end gap-1.5">
                            <button onClick={() => openEditPromo({ ...p, originalCode: p.code })} className="h-8 w-8 grid place-items-center rounded-full hover:bg-[#f0e6ea]" aria-label={`Modifier ${p.code}`}>
                              <Pencil size={15} />
                            </button>
                            <button onClick={() => deletePromo(p)} className="h-8 w-8 grid place-items-center rounded-full hover:bg-[#f0e6ea] text-red-600" aria-label={`Supprimer ${p.code}`}>
                              <Trash2 size={15} />
                            </button>
                          </div>
                        </td>
                      </tr>
                    ))}
                  </tbody>
                </table>
              </div>
            )}
          </>
        )}

        {tab === "familles" && <AdminFamilies status={familiesStatus} products={products} onProductsChanged={loadProducts} />}
        {tab === "promos" && <AdminBanners promoCodes={promoCodes} onCodesChanged={loadPromoCodes} siteMode={maintenanceActive && maintenance.row ? maintenance.row.mode : "off"} />}
        {tab === "tableau" && <AdminHome counters={counters} onGo={goTo} onOpenStock={openStock} />} {/* ZENORIA_HOME_5D_V1 */}
        {tab === "configuration" && <AdminConfig onGo={goTo} maintenance={maintenance} />} {/* ZENORIA_CONFIG_C1_V1 */}
        {tab === "connexions" && <AdminConnections />}

        {tab === "site" && <AdminSiteMedia />}

        {tab === "comptes" && <CrmAccounts />}

        {tab === "commandes" && <AdminOrders onIncidentChanged={counters.reload} />} {/* ZENORIA_L6_COMPTEURS : compteurs relus apres une action d'incident */}

        {tab === "avis" && <AdminReviews />}

                {/* ZENORIA_ADMIN_NAV_5A_V1 : groupe Réglages (cartes déplacées depuis l'onglet Commandes, contenu inchangé) */}
        {tab === "paiement" && (
          <>
            <div className="mb-5">
              <h1 className="font-serif text-2xl">Moyens de paiement</h1>
              <p className="text-sm text-[#8b737e]">Carte et virement, coordonnées bancaires, délais de paiement et d&apos;annulation automatique</p>
            </div>
            <AdminPaymentMethods />
          </>
        )}
        {tab === "facturation" && (
          <>
            <div className="mb-5">
              <h1 className="font-serif text-2xl">Facturation et TVA</h1>
              <p className="text-sm text-[#8b737e]">Identité du vendeur, TVA et numérotation des factures</p>
            </div>
            <AdminBilling />
          </>
        )}

        {tab === "rgpd" && <AdminDataRequests onPendingCountChange={setRgpdPendingCount} />}

        {tab === "quotas" && <AdminQuotas status={quota} />}

        {tab === "maintenance" && <AdminMaintenance status={maintenance} />}

        {tab === "sante" && <AdminHealth quotaAlerts={computeQuotaAlerts(quota)} quotaReady={!quota.loading && !quota.error} />}
      </main>
      </div>

      {/* FORMULAIRE PRODUIT */}
      {productForm && (
        <>
          <div className="fixed inset-0 bg-black/40 z-40" onClick={closeProductForm} />
          <div className="fixed z-40 inset-x-4 top-[4%] max-w-2xl mx-auto bg-white rounded-[2rem] shadow-2xl max-h-[92vh] overflow-y-auto">
            <form onSubmit={saveProduct} className="p-7">
              <div className="flex justify-between items-start mb-5">
                <h2 className="font-serif text-2xl">{productForm.id ? "Modifier le bijou" : "Nouveau bijou"}</h2> {/* ZENORIA_RENAME_COLLECTION_BIJOU_V1 */}
                <button type="button" onClick={closeProductForm} className="h-9 w-9 grid place-items-center rounded-full hover:bg-[#f0e6ea]"><X size={18} /></button>
              </div>

              {formError && <div className="mb-4 text-sm rounded-xl bg-red-50 text-red-600 px-4 py-3">{formError}</div>}

              {productForm.id && (
                <div className="mb-5 rounded-xl border border-[#eee2e5] bg-[#faf6f8] px-4 py-3">
                  <div className="text-[10px] uppercase tracking-widest text-[#9a7384] mb-1.5">Suivi de la collection</div>
                  <Tracking p={productForm} />
                </div>
              )}

              <div className="grid sm:grid-cols-2 gap-4">
                <label className="text-sm">
                  <span className="text-xs text-[#8b737e]">Nom de la collection</span>
                  <input required value={productForm.name} onChange={(e) => setProductForm({ ...productForm, name: e.target.value })}
                    className="mt-1 w-full rounded-xl border border-[#eadfe4] px-3 h-10 outline-none focus:border-[#8f6075]" />
                </label>
                <label className="text-sm">
                  <span className="text-xs text-[#8b737e]">Identifiant technique (slug)</span>
                  <input required value={productForm.slug} onChange={(e) => setProductForm({ ...productForm, slug: e.target.value })}
                    placeholder="ex. bleu-de-mer"
                    className="mt-1 w-full rounded-xl border border-[#eadfe4] px-3 h-10 outline-none focus:border-[#8f6075]" />
                </label>

                <label className="text-sm">
                  <span className="text-xs text-[#8b737e]">Famille (saison)</span>
                  <select
                    required
                    value={productForm.family_id ?? ""}
                    onChange={(e) => {
                      const id = e.target.value ? Number(e.target.value) : null;
                      setProductForm({
                        ...productForm,
                        family_id: id,
                        neighbour_family_id: id && String(productForm.neighbour_family_id) === String(id) ? null : productForm.neighbour_family_id,
                      });
                    }}
                    className="mt-1 w-full rounded-xl border border-[#eadfe4] px-3 h-10 outline-none focus:border-[#8f6075] bg-white"
                  >
                    <option value="">Choisir une famille…</option>
                    {familiesStatus.families.map((f) => (
                      <option key={f.id} value={f.id}>
                        {f.name}
                        {f.active ? "" : " (masquée)"}
                      </option>
                    ))}
                  </select>
                  {familiesStatus.error && <span className="text-[11px] text-red-600">{familiesStatus.error}</span>}
                </label>
                <label className="text-sm">
                  <span className="text-xs text-[#8b737e]">Intention (ex. Sérénité, Amour...)</span>
                  <input required value={productForm.collection} onChange={(e) => setProductForm({ ...productForm, collection: e.target.value })}
                    className="mt-1 w-full rounded-xl border border-[#eadfe4] px-3 h-10 outline-none focus:border-[#8f6075]" />
                </label>

                <label className="text-sm sm:col-span-2">
                  <span className="text-xs text-[#8b737e]">Phrase d&apos;énergie (sous-titre affiché sur la fiche)</span>
                  <input value={productForm.energy} onChange={(e) => setProductForm({ ...productForm, energy: e.target.value })}
                    className="mt-1 w-full rounded-xl border border-[#eadfe4] px-3 h-10 outline-none focus:border-[#8f6075]" />
                </label>
                <label className="text-sm sm:col-span-2">
                  <span className="text-xs text-[#8b737e]">Saison voisine (facultatif)</span>
                  <select
                    value={productForm.neighbour_family_id ?? ""}
                    onChange={(e) => setProductForm({ ...productForm, neighbour_family_id: e.target.value ? Number(e.target.value) : null })}
                    className="mt-1 w-full rounded-xl border border-[#eadfe4] px-3 h-10 outline-none focus:border-[#8f6075] bg-white"
                  >
                    <option value="">Aucune</option>
                    {familiesStatus.families
                      .filter((f) => f.is_season && String(f.id) !== String(productForm.family_id))
                      .map((f) => (
                        <option key={f.id} value={f.id}>
                          {f.name}
                        </option>
                      ))}
                  </select>
                  <span className="text-[11px] text-[#8b737e]">Le quiz colorimétrie peut proposer cette collection aux profils voisins de sa saison.</span>
                </label>

                <label className="text-sm">
                  <span className="text-xs text-[#8b737e]">Prix (€)</span>
                  <input required type="number" min="0" step="0.01" value={productForm.price} onChange={(e) => setProductForm({ ...productForm, price: e.target.value })}
                    className="mt-1 w-full rounded-xl border border-[#eadfe4] px-3 h-10 outline-none focus:border-[#8f6075]" />
                </label>
                <label className="text-sm">
                  <span className="text-xs text-[#8b737e]">Prix promotionnel (€, optionnel)</span>
                  <input type="number" min="0" step="0.01" value={productForm.promo_price} onChange={(e) => setProductForm({ ...productForm, promo_price: e.target.value })}
                    placeholder="laisser vide si aucune promotion"
                    className="mt-1 w-full rounded-xl border border-[#eadfe4] px-3 h-10 outline-none focus:border-[#8f6075]" />
                </label>

                <label className="text-sm">
                  <span className="text-xs text-[#8b737e]">Stock disponible{productForm.is_unique === true ? " (ignoré : la disponibilité vient des réservations)" : ""}</span>
                  <input type="number" min="0" value={productForm.stock} onChange={(e) => setProductForm({ ...productForm, stock: e.target.value })} disabled={productForm.is_unique === true}
                    className="mt-1 w-full rounded-xl border border-[#eadfe4] px-3 h-10 outline-none focus:border-[#8f6075] disabled:opacity-50 disabled:bg-[#f6f1f3]" />
                </label>
                <label className="text-sm flex items-end">
                  <span className="flex items-center gap-2">
                    <input type="checkbox" checked={productForm.active} onChange={(e) => setProductForm({ ...productForm, active: e.target.checked })} className="h-4 w-4" />
                    <span>Visible sur le site</span>
                  </span>
                </label>
                <label className="text-sm flex items-end sm:col-span-2" data-testid="unique-checkbox">
                  <span className="flex items-start gap-2">
                    <input type="checkbox" checked={productForm.is_unique === true} onChange={(e) => { setUniqueWarning(null); setProductForm({ ...productForm, is_unique: e.target.checked }); }} className="h-4 w-4 mt-0.5" />
                    <span>
                      <b>Pièce unique</b>{" "}
                      <span className="text-xs text-[#8b737e]">(un seul exemplaire : réservée dès la validation d&apos;une commande, vendue une seule fois, quantité limitée à 1)</span>
                    </span>
                  </span>
                </label>
                {productForm.id && (() => {
                  const info = pieceStateFor(productForm.id, pieceHolds);
                  if (info.state === "available") return null;
                  const order = holdOrders[info.orderId] || { id: info.orderId };
                  const ref = formatOrderReference(order);
                  const canRelist = pieceNeedsRelist(info, order); // ZENORIA_ADMIN_RELIST_SIGNAL_V1
                  return (
                    <div className={"sm:col-span-2 rounded-xl px-4 py-3 text-xs leading-5 " + (canRelist ? "bg-[#f5edf1] text-[#412f3b] ring-1 ring-[#8f6075]" : "bg-amber-50 text-amber-900")} data-testid="piece-state-box">
                        {canRelist && <div data-testid="relist-title" className="font-semibold text-[#8f6075] mb-1">Commande remboursée : cette pièce peut être remise en vente.</div>}
                      {info.state === "reserved"
                        ? "Cette pièce est réservée par la commande " + ref + ". Annulez ou confirmez d'abord cette commande."
                        : "Cette pièce est vendue (commande " + ref + ")." + (canRelist ? "" : " Pour la remettre en vente, marquez d'abord la commande comme remboursée.")}
                      {canRelist && (
                        <div className="mt-2">
                          <button type="button" onClick={() => relistPiece(info.orderId, productForm.id, 1)} className="rounded-full bg-[#8f6075] hover:bg-[#71485b] text-white px-4 h-8 text-xs">Remettre en vente</button>
                        </div>
                      )}
                    </div>
                  );
                })()}

                  {productForm.id && productForm.is_unique !== true && pendingFor(productForm, relistPending) && ( /* ZENORIA_MP3_5C_PART2 */
                    <div className="sm:col-span-2 rounded-xl px-4 py-3 text-xs leading-5 bg-[#f5edf1] text-[#412f3b] ring-1 ring-[#8f6075]" data-testid="relist-stock-box">
                      <div className="font-semibold text-[#8f6075] mb-1">{RELIST_LABEL} : {pendingFor(productForm, relistPending).remaining} exemplaire(s) remboursé(s)</div>
                      {pendingFor(productForm, relistPending).orders.map((o) => {
                        const key = String(o.order_id);
                        const raw = relistQty[key] ?? String(o.remaining);
                        const n = parseRelistQty(raw, o.remaining);
                        return (
                          <div key={key} className="flex flex-wrap items-center gap-2 mt-1.5">
                            <span>Commande {formatOrderReference(holdOrders[o.order_id] || { id: o.order_id })} · restant(s) {o.remaining}</span>
                            <input type="number" min={1} max={o.remaining} step={1} value={raw} onChange={(e) => setRelistQty((q) => ({ ...q, [key]: e.target.value }))} aria-label="Quantité à remettre en vente" className="w-20 rounded-full border border-[#eadfe4] bg-white px-3 h-8 text-xs" />
                            <button type="button" disabled={n === null} onClick={() => relistPiece(o.order_id, productForm.id, n)} className="rounded-full bg-[#8f6075] hover:bg-[#71485b] text-white px-4 h-8 text-xs disabled:opacity-50">Remettre en vente</button>
                          </div>
                        );
                      })}
                      <p className="mt-1.5 text-[#8b737e]">Le stock n&apos;est augmenté qu&apos;après votre confirmation du contrôle physique.</p>
                    </div>
                  )}
                <label className="text-sm sm:col-span-2">
                  <span className="text-xs text-[#8b737e]">Phrases de présentation (descriptif de vente)</span>
                  <textarea rows={3} value={productForm.pitch} onChange={(e) => setProductForm({ ...productForm, pitch: e.target.value })}
                    className="mt-1 w-full rounded-xl border border-[#eadfe4] px-3 py-2 outline-none focus:border-[#8f6075]" />
                </label>

                {/* PHOTOS — upload direct */}
                <div className="sm:col-span-2">
                  <span className="text-xs text-[#8b737e]">Photos</span>
                  <div className="flex flex-wrap gap-3 mt-2">
                    {productForm.photos.map((path, idx) => (
                      <div key={path + idx} className="relative h-20 w-20 rounded-xl overflow-hidden bg-[#f5edf1] border border-[#eadfe4]">
                        {/* eslint-disable-next-line @next/next/no-img-element */}
                        <img src={getMediaUrl(path, productForm.slug)} alt="" className="w-full h-full object-cover" />
                        <button
                          type="button"
                          onClick={() => removePhoto(idx)}
                          className="absolute top-1 right-1 h-5 w-5 rounded-full bg-black/60 text-white grid place-items-center hover:bg-black/80"
                          aria-label="Retirer cette photo"
                        >
                          <X size={12} />
                        </button>
                      </div>
                    ))}
                    <label
                      className={`h-20 w-20 rounded-xl border-2 border-dashed grid place-items-center text-center text-[11px] leading-tight px-1 ${
                        !productForm.slug.trim() || uploadingPhoto
                          ? "border-[#eadfe4] text-[#c9bcc3] cursor-not-allowed"
                          : "border-[#d9c5cc] text-[#8f6075] cursor-pointer hover:bg-[#f5edf1]"
                      }`}
                    >
                      {uploadingPhoto ? (
                        "Envoi..."
                      ) : (
                        <span className="flex flex-col items-center gap-1">
                          <Upload size={16} /> Ajouter
                        </span>
                      )}
                      <input
                        type="file"
                        accept="image/*"
                        multiple
                        disabled={!productForm.slug.trim() || uploadingPhoto}
                        onChange={handlePhotoUpload}
                        className="hidden"
                      />
                    </label>
                  </div>
                  {!productForm.slug.trim() && (
                    <p className="text-[11px] text-amber-700 mt-1.5">Renseignez d&apos;abord l&apos;identifiant (slug) ci-dessus avant d&apos;ajouter des photos.</p>
                  )}
                </div>

                {/* VIDÉO — upload direct */}
                <div className="sm:col-span-2">
                  <span className="text-xs text-[#8b737e]">Vidéo (optionnelle)</span>
                  <div className="mt-2">
                    {productForm.video ? (
                      <div className="relative inline-block">
                        <video src={getMediaUrl(productForm.video, productForm.slug)} className="h-28 rounded-xl bg-black" controls muted />
                        <button
                          type="button"
                          onClick={removeVideo}
                          className="absolute top-1.5 right-1.5 h-6 w-6 rounded-full bg-black/60 text-white grid place-items-center hover:bg-black/80"
                          aria-label="Retirer la vidéo"
                        >
                          <X size={14} />
                        </button>
                      </div>
                    ) : (
                      <label
                        className={`inline-flex items-center gap-2 rounded-xl border-2 border-dashed px-4 py-3 text-sm ${
                          !productForm.slug.trim() || uploadingVideo
                            ? "border-[#eadfe4] text-[#c9bcc3] cursor-not-allowed"
                            : "border-[#d9c5cc] text-[#8f6075] cursor-pointer hover:bg-[#f5edf1]"
                        }`}
                      >
                        <Film size={16} />
                        {uploadingVideo ? "Envoi en cours..." : "Ajouter une vidéo"}
                        <input
                          type="file"
                          accept="video/*"
                          disabled={!productForm.slug.trim() || uploadingVideo}
                          onChange={handleVideoUpload}
                          className="hidden"
                        />
                      </label>
                    )}
                  </div>
                  <p className="text-[11px] text-[#8b737e] mt-1.5">
                    Formats acceptés : MP4, MOV, WebM ({MAX_FILE_MB} Mo au maximum, 60 s au maximum). La vidéo est recadrée, compressée,
                    filigranée et enregistrée sans le son : le traitement se fait dans votre navigateur, en temps réel.
                  </p>
                </div>

                {mediaError && (
                  <div className="sm:col-span-2 text-sm rounded-xl bg-red-50 text-red-600 px-4 py-3">{mediaError}</div>
                )}

                <label className="text-sm">
                  <span className="text-xs text-[#8b737e]">Couleur du visuel de secours</span>
                  <select value={productForm.color} onChange={(e) => setProductForm({ ...productForm, color: e.target.value })}
                    className="mt-1 w-full rounded-xl border border-[#eadfe4] px-3 h-10 outline-none focus:border-[#8f6075] bg-white">
                    {GRADIENT_OPTIONS.map((g) => <option key={g.value} value={g.value}>{g.label}</option>)}
                  </select>
                  <span className="text-[11px] text-[#8b737e]">Affiché uniquement si les photos ne chargent pas.</span>
                </label>
                <label className="text-sm">
                  <span className="text-xs text-[#8b737e]">Symbole (emoji)</span>
                  <input value={productForm.stone} onChange={(e) => setProductForm({ ...productForm, stone: e.target.value })}
                    placeholder="💎"
                    className="mt-1 w-full rounded-xl border border-[#eadfe4] px-3 h-10 outline-none focus:border-[#8f6075]" />
                </label>

                <div className="sm:col-span-2">
                  <div className="flex items-center justify-between mb-2">
                    <span className="text-xs text-[#8b737e]">Couleurs dominantes de la bague (0 à 3)</span>
                    {productForm.dominant_colors.length < DOMINANT_MAX && (
                      <button type="button" onClick={addDominantColor} className="text-xs text-[#8f6075] underline">+ Ajouter une couleur</button>
                    )}
                  </div>
                  {productForm.dominant_colors.length === 0 && (
                    <p className="text-xs text-[#8b737e] italic">Aucune couleur dominante renseignée pour le moment.</p>
                  )}
                  <div className="space-y-2">
                    {productForm.dominant_colors.map((c, idx) => (
                      <div key={idx} className="flex gap-2 items-center">
                        <input value={c.name} maxLength={DOMINANT_NAME_MAX} onChange={(e) => updateDominantColor(idx, "name", e.target.value)} placeholder="Nom (ex. Brun doré)"
                          className="flex-1 min-w-0 rounded-lg border border-[#eadfe4] px-2.5 h-9 text-sm outline-none focus:border-[#8f6075]" />
                        <input type="color" value={c.hex || "#a0764f"} onChange={(e) => updateDominantColor(idx, "hex", e.target.value)} aria-label="Couleur"
                          className="h-9 w-9 rounded-lg border border-[#eadfe4]" />
                        <button type="button" onClick={() => removeDominantColor(idx)} aria-label="Retirer cette couleur"
                          className="h-9 w-9 shrink-0 grid place-items-center rounded-full hover:bg-[#f0e6ea] text-[#9a7384]">
                          <Trash2 size={15} />
                        </button>
                      </div>
                    ))}
                  </div>
                  <p className="text-[11px] text-[#8b737e] mt-1.5">
                    Le quiz colorimétrie s&apos;en sert pour expliquer pourquoi une bague va à une cliente (par exemple : ce brun chocolat rappelle vos cheveux).
                  </p>
                </div>
              </div>

              {uniqueWarning && uniqueWarning.productId === productForm.id && (
                <div className="mt-4 rounded-xl bg-amber-50 text-amber-900 px-4 py-3 text-xs leading-5" role="alert" data-testid="unique-warning">
                  <b>Attention :</b> {uniqueWarning.sold} commande(s) payée(s) et {uniqueWarning.open} commande(s) en attente contiennent déjà cette bague
                  {uniqueWarning.last ? " (dernière vente le " + new Date(uniqueWarning.last).toLocaleDateString("fr-FR", { timeZone: "Europe/Paris" }) + ")" : ""}.
                  {" "}Une pièce unique cochée sera proposée à la vente comme un exemplaire neuf. Cliquez sur « Enregistrer quand même » pour confirmer.
                </div>
              )}
              <div className="flex gap-3 mt-6">
                <button type="submit" disabled={saving || uploadingPhoto || uploadingVideo} className="flex-1 rounded-full bg-[#8f6075] hover:bg-[#71485b] text-white h-11 text-sm font-medium disabled:opacity-60">
                  {saving ? "Enregistrement..." : uniqueWarning && uniqueWarning.productId === productForm.id ? "Enregistrer quand même" : "Enregistrer"}
                </button>
                <button type="button" onClick={closeProductForm} className="rounded-full border border-[#d9c5cc] px-6 h-11 text-sm">
                  Annuler
                </button>
              </div>
            </form>
          </div>
        </>
      )}

      {/* FORMULAIRE CODE PROMO */}
      {promoForm && (
        <>
          <div className="fixed inset-0 bg-black/40 z-40" onClick={closePromoForm} />
          <div className="fixed z-40 inset-x-4 top-[10%] max-w-md mx-auto bg-white rounded-[2rem] shadow-2xl">
            <form onSubmit={savePromo} className="p-7">
              <div className="flex justify-between items-start mb-5">
                <h2 className="font-serif text-2xl">{promoForm.originalCode ? "Modifier le code" : "Nouveau code promo"}</h2>
                <button type="button" onClick={closePromoForm} className="h-9 w-9 grid place-items-center rounded-full hover:bg-[#f0e6ea]"><X size={18} /></button>
              </div>

              {formError && <div className="mb-4 text-sm rounded-xl bg-red-50 text-red-600 px-4 py-3">{formError}</div>}

              <div className="space-y-4">
                <label className="text-sm block">
                  <span className="text-xs text-[#8b737e]">Code (tel que la cliente le saisit)</span>
                  <input required value={promoForm.code} onChange={(e) => setPromoForm({ ...promoForm, code: e.target.value.toUpperCase() })}
                    className="mt-1 w-full rounded-xl border border-[#eadfe4] px-3 h-10 outline-none focus:border-[#8f6075] uppercase" />
                </label>
                <label className="text-sm block">
                  <span className="text-xs text-[#8b737e]">Type d&apos;avantage</span>
                  <select value={promoForm.type} onChange={(e) => setPromoForm({ ...promoForm, type: e.target.value })}
                    className="mt-1 w-full rounded-xl border border-[#eadfe4] px-3 h-10 outline-none focus:border-[#8f6075] bg-white">
                    <option value="percent">Pourcentage de remise</option>
                    <option value="fixed">Montant fixe en euros</option>
                    <option value="shipping">Livraison offerte</option>
                  </select>
                </label>
                {promoForm.type !== "shipping" && (
                  <label className="text-sm block">
                    <span className="text-xs text-[#8b737e]">{promoForm.type === "percent" ? "Pourcentage (ex. 10)" : "Montant en euros (ex. 5)"}</span>
                    <input required type="number" min="0" step="0.01" value={promoForm.value} onChange={(e) => setPromoForm({ ...promoForm, value: e.target.value })}
                      className="mt-1 w-full rounded-xl border border-[#eadfe4] px-3 h-10 outline-none focus:border-[#8f6075]" />
                  </label>
                )}
                <label className="text-sm block">
                  <span className="text-xs text-[#8b737e]">Libellé affiché dans le panier</span>
                  <input required value={promoForm.label} onChange={(e) => setPromoForm({ ...promoForm, label: e.target.value })}
                    className="mt-1 w-full rounded-xl border border-[#eadfe4] px-3 h-10 outline-none focus:border-[#8f6075]" />
                </label>
                <div className="grid grid-cols-2 gap-3">
                  <label className="text-sm block">
                    <span className="text-xs text-[#8b737e]">Valable à partir du (facultatif)</span>
                    <input type="datetime-local" value={promoForm.starts_at || ""} onChange={(e) => setPromoForm({ ...promoForm, starts_at: e.target.value })}
                      className="mt-1 w-full rounded-xl border border-[#eadfe4] px-3 h-10 text-sm outline-none focus:border-[#8f6075]" />
                  </label>
                  <label className="text-sm block">
                    <span className="text-xs text-[#8b737e]">Jusqu&apos;au (facultatif)</span>
                    <input type="datetime-local" value={promoForm.ends_at || ""} onChange={(e) => setPromoForm({ ...promoForm, ends_at: e.target.value })}
                      className="mt-1 w-full rounded-xl border border-[#eadfe4] px-3 h-10 text-sm outline-none focus:border-[#8f6075]" />
                  </label>
                </div>
                <p className="text-[11px] text-[#8b737e] -mt-2">Heure de Paris. Sans dates, le code est valable en permanence ; hors période, la boutique ne l&apos;accepte plus.</p>
                <label className="flex items-center gap-2 text-sm">
                  <input type="checkbox" checked={promoForm.active} onChange={(e) => setPromoForm({ ...promoForm, active: e.target.checked })} className="h-4 w-4" />
                  <span>Code actif</span>
                </label>
              </div>

              <div className="flex gap-3 mt-6">
                <button type="submit" disabled={saving} className="flex-1 rounded-full bg-[#8f6075] hover:bg-[#71485b] text-white h-11 text-sm font-medium">
                  {saving ? "Enregistrement..." : "Enregistrer"}
                </button>
                <button type="button" onClick={closePromoForm} className="rounded-full border border-[#d9c5cc] px-6 h-11 text-sm">
                  Annuler
                </button>
              </div>
            </form>
          </div>
        </>
      )}

      {/* CADRAGE ET TRAITEMENT DES VIDEOS */}
      {videoRequest && <VideoCropper key={videoRequest.id} file={videoRequest.file} onResult={finishVideo} />}

      {/* CADRAGE DES PHOTOS */}
      {cropRequest && (
        <PhotoCropper
          key={cropRequest.index}
          file={cropRequest.file}
          index={cropRequest.index}
          total={cropRequest.total}
          onResult={finishCrop}
        />
      )}
    </div>
  );
}
