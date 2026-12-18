import React, { useCallback, useEffect, useMemo, useRef, useState } from "react"; // ZENORIA_NAV_5H_V1 : useRef
// ZENORIA_ADMIN_NAV_5A_V1 : AdminBilling et AdminPaymentMethods sont affichés dans le groupe Réglages (pages/admin.js)
import { RefreshCw, FileDown, X, UserRound, ShieldCheck } from "lucide-react"; // ZENORIA_INVOICE_STEP3B_V1 · ZENORIA_ACCOUNT_SECURITY_READ_V1
import { supabase, getMediaUrl } from "@/lib/supabase";
import { parseBankTransfer, BANK_TRANSFER_KEY, DEFAULT_BANK_TRANSFER, autoCancelAt, isAutoCancelAlert, formatAutoCancel } from "@/lib/paymentSettings"; // ZENORIA_ADMIN_TRANSFER_V1 · ZENORIA_AUTO_CANCEL_UI_V1
// ZENORIA_ORDERS_5B5_V1 : imports regroupés en tête de fichier
import { orderStatusInfo, formatOrderPrice, formatOrderReference } from "@/lib/orderDisplay"; // ZENORIA_ACCOUNT_STEP13_V1
import { parisDay, parisDayDiff, addDaysToParisDay } from "@/lib/dates"; // ZENORIA_ORDER_DATES_V1
import { isRefundable, validateRefundForm, refundErrorMessage, refundableAmount, refundMinInstant, validateFullRefund } from "@/lib/refundActions"; // ZENORIA_MP3_5B // ZENORIA_ADMIN_REFUND_V1
import { relistableLines, buildRelistItems, relistErrorMessage } from "@/lib/relistActions"; // ZENORIA_MP3_5C_PART2
import { INCIDENT_REASONS, reasonsFor, canOpenIncident, parseIncidentAmount, validateIncidentForm, validateIncidentRefund, openIncidentFor, incidentErrorMessage, incidentsLoadResult, incidentActionsBlocked, readProductionMode } from "@/lib/incidentActions"; // ZENORIA_MP3_5E // ZENORIA_L6_ETAT_INCONNU
// ZENORIA_FLAGGED_5E_V1 : signalement des comptes à 3 annulations par la cliente sur 30 jours
import { useFlaggedAccounts } from "@/lib/flaggedAccounts";
import FlaggedBadge from "@/components/FlaggedBadge";
// ZENORIA_HOME_5D_V1 : l'Accueil ouvre cet écran avec un filtre déjà choisi
import { peekOrdersHandoff, clearOrdersHandoff, crmIncludeTestFromMode } from "@/lib/adminCounters"; // ZENORIA_M1C_CASE_TEST
import { fetchAllRows, crmLoadFailure } from "@/lib/fetchAllRows"; // ZENORIA_M1A_PAGINATION
import { accountDisplayName, accountAccessState, activeSessionsLabel, resetAvailability, authActionLabel, authActionStatusView, authActionErrorLabel } from "@/lib/accountSecurityView"; // ZENORIA_ACCOUNT_SECURITY_READ_V1 · ZENORIA_ACCOUNT_SECURITY_HISTORY_3B_V1

// ZENORIA_INVOICE_STEP3B_V1 : télécharge la facture PDF d'une commande depuis l'admin (même route que l'espace cliente ;
// issue_invoice_for_order autorise un compte administrateur à générer la facture de n'importe quelle commande).
async function downloadInvoiceAdmin(orderId, onError) {
  try {
    const { data } = await supabase.auth.getSession();
    const token = data && data.session ? data.session.access_token : null;
    if (!token) { onError("Session expirée : reconnectez-vous."); return; }
    const res = await fetch(`/api/invoice/${orderId}`, { headers: { Authorization: `Bearer ${token}` } });
    if (!res.ok) {
      let message = "Impossible de générer la facture pour le moment.";
      try { const j = await res.json(); if (j && j.error) message = j.error; } catch (e) { /* réponse non JSON */ }
      onError(message);
      return;
    }
    const blob = await res.blob();
    const url = window.URL.createObjectURL(blob);
    const a = document.createElement("a");
    const match = /filename="([^"]+)"/.exec(res.headers.get("Content-Disposition") || "");
    a.href = url;
    a.download = match ? match[1] : `facture-${orderId}.pdf`;
    document.body.appendChild(a);
    a.click();
    a.remove();
    window.URL.revokeObjectURL(url);
  } catch (e) {
    onError("Impossible de générer la facture pour le moment.");
  }
}

// ============================================================
// GROUPE « CRM » de l'administration (/admin)
//
// Deux écrans :
//  - CrmAccounts : la liste des comptes créés sur le site. C'est tout ce que la base contient pour
//    l'instant sur les clientes : une adresse e-mail et des dates. Les données viennent de la fonction
//    SQL admin_list_accounts() (voir supabase_admin_connections.sql), réservée aux administrateurs.
//  - AdminOrders : les commandes (l'ancien écran « À venir », CrmRoadmap, est supprimé au lot 5a).
// ============================================================

const TIME_ZONE = "Europe/Paris";

function formatDateTime(value) {
  if (!value) return "—";
  return new Date(value).toLocaleString("fr-FR", { dateStyle: "short", timeStyle: "short", timeZone: TIME_ZONE });
}

// ZENORIA_ORDER_JOURNAL_V1 : date seule (sans heure), en heure de Paris
function formatDateOnly(value) {
  if (!value) return "—";
  return new Date(value).toLocaleDateString("fr-FR", { timeZone: TIME_ZONE });
}
function friendlyError(err) {
  const msg = (err && err.message) || String(err || "");
  if (/could not find the function|schema cache|does not exist/i.test(msg)) {
    return "La liste des comptes n'est pas installée. Exécutez le script supabase_admin_connections.sql dans Supabase (SQL Editor).";
  }
  return "Impossible de charger les comptes : " + msg;
}

// ZENORIA_ACCOUNT_SECURITY_READ_V1 : fiche détaillée en lecture seule.
function AccountDetailPanel({ account, flaggedCount, onClose }) {
  const state = accountAccessState(account);
  const reset = resetAvailability();
  const [securityHistory, setSecurityHistory] = useState([]); // ZENORIA_ACCOUNT_SECURITY_HISTORY_3B_V1
  const [securityHistoryLoading, setSecurityHistoryLoading] = useState(true);
  const [securityHistoryError, setSecurityHistoryError] = useState("");
  useEffect(() => {
    const onKeyDown = (event) => { if (event.key === "Escape") onClose(); };
    window.addEventListener("keydown", onKeyDown);
    return () => window.removeEventListener("keydown", onKeyDown);
  }, [onClose]);
  useEffect(() => {
    let active = true;
    setSecurityHistory([]);
    setSecurityHistoryError("");
    setSecurityHistoryLoading(true);
    supabase.rpc("admin_list_auth_admin_actions", { p_target_user_id: account.account_id, p_limit: 10 })
      .then(({ data, error }) => {
        if (!active) return;
        if (error) {
          setSecurityHistoryError("Impossible de charger l’historique des actions de sécurité.");
          setSecurityHistory([]);
        } else {
          setSecurityHistory(Array.isArray(data) ? data : []);
        }
        setSecurityHistoryLoading(false);
      });
    return () => { active = false; };
  }, [account.account_id]); // ZENORIA_ACCOUNT_SECURITY_HISTORY_3B_V1
  const toneClass = state.tone === "ok" ? "bg-emerald-50 text-emerald-700" : state.tone === "warn" ? "bg-amber-50 text-amber-700" : "bg-[#f5edf1] text-[#8f6075]";
  return (
    <div className="fixed inset-0 z-[70] flex justify-end bg-black/40" role="dialog" aria-modal="true" aria-labelledby="account-detail-title" data-testid="account-detail-dialog" onMouseDown={(event) => { if (event.target === event.currentTarget) onClose(); }}>
      <div className="h-full w-full max-w-xl overflow-y-auto bg-[#fbf8f4] shadow-2xl" onMouseDown={(event) => event.stopPropagation()}>
        <div className="sticky top-0 z-10 flex items-start justify-between gap-4 border-b border-[#eee2e5] bg-[#fbf8f4]/95 px-5 py-4 backdrop-blur">
          <div><h2 id="account-detail-title" className="font-serif text-2xl text-[#412f3b]">Compte client</h2><p className="break-all text-sm text-[#8b737e]">{account.email || "—"}</p></div>
          <button type="button" onClick={onClose} aria-label="Fermer la fiche du compte" className="grid h-10 w-10 shrink-0 place-items-center rounded-full border border-[#d9c5cc] hover:bg-[#f5edf1]"><X size={18} /></button>
        </div>
        <div className="space-y-4 p-5">
          <section className="rounded-2xl border border-[#eee2e5] bg-white p-4" data-testid="account-profile-card">
            <div className="mb-3 flex items-center gap-2 text-sm font-medium text-[#412f3b]"><UserRound size={17} /> Profil et activité</div>
            <dl className="grid grid-cols-1 gap-3 text-sm sm:grid-cols-2">
              <div><dt className="text-xs text-[#8b737e]">Cliente</dt><dd className="mt-0.5 text-[#412f3b]">{accountDisplayName(account)}</dd></div>
              <div><dt className="text-xs text-[#8b737e]">Téléphone</dt><dd className="mt-0.5 text-[#412f3b]">{account.profile?.phone || "Non renseigné"}</dd></div>
              <div><dt className="text-xs text-[#8b737e]">Compte créé</dt><dd className="mt-0.5 text-[#412f3b]">{formatDateTime(account.created_at)}</dd></div>
              <div><dt className="text-xs text-[#8b737e]">Identifiant Auth</dt><dd className="mt-0.5 break-all font-mono text-[11px] text-[#54434c]">{account.account_id}</dd></div>
            </dl>
            {flaggedCount > 0 && <div className="mt-4 rounded-xl border border-red-200 bg-red-50 px-3 py-2 text-xs text-red-800">Compte à surveiller : {flaggedCount} annulations par la cliente sur les 30 derniers jours.</div>}
          </section>
          <section className="rounded-2xl border border-[#eee2e5] bg-white p-4" data-testid="account-security-card">
            <div className="mb-3 flex items-center gap-2 text-sm font-medium text-[#412f3b]"><ShieldCheck size={17} /> Accès et sécurité</div>
            <span className={"inline-flex rounded-full px-3 py-1 text-xs " + toneClass}>{state.label}</span>
            <p className="mt-2 text-xs leading-5 text-[#70656a]">{state.detail}</p>
            <dl className="mt-4 grid grid-cols-1 gap-3 text-sm sm:grid-cols-2">
              <div><dt className="text-xs text-[#8b737e]">Adresse e-mail</dt><dd className="mt-0.5 break-all text-[#412f3b]">{account.email || "—"}</dd></div>
              <div><dt className="text-xs text-[#8b737e]">Méthode</dt><dd className="mt-0.5 text-[#412f3b]">E-mail</dd></div>
              <div><dt className="text-xs text-[#8b737e]">Confirmation</dt><dd className="mt-0.5 text-[#412f3b]">{account.confirmed_at ? formatDateTime(account.confirmed_at) : "Non confirmée"}</dd></div>
              <div><dt className="text-xs text-[#8b737e]">Dernière connexion</dt><dd className="mt-0.5 text-[#412f3b]">{account.last_sign_in_at ? formatDateTime(account.last_sign_in_at) : "Jamais"}</dd></div>
              <div><dt className="text-xs text-[#8b737e]">Sessions</dt><dd className="mt-0.5 text-[#412f3b]">{activeSessionsLabel(account.active_sessions)}</dd></div>
              <div><dt className="text-xs text-[#8b737e]">Rôle</dt><dd className="mt-0.5 text-[#412f3b]">{account.is_admin_account ? "Administrateur" : "Cliente"}</dd></div>
            </dl>
            <div className="mt-4 rounded-xl border border-amber-200 bg-amber-50 px-3 py-3">
              <div className="text-sm font-medium text-amber-900">{reset.label}</div><p className="mt-1 text-xs leading-5 text-amber-800">{reset.detail}</p>
              <button type="button" disabled className="mt-3 h-9 cursor-not-allowed rounded-full bg-[#8f6075] px-4 text-xs font-medium text-white opacity-45">Envoyer un lien de réinitialisation</button>
            </div>
          </section>
          <section className="rounded-2xl border border-[#eee2e5] bg-white p-4" data-testid="account-security-history"> {/* ZENORIA_ACCOUNT_SECURITY_HISTORY_3B_V1 */}
            <div className="mb-3 flex items-center gap-2 text-sm font-medium text-[#412f3b]"><ShieldCheck size={17} /> Historique des accès et de la sécurité</div>
            {securityHistoryLoading ? (
              <p className="text-xs text-[#8b737e]" aria-live="polite">Chargement de l’historique…</p>
            ) : securityHistoryError ? (
              <div className="rounded-xl border border-red-200 bg-red-50 px-3 py-2 text-xs text-red-700" role="alert">
                {securityHistoryError} La fiche du compte reste disponible.
              </div>
            ) : securityHistory.length === 0 ? (
              <p className="text-xs leading-5 text-[#8b737e]">Aucune action d’accès ou de sécurité n’a encore été enregistrée pour ce compte.</p>
            ) : (
              <ol className="space-y-3">
                {securityHistory.map((entry) => {
                  const statusView = authActionStatusView(entry.status);
                  const errorLabel = authActionErrorLabel(entry.error_code);
                  return (
                    <li key={entry.id} className="rounded-xl border border-[#eee2e5] bg-[#fbf8f4] px-3 py-3" data-testid="account-security-history-row">
                      <div className="flex flex-wrap items-start justify-between gap-2">
                        <div className="min-w-0">
                          <div className="text-sm font-medium text-[#412f3b]">{authActionLabel(entry.action)}</div>
                          <div className="mt-0.5 text-[11px] text-[#8b737e]">{formatDateTime(entry.requested_at)}</div>
                        </div>
                        <span className={"shrink-0 rounded-full px-2.5 py-1 text-[11px] " + statusView.className}>{statusView.label}</span>
                      </div>
                      <div className="mt-2 text-xs leading-5 text-[#54434c]">
                        <span className="text-[#8b737e]">Auteur : </span>{entry.requested_by_email || "Non renseigné"}
                      </div>
                      {errorLabel && <div className="text-xs leading-5 text-[#8b737e]">{errorLabel}</div>}
                      {entry.incident_reference && <div className="mt-1 break-all font-mono text-[11px] text-[#8f6075]">Référence : {entry.incident_reference}</div>}
                    </li>
                  );
                })}
              </ol>
            )}
          </section>
          <p className="text-[11px] leading-4 text-[#8b737e]">Cette fiche est en lecture seule. Aucun mot de passe, hash ou lien de récupération n’est accessible depuis l’administration.</p>
        </div>
      </div>
    </div>
  );
}

export function CrmAccounts() {
  const [accounts, setAccounts] = useState([]);
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState("");
  const [includeAdmins, setIncludeAdmins] = useState(false);
  const flagged = useFlaggedAccounts(accounts); // ZENORIA_FLAGGED_5E_V1
  const [query, setQuery] = useState("");
  const [openAccountId, setOpenAccountId] = useState(null); // ZENORIA_ACCOUNT_SECURITY_READ_V1

  const load = useCallback(async () => {
    setLoading(true);
    setError("");
    const [{ data, error: err }, profilesRes] = await Promise.all([
      supabase.rpc("admin_list_accounts"),
      supabase.from("customer_profiles").select("user_id, first_name, last_name, phone"),
    ]);
    if (err) {
      setError(friendlyError(err));
      setAccounts([]);
    } else {
      const profilesByUserId = new Map((profilesRes.data || []).map((p) => [p.user_id, p]));
      const merged = (data || []).map((a) => ({ ...a, profile: profilesByUserId.get(a.account_id) || null }));
      setAccounts(merged);
    }
    setLoading(false);
  }, []);

  useEffect(() => {
    load();
  }, [load]);

  // Les comptes d'administrateurs ne sont pas des clientes : ils sont masqués par défaut
  const customers = useMemo(() => accounts.filter((a) => !a.is_admin_account), [accounts]);

  const stats = useMemo(() => {
    const monthAgo = Date.now() - 30 * 24 * 3600 * 1000;
    return {
      total: customers.length,
      confirmed: customers.filter((a) => a.confirmed_at).length,
      recent: customers.filter((a) => a.created_at && new Date(a.created_at).getTime() >= monthAgo).length,
      never: customers.filter((a) => !a.last_sign_in_at).length,
    };
  }, [customers]);

  const q = query.trim().toLowerCase();
  const visible = (includeAdmins ? accounts : customers).filter((a) => !q || String(a.email || "").toLowerCase().includes(q));
  const openAccount = accounts.find((account) => account.account_id === openAccountId) || null; // ZENORIA_ACCOUNT_SECURITY_READ_V1

  const cards = [
    { label: "Comptes clients", value: stats.total },
    { label: "Adresses confirmées", value: stats.confirmed },
    { label: "Inscrits ces 30 derniers jours", value: stats.recent },
    { label: "Jamais connectés", value: stats.never },
  ];

  return (
    <>
      <div className="flex justify-between items-center mb-5 gap-3">
        <div>
          <h1 className="font-serif text-2xl">Comptes clients</h1>
          <p className="text-sm text-[#8b737e]">Les personnes inscrites sur le site</p>
        </div>
        <button
          onClick={load}
          disabled={loading}
          className="flex items-center gap-1.5 rounded-full border border-[#d9c5cc] hover:bg-[#f5edf1] px-4 h-10 text-sm disabled:opacity-60"
        >
          <RefreshCw size={15} className={loading ? "animate-spin" : ""} /> Actualiser
        </button>
      </div>

      <div data-testid="crm-notice" className="mb-5 rounded-xl bg-[#faf6f8] border border-[#eee2e5] px-4 py-3 text-[12px] leading-5 text-[#54434c]">
                Les comptes affichent le prénom, le nom et le téléphone quand la cliente les a renseignés.
        Les commandes et les adresses de livraison se consultent dans CRM › Commandes.
      </div>

      {error && (
        <div className="mb-5 rounded-xl bg-red-50 text-red-600 px-4 py-3 text-sm" role="alert">
          {error}
        </div>
      )}

      {/* ZENORIA_FLAGGED_5E_V1 : comptes à surveiller */}
      {customers.some((a) => flagged.has(a.account_id)) && (
        <div data-testid="flagged-banner" role="status" className="mb-5 rounded-xl bg-red-50 border border-red-200 text-red-800 px-4 py-3 text-[13px]">
          {customers.filter((a) => flagged.has(a.account_id)).length} compte{customers.filter((a) => flagged.has(a.account_id)).length > 1 ? "s" : ""} à surveiller : 3 annulations ou plus faites par la cliente sur les 30 derniers jours.
        </div>
      )}
      <div className="grid grid-cols-2 lg:grid-cols-4 gap-3 mb-6">
        {cards.map((c) => (
          <div key={c.label} className="rounded-2xl bg-white border border-[#eee2e5] px-4 py-4">
            <div className="font-serif text-3xl text-[#8f6075]" data-testid="crm-stat">
              {loading ? "…" : c.value}
            </div>
            <div className="text-xs text-[#756a70] mt-1">{c.label}</div>
          </div>
        ))}
      </div>

      <div className="flex flex-wrap items-center gap-x-5 gap-y-2 mb-3">
        <input
          type="search"
          value={query}
          onChange={(e) => setQuery(e.target.value)}
          placeholder="Rechercher une adresse e-mail"
          aria-label="Rechercher une adresse e-mail"
          data-testid="crm-search"
          className="w-full sm:w-72 rounded-full border border-[#eadfe4] bg-white px-4 h-10 text-sm outline-none focus:border-[#8f6075]"
        />
        <label className="flex items-center gap-2 text-sm text-[#54434c]">
          <input type="checkbox" checked={includeAdmins} onChange={(e) => setIncludeAdmins(e.target.checked)} data-testid="crm-include-admins" className="h-4 w-4" />
          Afficher aussi les comptes administrateurs
        </label>
      </div>

      {/* ZENORIA_CRM_MOBILE_WIDTH_FIX_V3 : cartes sur mobile ; tableau complet à partir de 640 px. */}
      <div className="space-y-3 mb-4 sm:hidden" data-testid="crm-mobile-list">
        {!loading && !error && visible.length === 0 && (
          <div className="rounded-2xl border border-[#eee2e5] bg-white px-4 py-6 text-center text-sm text-[#8b737e]">
            {q ? "Aucun compte ne correspond à cette recherche." : "Aucun compte client pour le moment."}
          </div>
        )}
        {visible.map((a) => (
          <article key={a.account_id} className="min-w-0 rounded-2xl border border-[#eee2e5] bg-white p-4" data-testid="crm-mobile-card">
            <div className="flex min-w-0 items-start justify-between gap-3">
              <div className="min-w-0 flex-1">
                <div className="break-all text-sm font-medium text-[#412f3b]">{a.email || "—"}</div>
                <div className="mt-1 flex flex-wrap items-center gap-1.5">
                  <span className={"rounded-full px-2.5 py-0.5 text-[11px] " + (a.confirmed_at ? "bg-emerald-50 text-emerald-700" : "bg-amber-50 text-amber-700")}>{a.confirmed_at ? "Confirmée" : "Non confirmée"}</span>
                  {a.is_admin_account && <span className="rounded-full bg-[#f5edf1] px-2 py-0.5 text-[11px] text-[#8f6075]">Admin</span>}
                  {flagged.get(a.account_id) && <FlaggedBadge count={flagged.get(a.account_id).count} />}
                </div>
              </div>
              <button type="button" onClick={() => setOpenAccountId(a.account_id)} className="shrink-0 rounded-full border border-[#d9c5cc] px-3 py-1.5 text-xs text-[#8f6075]" data-testid="crm-account-open-mobile">Voir</button>
            </div>
            <dl className="mt-3 grid grid-cols-2 gap-x-3 gap-y-2 text-xs">
              <div className="min-w-0"><dt className="text-[#8b737e]">Cliente</dt><dd className="truncate text-[#54434c]">{a.profile && (a.profile.first_name || a.profile.last_name) ? [a.profile.first_name, a.profile.last_name].filter(Boolean).join(" ") : "—"}</dd></div>
              <div className="min-w-0"><dt className="text-[#8b737e]">Téléphone</dt><dd className="truncate text-[#54434c]">{a.profile?.phone || "—"}</dd></div>
              <div className="min-w-0"><dt className="text-[#8b737e]">Inscription</dt><dd className="text-[#54434c]">{formatDateTime(a.created_at)}</dd></div>
              <div className="min-w-0"><dt className="text-[#8b737e]">Dernière connexion</dt><dd className="text-[#54434c]">{a.last_sign_in_at ? formatDateTime(a.last_sign_in_at) : "Jamais"}</dd></div>
            </dl>
          </article>
        ))}
      </div>
      <div className="hidden sm:block bg-white rounded-2xl border border-[#eee2e5] overflow-x-auto mb-4" data-testid="crm-desktop-table-wrap">
        <table className="w-full min-w-[760px] text-sm" data-testid="crm-table">
          <thead>
            <tr className="bg-[#f5edf1] text-left text-[#8b737e]">
              <th className="px-4 py-3 font-medium">E-mail</th>
              <th className="px-4 py-3 font-medium">Nom</th>
              <th className="px-4 py-3 font-medium">Téléphone</th>
              <th className="px-4 py-3 font-medium">Inscrit(e) le</th>
              <th className="px-4 py-3 font-medium">Adresse</th>
              <th className="px-4 py-3 font-medium">Dernière connexion</th>
              <th className="px-4 py-3 font-medium"><span className="sr-only">Actions</span></th>
            </tr>
          </thead>
          <tbody>
            {!loading && !error && visible.length === 0 && (
              <tr>
                <td colSpan={7} className="px-4 py-6 text-center text-[#8b737e]">
                  {q ? "Aucun compte ne correspond à cette recherche." : "Aucun compte client pour le moment."}
                </td>
              </tr>
            )}
            {visible.map((a) => (
              <tr key={a.account_id} className="border-t border-[#eee2e5]" data-testid="crm-row">
                <td className="px-4 py-3">
                  <span className="font-medium whitespace-nowrap">{a.email || "—"}</span>
                  {a.is_admin_account && <span className="ml-2 rounded-full bg-[#f5edf1] text-[#8f6075] px-2 py-0.5 text-[11px]">Admin</span>}
                  {flagged.get(a.account_id) && <FlaggedBadge count={flagged.get(a.account_id).count} />}
                </td>
                <td className="px-4 py-3 whitespace-nowrap text-[#54434c]">
                  {a.profile && (a.profile.first_name || a.profile.last_name)
                    ? [a.profile.first_name, a.profile.last_name].filter(Boolean).join(" ")
                    : "—"}
                </td>
                <td className="px-4 py-3 whitespace-nowrap text-[#54434c]">{a.profile?.phone || "—"}</td>
                <td className="px-4 py-3 whitespace-nowrap text-[#54434c]">{formatDateTime(a.created_at)}</td>
                <td className="px-4 py-3">
                  <span className={`rounded-full px-3 py-1 text-xs whitespace-nowrap ${a.confirmed_at ? "bg-emerald-50 text-emerald-700" : "bg-amber-50 text-amber-700"}`}>
                    {a.confirmed_at ? "Confirmée" : "Non confirmée"}
                  </span>
                </td>
                <td className="px-4 py-3 whitespace-nowrap text-[#54434c]">{a.last_sign_in_at ? formatDateTime(a.last_sign_in_at) : "Jamais"}</td>
                <td className="px-4 py-3 whitespace-nowrap"><button type="button" onClick={() => setOpenAccountId(a.account_id)} className="text-xs text-[#8f6075] underline" data-testid="crm-account-open">Voir le compte</button></td>
              </tr>
            ))}
          </tbody>
        </table>
      </div>

      {openAccount && <AccountDetailPanel account={openAccount} flaggedCount={flagged.get(openAccount.account_id)?.count || 0} onClose={() => setOpenAccountId(null)} />}
      <p className="text-[11px] leading-4 text-[#8b737e]">
                Les adresses e-mail sont des données personnelles : cet écran est réservé à l&apos;administration. Les demandes d&apos;export ou d&apos;effacement
        des données se traitent dans CRM › RGPD. L&apos;historique des connexions et les adresses IP restent dans Technique › Connexions.
      </p>
    </>
  );
}

// ============================================================
// AdminOrders : liste des commandes passees sur le site (orders, order_items).
// ZENORIA_ORDERS_5B5_V1 : commentaire mis à jour (l'écran n'est plus en lecture seule).
// Les commandes par carte sont créées automatiquement par le webhook de paiement Stripe
// (pages/api/webhooks/stripe.js), jamais à la main. Depuis cet écran, l'administration peut :
//  - pour un virement : confirmer l'encaissement, prolonger l'échéance ou annuler (TransferPanel) ;
//  - pour une commande payée : la marquer expédiée ou livrée, et télécharger la facture.
// ============================================================

// ZENORIA_ACCOUNT_STEP13_V1 : ORDER_STATUS_LABELS, formatOrderPrice et formatOrderReference sont désormais
// partagés avec l'espace cliente, voir lib/orderDisplay.js
function orderStatusBadge(status) {
  const info = orderStatusInfo(status);
  return (
    <span className={`rounded-full px-3 py-1 text-xs whitespace-nowrap ${info.className}`}>{info.label}</span>
  );
}

// ZENORIA_ADMIN_TRANSFER_V1 : actions de l'administration sur une commande payee par virement.
// Les trois actions appellent des fonctions SQL atomiques qui verifient elles-memes le droit
// administrateur (is_admin) et le statut : confirmer l'encaissement, prolonger l'echeance, annuler.
// ZENORIA_AUTO_CANCEL_UI_V1 : l'etat passe en rouge pendant la periode d'alerte avant l'annulation automatique (plus de seuil fixe de 5 jours)
const TRANSFER_CANCEL_REASONS = [
  { value: "not_received", label: "Virement non reçu dans les délais" },
  { value: "customer_request", label: "Demande de la cliente" },
  { value: "other", label: "Autre (à préciser)" },
];
// ZENORIA_ORDER_DATES_V1 : parisDay vient de lib/dates.js (jour calendaire de Paris, AAAA-MM-JJ)
function transferErrorMessage(err, kind) {
  const msg = String((err && err.message) || err || "");
  if (/FORBIDDEN/.test(msg)) return "Action réservée aux administratrices.";
  if (/ORDER_NOT_FOUND/.test(msg)) return "Commande introuvable.";
  if (/ORDER_STATE/.test(msg)) return "Cette commande n'est plus en attente de virement. Actualisez la liste.";
  if (/INVALID_DATE/.test(msg)) return "La date de réception doit être comprise entre la date de la commande et aujourd'hui.";
  if (/INVALID_AMOUNT/.test(msg)) return "Montant reçu invalide.";
  if (/INVALID_NOTE/.test(msg)) return "La note est trop longue (500 caractères maximum).";
  if (/INVALID_DAYS/.test(msg)) return "Indiquez un nombre de jours entre 1 et 60.";
  if (/INVALID_REASON/.test(msg)) return "Choisissez un motif.";
  if (/NOTE_REQUIRED/.test(msg)) return kind === "cancel" ? "Pour le motif « Autre », une note est obligatoire." : "Le montant reçu diffère du total : une note est obligatoire.";
  if (/PIECE_CONFLICT/.test(msg)) return "Une pièce unique de cette commande est déjà vendue ou réservée par une autre commande : l'encaissement ne peut pas être confirmé. Remboursez le virement ou contactez la cliente.";
  if (/STOCK_INSUFFICIENT|PIECE_UNAVAILABLE|INCIDENT_OPEN/.test(msg)) return incidentErrorMessage(msg) + " Si le virement est arrivé, utilisez le bloc « Incident d'encaissement » ci-dessous."; // ZENORIA_MP3_5E
  return "Action impossible pour le moment. Réessayez dans un instant.";
}
// ZENORIA_ORDER_DATES_V1 : l'échéance s'apprécie en JOURS CALENDAIRES de Paris (et non en blocs de 24 h).
// Jusqu'à la fin du jour d'échéance la commande est « en attente » ; ensuite chaque jour écoulé compte pour un jour de retard.
function transferDueState(order, now, graceDays) {
  if (!order.transfer_due_at) return null;
  const left = parisDayDiff(parisDay(now), parisDay(order.transfer_due_at)); // jours restants jusqu'au jour d'échéance
  const alert = isAutoCancelAlert(order.transfer_due_at, graceDays, now);
  if (left >= 0) {
    const detail = left === 0 ? "échéance aujourd'hui" : "échéance dans " + left + " jour" + (left > 1 ? "s" : "");
    return alert ? { level: "late", label: "Annulation imminente", detail } : { level: "ok", label: "En attente", detail };
  }
  const late = -left;
  const detail = "échéance dépassée de " + late + " jour" + (late > 1 ? "s" : "");
  return alert ? { level: "late", label: "En retard", detail } : { level: "over", label: "Échéance dépassée", detail };
}
function TransferPanel({ order, history, onDone, graceDays }) {
  const [mode, setMode] = useState(null); // null | "confirm" | "extend" | "cancel"
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState("");
  const [amount, setAmount] = useState("");
  const [received, setReceived] = useState("");
  const [note, setNote] = useState("");
  const [days, setDays] = useState("3");
  const [reason, setReason] = useState("not_received");

  useEffect(() => {
    if (mode !== "extend") return undefined;
    let alive = true;
    supabase.from("site_settings").select("value").eq("key", BANK_TRANSFER_KEY).maybeSingle().then((res) => {
      if (alive && res && !res.error && res.data) setDays(String(parseBankTransfer(res.data.value).delay_days));
    });
    return () => { alive = false; };
  }, [mode]);
  // ZENORIA_ORDER_JOURNAL_V1 : le message d'erreur disparait des qu'on change de formulaire (Retour inclus) ou de saisie
  useEffect(() => {
    setError("");
  }, [mode, amount, received, note, days, reason]);
  if (order.payment_method !== "transfer") return null;
  if (order.status === "cancelled" && order.cancelled_at) {
    // ZENORIA_ORDER_JOURNAL_V1 : le motif est lu dans la derniere ligne d'annulation du journal de la commande
    const cancelEntry = [...(history || [])].reverse().find((h) => h.status === "cancelled" && h.note);
    const cancelReason = cancelEntry ? String(cancelEntry.note).replace(/^Annulée par l.administration\s*:\s*/i, "Motif : ").replace(/^Annulée par la cliente depuis Mes commandes\.\s*/i, "").replace(/^Annulée automatiquement\s*:\s*/i, "Motif : ") : "";
    return (
      <div data-testid="transfer-cancelled-note" className="mb-4 rounded-xl bg-white border border-[#eee2e5] px-4 py-3 text-[13px] text-[#54434c]">
        <span className="font-medium text-[#412f3b]">Commande annulée</span> le {formatDateTime(order.cancelled_at)}{" "}
        {order.cancelled_by === "customer" ? "par la cliente" : order.cancelled_by === "admin" ? "par l'administration" : order.cancelled_by === "system" ? "automatiquement (virement non reçu)" : ""}.
        {cancelReason && (
          <span data-testid="transfer-cancel-reason" className="block text-[12px] text-[#54434c] mt-1">{cancelReason}</span>
        )}
      </div>
    );
  }
  if (order.status !== "pending_transfer") return null;

    const state = transferDueState(order, Date.now(), graceDays);
  const cancelAt = autoCancelAt(order.transfer_due_at, graceDays);
  const badgeClass = state && state.level === "late" ? "bg-red-50 text-red-700" : state && state.level === "over" ? "bg-amber-50 text-amber-700" : "bg-[#f5edf1] text-[#8f6075]";

  const open = (m) => {
    setError("");
    setNote("");
    if (m === "confirm") {
      setAmount(String(order.total).replace(".", ","));
      setReceived(parisDay(new Date()));
    }
    if (m === "cancel") setReason("not_received");
    setMode(m);
  };

  const run = async (kind) => {
    setError("");
    let call;
    let okMessage;
    if (kind === "confirm") {
      const amountNum = Number(String(amount).replace(/\s+/g, "").replace(",", "."));
      if (!Number.isFinite(amountNum) || amountNum <= 0) { setError("Saisissez le montant reçu."); return; }
      if (!received) { setError("Indiquez la date de réception du virement."); return; }
      if (Math.abs(amountNum - Number(order.total)) >= 0.01 && !note.trim()) { setError(transferErrorMessage("NOTE_REQUIRED", "confirm")); return; }
      call = () => supabase.rpc("admin_confirm_transfer", { p_order_id: order.id, p_amount: amountNum, p_received_on: received, p_note: note.trim() || null });
      okMessage = "Encaissement confirmé : la commande est payée et la facture est créée.";
    } else if (kind === "extend") {
      const n = Number(days);
      if (!Number.isInteger(n) || n < 1 || n > 60) { setError(transferErrorMessage("INVALID_DAYS", "extend")); return; }
      call = () => supabase.rpc("admin_extend_transfer", { p_order_id: order.id, p_days: n, p_note: note.trim() || null }); // ZENORIA_STEP3B_V1 : note facultative, visible par la cliente
      okMessage = "Échéance prolongée de " + n + " jour" + (n > 1 ? "s" : "") + ".";
    } else {
      if (reason === "other" && !note.trim()) { setError(transferErrorMessage("NOTE_REQUIRED", "cancel")); return; }
      call = () => supabase.rpc("admin_cancel_transfer_order", { p_order_id: order.id, p_reason: reason, p_note: note.trim() || null });
      okMessage = "Commande annulée : les pièces sont de nouveau en vente.";
    }
    setBusy(true);
    try {
      const res = await call();
      if (res && res.error) throw res.error;
      setBusy(false);
      setMode(null);
      onDone(okMessage);
    } catch (e) {
      setBusy(false);
      setError(transferErrorMessage(e, kind));
    }
  };

  const gap = mode === "confirm" && Math.abs(Number(String(amount).replace(/\s+/g, "").replace(",", ".")) - Number(order.total)) >= 0.01;
  const field = "rounded-full border border-[#eadfe4] bg-white px-3 h-9 text-[13px] outline-none focus:border-[#8f6075]";
  const primary = "rounded-full bg-[#8f6075] hover:bg-[#71485b] text-white text-xs font-medium px-4 h-9 transition disabled:opacity-50 disabled:cursor-not-allowed";
  const secondary = "rounded-full border border-[#8f6075] text-[#8f6075] hover:bg-[#f5edf1] text-xs font-medium px-4 h-9 transition disabled:opacity-50 disabled:cursor-not-allowed";

  return (
    <div data-testid="transfer-panel" className="mb-4 rounded-xl bg-white border border-[#eee2e5] px-4 py-3.5">
      <div className="flex flex-wrap items-center gap-2 mb-2">
        <div className="text-xs font-medium text-[#8b737e]">Paiement par virement</div>
        {state && <span data-testid="transfer-state" data-level={state.level} className={"rounded-full px-2.5 py-0.5 text-[11px] " + badgeClass}>{state.label}</span>}
      </div>
      <p className="text-[13px] text-[#54434c] leading-5 mb-3">
        Référence à indiquer : <strong>{formatOrderReference(order)}</strong> · Montant attendu : <strong>{formatOrderPrice(order.total)}</strong>
        {order.transfer_due_at && (
          <>
                        <br />Échéance : {formatDateOnly(order.transfer_due_at)}{state ? " (" + state.detail + ")" : ""}
            {cancelAt && (
              <span data-testid="transfer-auto-cancel" className={"block mt-0.5 " + (state && state.level === "late" ? "text-[#b42318] font-semibold" : "text-[#8b737e]")}>Annulation automatique le {formatAutoCancel(cancelAt)} si aucun virement n&apos;est reçu</span>
            )}
          </>
        )}
      </p>
      {mode === null && (
        <div className="flex flex-wrap gap-2">
          <button type="button" onClick={() => open("confirm")} data-testid="transfer-confirm-open" className={primary}>Confirmer l&apos;encaissement</button>
          <button type="button" onClick={() => open("extend")} data-testid="transfer-extend-open" className={secondary}>Prolonger</button>
          <button type="button" onClick={() => open("cancel")} data-testid="transfer-cancel-open" className="rounded-full border border-red-300 text-red-700 hover:bg-red-50 text-xs font-medium px-4 h-9 transition">Annuler la commande</button>
        </div>
      )}
      {mode === "confirm" && (
        <div data-testid="transfer-confirm-form" className="rounded-xl bg-[#faf6f8] border border-[#eee2e5] px-3 py-3 space-y-2.5">
          <div className="text-[13px] font-medium text-[#412f3b]">Confirmer l&apos;encaissement</div>
          <div className="flex flex-wrap gap-2">
            <label className="text-[12px] text-[#54434c]">Montant reçu (€)<br /><input value={amount} onChange={(e) => setAmount(e.target.value)} inputMode="decimal" data-testid="transfer-amount" className={field + " w-32"} /></label>
            <label className="text-[12px] text-[#54434c]">Date de réception<br /><input type="date" value={received} min={parisDay(order.created_at)} max={parisDay(new Date())} onChange={(e) => setReceived(e.target.value)} data-testid="transfer-received" className={field} /></label>
          </div>
          <label className="block text-[12px] text-[#54434c]">{gap ? "Note visible par la cliente (obligatoire : le montant diffère du total)" : "Note visible par la cliente (facultative)"}<br /><input value={note} onChange={(e) => setNote(e.target.value)} maxLength={500} data-testid="transfer-note" className={field + " w-full"} /></label>
          <p className="text-[11px] text-[#8b737e]">La commande passe en « Payée », la pièce est vendue et la facture est créée. Cette action ne peut pas être annulée.</p>
          <div className="flex flex-wrap gap-2">
            <button type="button" disabled={busy} onClick={() => run("confirm")} data-testid="transfer-confirm-submit" className={primary}>{busy ? "Enregistrement…" : "Confirmer"}</button>
            <button type="button" disabled={busy} onClick={() => setMode(null)} className={secondary}>Retour</button>
          </div>
        </div>
      )}
      {mode === "extend" && (
        <div data-testid="transfer-extend-form" className="rounded-xl bg-[#faf6f8] border border-[#eee2e5] px-3 py-3 space-y-2.5">
          <div className="text-[13px] font-medium text-[#412f3b]">Prolonger l&apos;échéance</div>
          <label className="text-[12px] text-[#54434c]">Nombre de jours (1 à 60)<br /><input type="number" min={1} max={60} value={days} onChange={(e) => setDays(e.target.value)} data-testid="transfer-days" className={field + " w-28"} /></label>
          <label className="block text-[12px] text-[#54434c]">Note pour la cliente (facultative)<br /><input value={note} onChange={(e) => setNote(e.target.value)} maxLength={500} data-testid="transfer-extend-note" className={field + " w-full"} /></label>
          <p className="text-[11px] text-[#8b737e]">Cette note sera visible par la cliente.</p>
          <p className="text-[11px] text-[#8b737e]">Le délai repart de l&apos;échéance actuelle, ou d&apos;aujourd&apos;hui si elle est dépassée.</p>
          <div className="flex flex-wrap gap-2">
            <button type="button" disabled={busy} onClick={() => run("extend")} data-testid="transfer-extend-submit" className={primary}>{busy ? "Enregistrement…" : "Prolonger"}</button>
            <button type="button" disabled={busy} onClick={() => setMode(null)} className={secondary}>Retour</button>
          </div>
        </div>
      )}
      {error && mode !== "cancel" && <div role="alert" data-testid="transfer-error" className="mt-2 rounded-xl bg-red-50 text-red-600 px-3 py-2 text-xs">{error}</div>}
      {mode === "cancel" && (
        <div className="fixed inset-0 z-[60] grid place-items-center bg-black/40 px-4" role="dialog" aria-modal="true" aria-labelledby="transfer-cancel-title" data-testid="transfer-cancel-dialog">
          <div className="w-full max-w-md rounded-2xl bg-[#fbf8f4] p-6 shadow-2xl">
            <h3 id="transfer-cancel-title" className="font-serif text-xl text-[#412f3b]">Annuler cette commande ?</h3>
            <p className="mt-1 text-[13px] text-[#54434c]">{formatOrderReference(order)} · {formatOrderPrice(order.total)}</p>
            <div className="mt-4 space-y-2">
              {TRANSFER_CANCEL_REASONS.map((r) => (
                <label key={r.value} className="flex items-center gap-2 text-[13px] text-[#54434c]">
                  <input type="radio" name={"transfer-cancel-reason-" + order.id} value={r.value} checked={reason === r.value} onChange={() => setReason(r.value)} data-testid={"transfer-reason-" + r.value} className="h-4 w-4 accent-[#8f6075]" />
                  {r.label}
                </label>
              ))}
            </div>
            <label className="mt-3 block text-[12px] text-[#54434c]">{reason === "other" ? "Note visible par la cliente (obligatoire)" : "Note visible par la cliente (facultative)"}<br /><textarea value={note} onChange={(e) => setNote(e.target.value)} maxLength={500} rows={3} data-testid="transfer-cancel-note" className="mt-1 w-full rounded-xl border border-[#eadfe4] bg-white px-3 py-2 text-[13px] outline-none focus:border-[#8f6075]" /></label>
            <p className="mt-3 rounded-lg bg-amber-50 text-amber-800 text-[12px] px-3 py-2">Les pièces sont remises en vente tout de suite. Si le virement est arrivé, confirmez l&apos;encaissement au lieu d&apos;annuler. Cette action ne peut pas être annulée.</p>
            {error && <div role="alert" className="mt-3 rounded-xl bg-red-50 text-red-600 px-3 py-2 text-xs">{error}</div>}
            <div className="mt-4 flex flex-wrap gap-2">
              <button type="button" disabled={busy} onClick={() => run("cancel")} data-testid="transfer-cancel-submit" className="rounded-full bg-red-600 hover:bg-red-700 text-white text-xs font-medium px-4 h-10 transition disabled:opacity-50">{busy ? "Annulation…" : "Annuler la commande"}</button>
              <button type="button" disabled={busy} onClick={() => setMode(null)} data-testid="transfer-cancel-back" className="rounded-full border border-[#d9c5cc] text-[#54434c] hover:bg-[#f5edf1] text-xs font-medium px-4 h-10 transition">Retour</button>
            </div>
          </div>
        </div>
      )}
    </div>
  );
}

// ZENORIA_ADMIN_REFUND_V1 : enregistrer un remboursement DEJA EFFECTUE (dans Stripe ou par virement).
// Appelle admin_refund_order (controles is_admin, statut, date, montant, motif) ; aucun appel a Stripe.
// Remboursement total uniquement. La remise en vente de la piece se fait ensuite depuis la fiche du bijou.
// ZENORIA_MP3_5C_PART2 : remise en vente depuis CRM > Commandes (individuelle ou globale).
// Lecture : admin_relist_status ; action : admin_relist_items. Aucune remise en vente automatique.
// Le bloc reste affiche tant qu'il reste des exemplaires a remettre en vente (decision Q-MP3-11).
// ZENORIA_MP3_5E : incident d'encaissement (virement recu qui ne peut pas etre encaisse normalement).
// Ouverture : admin_open_payment_incident ; resolution : admin_resolve_incident_refund ou admin_resolve_incident_confirm.
// Tant qu'un incident est ouvert, la base bloque annulations et confirmation normale (garde-fou MP3-5d).
function IncidentPanel({ order, incident, onDone }) {
  const [mode, setMode] = useState(null); // null | "open" | "refund" | "confirm"
  const [reason, setReason] = useState("");
  const [amount, setAmount] = useState("");
  const [received, setReceived] = useState("");
  const [note, setNote] = useState("");
  const [refundDate, setRefundDate] = useState("");
  const [refundReason, setRefundReason] = useState("");
  const [checked, setChecked] = useState(false);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState("");
  const busyRef = useRef(false);
  useEffect(() => { setError(""); }, [mode, reason, amount, received, note, refundDate, refundReason, checked]);
  if (order.payment_method !== "transfer") return null;
  const reasons = reasonsFor(order);
  if (!incident && !canOpenIncident(order, incident)) return null;
  const today = parisDay(new Date());
  const minDay = parisDay(order.created_at);
  const open = (m) => {
    setChecked(false);
    if (m === "open") { setReason(reasons[0] || ""); setAmount(String(order.total).replace(".", ",")); setReceived(today); setNote(""); }
    if (m === "refund") { setRefundDate(today); setRefundReason(""); }
    setMode(m);
  };
  const run = async (call, okMessage) => {
    if (busyRef.current) return;
    busyRef.current = true;
    setBusy(true);
    try {
      const res = await call();
      if (res && res.error) throw res.error;
      setMode(null);
      onDone(okMessage);
    } catch (e) {
      setError(incidentErrorMessage(e));
    } finally {
      busyRef.current = false;
      setBusy(false);
    }
  };
  const submitOpen = () => {
    const parsed = parseIncidentAmount(amount);
    const invalid = validateIncidentForm({ order, amount: parsed, receivedOn: received, minDay, today, reason, note });
    if (invalid) { setError(invalid); return; }
    run(() => supabase.rpc("admin_open_payment_incident", { p_order_id: order.id, p_amount: parsed, p_received_on: received, p_reason: reason, p_note: note.trim() || null }),
      "Incident enregistré : le virement reçu est conservé. Aucune facture n'est créée tant que l'incident n'est pas résolu.");
  };
  const submitRefund = () => {
    const invalid = validateIncidentRefund({ date: refundDate, minDay: incident.received_on, today, reason: refundReason, confirmed: checked });
    if (invalid) { setError(invalid); return; }
    run(() => supabase.rpc("admin_resolve_incident_refund", { p_incident_id: incident.id, p_date: refundDate, p_reason: refundReason.trim() }),
      "Incident résolu : le remboursement du virement est enregistré.");
  };
  const submitConfirm = () => {
    if (!checked) { setError("Confirmez d'abord la vérification de la disponibilité des bijoux."); return; }
    run(() => supabase.rpc("admin_resolve_incident_confirm", { p_incident_id: incident.id }),
      order.status === "cancelled" ? "Commande réactivée et encaissement confirmé : la facture est créée." : "Encaissement confirmé : la facture est créée.");
  };
  const field = "rounded-full border border-[#eadfe4] bg-white px-3 h-9 text-[13px] outline-none focus:border-[#8f6075]";
  const primary = "rounded-full bg-[#8f6075] hover:bg-[#71485b] text-white text-xs font-medium px-4 h-9 transition disabled:opacity-50 disabled:cursor-not-allowed";
  const secondary = "rounded-full border border-[#8f6075] text-[#8f6075] hover:bg-[#f5edf1] text-xs font-medium px-4 h-9 transition disabled:opacity-50 disabled:cursor-not-allowed";
  const danger = "rounded-full border border-red-300 text-red-700 hover:bg-red-50 text-xs font-medium px-4 h-9 transition disabled:opacity-50 disabled:cursor-not-allowed";
  const back = <button type="button" disabled={busy} onClick={() => setMode(null)} className={secondary}>Retour</button>;
  return (
    <div data-testid="incident-panel" className={"mb-4 rounded-xl border px-4 py-3.5 " + (incident ? "bg-red-50/40 border-red-200" : "bg-white border-[#eee2e5]")}>
      <div className="flex flex-wrap items-center gap-2 mb-2">
        <div className="text-xs font-medium text-[#8b737e]">Incident d&apos;encaissement</div>
        {incident && <span data-testid="incident-open-badge" className="rounded-full bg-red-600 text-white px-2.5 py-0.5 text-[11px]">Incident ouvert</span>}
      </div>
      {!incident && mode === null && (
        <>
          <p className="text-[12px] text-[#54434c] mb-2">Un virement est arrivé mais la commande ne peut pas être encaissée normalement ({order.status === "cancelled" ? "commande annulée" : "stock ou pièce indisponible"}) ? Enregistrez-le ici : il ne sera jamais perdu.</p>
          <button type="button" onClick={() => open("open")} data-testid="incident-open-start" className={danger}>Enregistrer un virement reçu</button>
        </>
      )}
      {!incident && mode === "open" && (
        <div data-testid="incident-open-form" className="rounded-xl bg-[#faf6f8] border border-[#eee2e5] px-3 py-3 space-y-2.5">
          <label className="block text-[12px] text-[#54434c]">Motif<br />
            <select value={reason} onChange={(e) => setReason(e.target.value)} data-testid="incident-reason" className={field}>
              {reasons.map((r) => <option key={r} value={r}>{INCIDENT_REASONS[r]}</option>)}
            </select>
          </label>
          <div className="flex flex-wrap gap-2">
            <label className="text-[12px] text-[#54434c]">Montant reçu (€)<br /><input value={amount} onChange={(e) => setAmount(e.target.value)} inputMode="decimal" data-testid="incident-amount" className={field + " w-32"} /></label>
            <label className="text-[12px] text-[#54434c]">Date de réception<br /><input type="date" value={received} min={minDay} max={today} onChange={(e) => setReceived(e.target.value)} data-testid="incident-received" className={field} /></label>
          </div>
          <label className="block text-[12px] text-[#54434c]">{reason === "other" ? "Note interne (obligatoire)" : "Note interne (facultative)"}<br /><input value={note} onChange={(e) => setNote(e.target.value)} maxLength={500} data-testid="incident-note" className={field + " w-full"} /></label>
          <p className="text-[11px] text-[#8b737e]">Aucune facture n&apos;est créée. Tant que l&apos;incident est ouvert, la commande ne peut être ni annulée ni encaissée autrement.</p>
          <div className="flex flex-wrap gap-2"><button type="button" disabled={busy} onClick={submitOpen} data-testid="incident-open-submit" className={primary}>{busy ? "Enregistrement…" : "Enregistrer l'incident"}</button>{back}</div>
        </div>
      )}
      {incident && (
        <>
          <p data-testid="incident-details" className="text-[13px] text-[#54434c] leading-5 mb-2">
            Virement de <strong>{formatOrderPrice(incident.amount)}</strong> reçu le {formatParisDay(incident.received_on)} · {INCIDENT_REASONS[incident.reason] || incident.reason}
            {incident.note && <span className="block text-[12px]">Note : {incident.note}</span>}
            {incident.created_by && <span className="block text-[11px] text-[#8b737e]">Enregistré par {incident.created_by} le {formatDateTime(incident.created_at)}</span>}
          </p>
          {mode === null && (
            <div className="flex flex-wrap gap-2">
              <button type="button" onClick={() => open("confirm")} data-testid="incident-confirm-start" className={primary}>{order.status === "cancelled" ? "Réactiver et encaisser" : "Encaisser"}</button>
              <button type="button" onClick={() => open("refund")} data-testid="incident-refund-start" className={danger}>Rembourser le virement</button>
            </div>
          )}
          {mode === "confirm" && (
            <div data-testid="incident-confirm-form" className="rounded-xl bg-[#faf6f8] border border-[#eee2e5] px-3 py-3 space-y-2.5">
              <p className="text-[12px] text-[#54434c]">{order.status === "cancelled" ? "La commande sera réactivée avec une nouvelle réservation, puis encaissée avec le montant reçu. Si un bijou n'est plus disponible, rien n'est modifié : remboursez alors le virement." : "La commande sera encaissée avec le montant reçu, après vérification du stock. Si un bijou manque encore, rien n'est modifié."}</p>
              <label className="flex items-start gap-2 text-[12px] text-[#54434c]"><input type="checkbox" checked={checked} onChange={(e) => setChecked(e.target.checked)} data-testid="incident-confirm-checked" className="mt-0.5 h-4 w-4 accent-[#8f6075]" /> Je confirme avoir vérifié que les bijoux de cette commande sont disponibles.</label>
              <div className="flex flex-wrap gap-2"><button type="button" disabled={busy || !checked} onClick={submitConfirm} data-testid="incident-confirm-submit" className={primary}>{busy ? "Enregistrement…" : "Confirmer l'encaissement"}</button>{back}</div>
            </div>
          )}
          {mode === "refund" && (
            <div data-testid="incident-refund-form" className="rounded-xl bg-[#faf6f8] border border-[#eee2e5] px-3 py-3 space-y-2.5">
              <p className="rounded-lg bg-amber-50 text-amber-800 text-[12px] px-3 py-2">Le virement doit déjà avoir été remboursé depuis votre banque. Cette action ne rembourse rien automatiquement.</p>
              <label className="text-[12px] text-[#54434c]">Date du remboursement<br /><input type="date" value={refundDate} min={incident.received_on} max={today} onChange={(e) => setRefundDate(e.target.value)} data-testid="incident-refund-date" className={field} /></label>
              <label className="block text-[12px] text-[#54434c]">Motif (obligatoire)<br /><textarea value={refundReason} onChange={(e) => setRefundReason(e.target.value)} maxLength={500} rows={2} data-testid="incident-refund-reason" className="mt-1 w-full rounded-xl border border-[#eadfe4] bg-white px-3 py-2 text-[13px] outline-none focus:border-[#8f6075]" /></label>
              <label className="flex items-start gap-2 text-[12px] text-[#54434c]"><input type="checkbox" checked={checked} onChange={(e) => setChecked(e.target.checked)} data-testid="incident-refund-checked" className="mt-0.5 h-4 w-4 accent-[#8f6075]" /> Je confirme que le virement a déjà été remboursé.</label>
              <div className="flex flex-wrap gap-2"><button type="button" disabled={busy || !checked} onClick={submitRefund} data-testid="incident-refund-submit" className={danger}>{busy ? "Enregistrement…" : "Enregistrer le remboursement"}</button>{back}</div>
            </div>
          )}
        </>
      )}
      {error && <div role="alert" data-testid="incident-error" className="mt-2 rounded-xl bg-red-50 text-red-600 px-3 py-2 text-xs">{error}</div>}
    </div>
  );
}
function RelistPanel({ order, items, onDone }) {
  const [status, setStatus] = useState(null);
  const [loadError, setLoadError] = useState("");
  const [qty, setQty] = useState({});
  const [checked, setChecked] = useState(false);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState("");
  const busyRef = useRef(false);
  const refunded = order.status === "refunded";
  const reload = useCallback(async () => {
    setLoadError("");
    const res = await supabase.rpc("admin_relist_status", { p_order_id: order.id });
    if (res.error) { setStatus(null); setLoadError(relistErrorMessage(res.error)); return; }
    setStatus(res.data || null);
  }, [order.id]);
  useEffect(() => { if (refunded) reload(); }, [refunded, reload]);
  if (!refunded) return null;
  const lines = relistableLines(status);
  const nameOf = (pid) => ((items || []).find((it) => Number(it.product_id) === Number(pid)) || {}).product_name || "Bijou #" + pid;
  const run = async (selection) => {
    if (busyRef.current) return;
    setError("");
    if (!checked) { setError("Confirmez d'abord le contrôle physique des bijoux."); return; }
    let items = null;
    if (selection) {
      const built = buildRelistItems(status, selection);
      if (!built.ok) { setError(relistErrorMessage(built.code)); return; }
      items = built.items;
    }
    busyRef.current = true;
    setBusy(true);
    try {
      const res = await supabase.rpc("admin_relist_items", { p_order_id: order.id, p_items: items, p_note: null });
      if (res.error) throw res.error;
      const r = res.data || {};
      setChecked(false);
      setQty({});
      await reload();
      onDone("Remise en vente enregistrée : " + (r.pieces_relisted || 0) + " pièce(s) unique(s), " + (r.stock_qty_relisted || 0) + " exemplaire(s).");
    } catch (e) {
      setError(relistErrorMessage(e));
      await reload();
    } finally {
      busyRef.current = false;
      setBusy(false);
    }
  };
  const primary = "rounded-full bg-[#8f6075] hover:bg-[#71485b] text-white text-xs font-medium px-4 h-9 transition disabled:opacity-50 disabled:cursor-not-allowed";
  return (
    <div data-testid="relist-panel" className="mb-4 rounded-xl bg-white border border-[#eee2e5] px-4 py-3.5">
      <div className="flex flex-wrap items-center gap-2 mb-2">
        <div className="text-xs font-medium text-[#8b737e]">Remise en vente</div>
        {lines.length > 0 && <span data-testid="relist-pending-badge" className="rounded-full bg-[#8f6075] text-white px-2.5 py-0.5 text-[11px]">À remettre en vente</span>}
      </div>
      {loadError && <div role="alert" className="rounded-xl bg-red-50 text-red-600 px-3 py-2 text-xs">{loadError} <button type="button" onClick={reload} className="underline">Réessayer</button></div>}
      {!loadError && status === null && <p className="text-[12px] text-[#8b737e]">Chargement…</p>}
      {!loadError && status !== null && lines.length === 0 && <p data-testid="relist-none" className="text-[12px] text-[#8b737e]">Tous les bijoux de cette commande ont été remis en vente.</p>}
      {lines.length > 0 && (
        <>
          <ul className="space-y-2 mb-3">
            {lines.map((l) => {
              const v = qty[l.product_id] ?? String(l.remaining);
              return (
                <li key={l.product_id} data-testid="relist-line" className="flex flex-wrap items-center gap-2 text-[13px] text-[#54434c]">
                  <span className="min-w-0 flex-1">{nameOf(l.product_id)}{l.is_unique ? " (pièce unique)" : ""} · acheté(s) {l.purchased}, remis {l.relisted}, <b>restant(s) {l.remaining}</b></span>
                  {!l.is_unique && <input type="number" min={1} max={l.remaining} step={1} value={v} onChange={(e) => setQty((q) => ({ ...q, [l.product_id]: e.target.value }))} aria-label={"Quantité à remettre en vente : " + nameOf(l.product_id)} data-testid="relist-qty" className="w-20 rounded-full border border-[#eadfe4] bg-white px-3 h-8 text-[13px]" />}
                  <button type="button" disabled={busy || !checked} onClick={() => run([{ product_id: l.product_id, qty: l.is_unique ? 1 : Number(v) }])} data-testid="relist-line-submit" className={primary}>Remettre en vente</button>
                </li>
              );
            })}
          </ul>
          <label className="flex items-start gap-2 text-[12px] text-[#54434c] mb-2"><input type="checkbox" checked={checked} onChange={(e) => setChecked(e.target.checked)} data-testid="relist-checked" className="mt-0.5 h-4 w-4 accent-[#8f6075]" /> Je confirme avoir contrôlé physiquement les bijoux concernés et qu&apos;ils peuvent être remis en vente.</label>
          <button type="button" disabled={busy || !checked} onClick={() => run(null)} data-testid="relist-all" className={primary}>{busy ? "Enregistrement…" : "Tout remettre en vente"}</button>
          {error && <div role="alert" data-testid="relist-error" className="mt-2 rounded-xl bg-red-50 text-red-600 px-3 py-2 text-xs">{error}</div>}
        </>
      )}
    </div>
  );
}
function RefundPanel({ order, onDone }) {
  const [open, setOpen] = useState(false);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState("");
  const [date, setDate] = useState("");
  const [reason, setReason] = useState("");
  const [bankConfirmed, setBankConfirmed] = useState(false); // ZENORIA_MP3_5B
  useEffect(() => {
    setError("");
  }, [open, date, reason]);
  if (order.status === "refunded") {
    return (
      <div data-testid="refund-done-note" className="mb-4 rounded-xl bg-white border border-[#eee2e5] px-4 py-3 text-[13px] text-[#54434c]">
        <span className="font-medium text-[#412f3b]">Commande remboursée</span>
        {order.refunded_amount != null && <> : {formatOrderPrice(order.refunded_amount)}</>}
        {order.refunded_at && <> le {formatDateOnly(order.refunded_at)}</>}.
        {order.refund_reason && <span className="block text-[12px] mt-1">Motif : {order.refund_reason}</span>}
        <span className="block text-[11px] text-[#8b737e] mt-1">Remise en vente : bloc ci-dessous, ou fiche du bijou dans Produits.</span>
      </div>
    );
  }
  if (!isRefundable(order)) return null;
  const minDay = parisDay(refundMinInstant(order)); // ZENORIA_MP3_5B : a partir de l'encaissement
  const refundAmount = refundableAmount(order); // ZENORIA_MP3_5B : montant reellement encaisse
  const today = parisDay(new Date());
  const start = () => {
    setDate(today);
    setReason("");
    setBankConfirmed(false);
    setError("");
    setOpen(true);
  };
  const submit = async () => {
    const invalid = validateRefundForm({ date, minDay, today, reason }) || validateFullRefund({ amount: refundAmount, confirmed: bankConfirmed }); // ZENORIA_MP3_5B
    if (invalid) { setError(invalid); return; }
    setBusy(true);
    try {
      const res = await supabase.rpc("admin_refund_order", { p_order_id: order.id, p_amount: refundAmount, p_date: date, p_reason: reason.trim() });
      if (res && res.error) throw res.error;
      setBusy(false);
      setOpen(false);
      onDone("Remboursement enregistré : la commande est marquée « Remboursée ». Vous pouvez remettre la pièce en vente depuis sa fiche.");
    } catch (e) {
      setBusy(false);
      setError(refundErrorMessage(e));
    }
  };
  const field = "rounded-full border border-[#eadfe4] bg-white px-3 h-9 text-[13px] outline-none focus:border-[#8f6075]";
  const secondary = "rounded-full border border-[#8f6075] text-[#8f6075] hover:bg-[#f5edf1] text-xs font-medium px-4 h-9 transition disabled:opacity-50 disabled:cursor-not-allowed";
  return (
    <div data-testid="refund-panel" className="mb-4 rounded-xl bg-white border border-[#eee2e5] px-4 py-3.5">
      <div className="text-xs font-medium text-[#8b737e] mb-2">Remboursement</div>
      {!open ? (
        <button type="button" onClick={start} data-testid="refund-open" className="rounded-full border border-red-300 text-red-700 hover:bg-red-50 text-xs font-medium px-4 h-9 transition">Enregistrer un remboursement</button>
      ) : (
        <div data-testid="refund-form" className="rounded-xl bg-[#faf6f8] border border-[#eee2e5] px-3 py-3 space-y-2.5">
          <p className="rounded-lg bg-amber-50 text-amber-800 text-[12px] px-3 py-2">Le remboursement doit déjà avoir été effectué dans Stripe ou par virement. Cette action ne rembourse rien automatiquement.</p>
          <p className="text-[13px] text-[#54434c]">Montant intégral remboursé (montant encaissé) : <strong data-testid="refund-amount">{refundAmount === null ? "indisponible" : formatOrderPrice(refundAmount)}</strong></p>
            {refundAmount === null && <p role="alert" data-testid="refund-amount-unknown" className="rounded-lg bg-red-50 text-red-700 text-[12px] px-3 py-2">Montant encaissé inconnu : vérifiez l&apos;encaissement avant d&apos;enregistrer un remboursement.</p>}
            <label className="flex items-start gap-2 text-[12px] text-[#54434c]"><input type="checkbox" checked={bankConfirmed} onChange={(e) => setBankConfirmed(e.target.checked)} data-testid="refund-bank-confirmed" className="mt-0.5 h-4 w-4 accent-[#8f6075]" /> Je confirme que le remboursement bancaire a déjà été effectué.</label>
          <label className="text-[12px] text-[#54434c]">Date du remboursement<br /><input type="date" value={date} min={minDay} max={today} onChange={(e) => setDate(e.target.value)} data-testid="refund-date" className={field} /></label>
          <label className="block text-[12px] text-[#54434c]">Motif (obligatoire, non visible par la cliente)<br /><textarea value={reason} onChange={(e) => setReason(e.target.value)} maxLength={500} rows={2} data-testid="refund-reason" className="mt-1 w-full rounded-xl border border-[#eadfe4] bg-white px-3 py-2 text-[13px] outline-none focus:border-[#8f6075]" /></label>
          <p className="text-[11px] text-[#8b737e]">La commande passe en « Remboursée ». Cette action ne peut pas être annulée.</p>
          {error && <div role="alert" data-testid="refund-error" className="rounded-xl bg-red-50 text-red-600 px-3 py-2 text-xs">{error}</div>}
          <div className="flex flex-wrap gap-2">
            <button type="button" disabled={busy || refundAmount === null || !bankConfirmed} onClick={submit} data-testid="refund-submit" className="rounded-full bg-red-600 hover:bg-red-700 text-white text-xs font-medium px-4 h-9 transition disabled:opacity-50">{busy ? "Enregistrement…" : "Confirmer le remboursement"}</button>
            <button type="button" disabled={busy} onClick={() => setOpen(false)} data-testid="refund-back" className={secondary}>Retour</button>
          </div>
        </div>
      )}
    </div>
  );
}
// Petite vignette d'un article de commande : reprend la meme logique que
// CartThumb (pages/index.js) -- photo si disponible, degrade couleur/pierre
// sinon, cadre neutre si le produit a ete supprime depuis (product_id est
// alors NULL, product_name reste le seul renseignement disponible).
function OrderItemThumb({ product }) {
  const [imgError, setImgError] = useState(false);
  if (!product) {
    return <div className="h-8 w-8 shrink-0 rounded-lg bg-[#f5edf1]" />;
  }
  const src = product.photos && product.photos[0] ? getMediaUrl(product.photos[0], product.slug) : null;
  if (src && !imgError) {
    return (
      <div className="h-8 w-8 shrink-0 rounded-lg overflow-hidden bg-[#f5edf1]">
        {/* eslint-disable-next-line @next/next/no-img-element */}
        <img src={src} alt="" onError={() => setImgError(true)} className="w-full h-full object-cover object-center" />
      </div>
    );
  }
  return (
    <div className={`h-8 w-8 shrink-0 rounded-lg bg-gradient-to-br ${product.color || "from-[#eadfe4] to-[#f5edf1]"} grid place-items-center text-xs`}>
      {product.stone || ""}
    </div>
  );
}

// ZENORIA_ORDER_JOURNAL_V1 : historique complet d'une commande (order_status_history), date et heure de Paris.
// Affiche pour toutes les commandes (carte comme virement) : le statut, la note enregistree et l'auteur de l'action.
function OrderHistoryLog({ history }) {
  const rows = [...(history || [])].sort((a, b) => {
    const diff = new Date(a.changed_at).getTime() - new Date(b.changed_at).getTime();
    return diff !== 0 && !Number.isNaN(diff) ? diff : Number(a.id) - Number(b.id);
  });
  return (
    <div data-testid="order-history" className="mt-4 rounded-xl bg-white border border-[#eee2e5] px-4 py-3.5">
      <div className="text-xs font-medium text-[#8b737e] mb-2.5">Historique de la commande</div>
      {rows.length === 0 ? (
        <p data-testid="order-history-empty" className="text-[12px] text-[#8b737e]">Aucun événement enregistré.</p>
      ) : (
        <ol className="space-y-2.5">
          {rows.map((h) => {
            const info = orderStatusInfo(h.status);
            return (
              <li key={h.id} data-testid="order-history-row" className="flex gap-3 text-[13px] text-[#54434c]">
                <span className="w-28 shrink-0 text-[11px] leading-5 text-[#8b737e]">{formatDateTime(h.changed_at)}</span>
                <span className="min-w-0">
                  <span className={"rounded-full px-2.5 py-0.5 text-[11px] whitespace-nowrap " + info.className}>{info.label}</span>
                  {h.note && <span className="block mt-1 leading-5">{h.note}</span>}
                  {h.customer_visible && <span data-testid="order-history-visible" className="block text-[11px] text-[#8f6075]">Visible par la cliente</span>}
                  {h.actor_email && <span className="block text-[11px] text-[#8b737e]">{h.actor_email}</span>}
                </span>
              </li>
            );
          })}
        </ol>
      )}
    </div>
  );
}
// ZENORIA_ORDERS_5B_V1 : filtres par état (cartes d'alerte et barre « Parcours des commandes »)
const ORDER_SEGMENTS = [
  { key: "waiting", label: "En attente", color: "#c98a2b" },
    { key: "paid", label: "À expédier", color: "#8f6075" }, // ZENORIA_ORDERS_5B3_V1 : payées, pas encore expédiées
  { key: "shipped", label: "Expédiées", color: "#6d4659" },
  { key: "delivered", label: "Livrées", color: "#2f7a57" },
  { key: "closed", label: "Annulées", color: "#9d9197" },
];
const STATUS_FILTER_LABELS = {
  all: "Toutes les commandes",
  alert: "Virements en alerte",
  incident: "Incidents d'encaissement ouverts", // ZENORIA_MP3_5E
  waiting: "En attente de paiement",
  paid: "Payées, à expédier",
  shipped: "Expédiées",
  delivered: "Livrées",
  closed: "Annulées, expirées ou remboursées",
};
function matchesStatus(order, filter, graceDays) {
  switch (filter) {
    case "alert":
      return order.status === "pending_transfer" && isAutoCancelAlert(order.transfer_due_at, graceDays);
    case "waiting":
      return order.status === "pending_transfer" || order.status === "pending";
    case "paid":
      return order.status === "paid";
    case "shipped":
      return order.status === "shipped";
    case "delivered":
      return order.status === "delivered";
    case "closed":
      return ["cancelled", "expired", "refunded"].includes(order.status);
    default:
      return true;
  }
}
function formatParisDay(day) {
  return String(day || "").split("-").reverse().join("/");
}
// ZENORIA_ORDERS_6A_V1 : sous-onglet « Historique des actions » (lecture seule).
// Toutes les lignes du journal order_status_history, de toutes les commandes, les plus récentes d'abord.
// Filtres : statut, « visible par la cliente », recherche libre (référence, e-mail, note, auteur).
// L'auteur n'est enregistré que pour certaines actions (virement, annulation) ; sinon : « Automatique ou non renseigné ».
const HISTORY_PAGE_SIZE = 100;
const HISTORY_STATUS_OPTIONS = ["pending_transfer", "paid", "shipped", "delivered", "cancelled", "expired", "refunded", "pending"];

function OrderActionsHistory({ orders, historyByOrder, loading, onOpenOrder }) {
  const [statusFilter, setStatusFilter] = useState("");
  const [visibleOnly, setVisibleOnly] = useState(false);
  const [query, setQuery] = useState("");
  const [limit, setLimit] = useState(HISTORY_PAGE_SIZE);

  const rows = useMemo(() => {
    const list = [];
    (orders || []).forEach((o) => {
      ((historyByOrder && historyByOrder[o.id]) || []).forEach((h) => list.push({ order: o, entry: h }));
    });
    list.sort((a, b) => {
      const diff = new Date(b.entry.changed_at).getTime() - new Date(a.entry.changed_at).getTime();
      return diff !== 0 && !Number.isNaN(diff) ? diff : Number(b.entry.id) - Number(a.entry.id);
    });
    return list;
  }, [orders, historyByOrder]);

  const q = query.trim().toLowerCase();
  const filtered = rows.filter(({ order, entry }) => {
    if (statusFilter && entry.status !== statusFilter) return false;
    if (visibleOnly && !entry.customer_visible) return false;
    if (!q) return true;
    const haystack = [formatOrderReference(order), String(order.id), order.guest_email, entry.note, entry.actor_email]
      .filter(Boolean)
      .join(" ")
      .toLowerCase();
    return haystack.includes(q);
  });
  const shown = filtered.slice(0, limit);
  const field = "rounded-full border border-[#eadfe4] bg-white px-3 h-9 text-[13px] outline-none focus:border-[#8f6075]";

  return (
    <div data-testid="orders-history">
      <div className="flex flex-wrap items-center gap-2 mb-3">
        <select
          value={statusFilter}
          onChange={(e) => { setStatusFilter(e.target.value); setLimit(HISTORY_PAGE_SIZE); }}
          aria-label="Filtrer par statut"
          data-testid="orders-history-status"
          className={field}
        >
          <option value="">Tous les statuts</option>
          {HISTORY_STATUS_OPTIONS.map((s) => (
            <option key={s} value={s}>{orderStatusInfo(s).label}</option>
          ))}
        </select>
        <label className="flex items-center gap-2 text-[13px] text-[#54434c]">
          <input
            type="checkbox"
            checked={visibleOnly}
            onChange={(e) => { setVisibleOnly(e.target.checked); setLimit(HISTORY_PAGE_SIZE); }}
            data-testid="orders-history-visible-only"
            className="h-4 w-4"
          />
          Visibles par la cliente seulement
        </label>
        <input
          type="search"
          value={query}
          onChange={(e) => { setQuery(e.target.value); setLimit(HISTORY_PAGE_SIZE); }}
          placeholder="Référence, e-mail, note ou auteur"
          aria-label="Rechercher dans l'historique"
          data-testid="orders-history-search"
          className={field + " flex-1 min-w-[200px]"}
        />
      </div>
      <p className="text-[12px] text-[#8b737e] mb-2" data-testid="orders-history-count" aria-live="polite">
        {loading ? "Chargement…" : filtered.length + " action" + (filtered.length > 1 ? "s" : "") + " sur " + rows.length}
      </p>
      <div className="bg-white rounded-2xl border border-[#eee2e5] overflow-x-auto mb-4">
        <table className="w-full min-w-[720px] text-sm" data-testid="orders-history-table">
          <thead>
            <tr className="bg-[#f5edf1] text-left text-[#8b737e]">
              <th className="px-4 py-3 font-medium">Date</th>
              <th className="px-4 py-3 font-medium">Commande</th>
              <th className="px-4 py-3 font-medium">Action</th>
              <th className="px-4 py-3 font-medium">Auteur</th>
            </tr>
          </thead>
          <tbody>
            {!loading && shown.length === 0 && (
              <tr>
                <td colSpan={4} className="px-4 py-6 text-center text-[#8b737e]" data-testid="orders-history-empty">Aucune action pour ces critères.</td>
              </tr>
            )}
            {shown.map(({ order, entry }) => (
              <tr key={entry.id} className="border-t border-[#eee2e5] align-top" data-testid="orders-history-row">
                <td className="px-4 py-3 whitespace-nowrap text-[12px] text-[#8b737e]">{formatDateTime(entry.changed_at)}</td>
                <td className="px-4 py-3">
                  <button type="button" onClick={() => onOpenOrder(order)} data-testid="orders-history-open" className="text-[#8f6075] underline whitespace-nowrap">
                    {formatOrderReference(order)}
                  </button>
                  <div className="text-[12px] text-[#8b737e]">{order.guest_email || "Compte client"}</div>
                </td>
                <td className="px-4 py-3 text-[13px] text-[#54434c]">
                  {orderStatusBadge(entry.status)}
                  {entry.note && <span className="block mt-1 leading-5">{entry.note}</span>}
                  {entry.customer_visible && <span className="block text-[11px] text-[#8f6075]">Visible par la cliente</span>}
                </td>
                <td className="px-4 py-3 text-[12px] text-[#54434c]">
                  {entry.actor_email || <span className="text-[#8b737e]">Automatique ou non renseigné</span>}
                </td>
              </tr>
            ))}
          </tbody>
        </table>
      </div>
      {filtered.length > shown.length && (
        <button
          type="button"
          onClick={() => setLimit((n) => n + HISTORY_PAGE_SIZE)}
          data-testid="orders-history-more"
          className="mb-4 rounded-full border border-[#d9c5cc] text-[#54434c] hover:bg-[#f5edf1] text-xs font-medium px-4 h-9 transition"
        >
          Afficher plus ({filtered.length - shown.length} restantes)
        </button>
      )}
      <p className="text-[11px] leading-4 text-[#8b737e]">
        Toutes les actions enregistrées dans le journal des commandes. L&apos;auteur n&apos;est enregistré que pour certaines actions (virement, annulation) ; pour les autres, la colonne indique « Automatique ou non renseigné ». Un clic sur la référence ouvre la commande.
      </p>
    </div>
  );
}

export function AdminOrders({ onIncidentChanged } = {}) { // ZENORIA_L6_COMPTEURS
  const [orders, setOrders] = useState([]);
  const [itemsByOrder, setItemsByOrder] = useState({});
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState("");
  const [query, setQuery] = useState("");
  const [openOrderId, setOpenOrderId] = useState(null);
  const [shippingDraft, setShippingDraft] = useState({});
  const [shippingBusyId, setShippingBusyId] = useState(null);
  const [invoiceBusyId, setInvoiceBusyId] = useState(null); // ZENORIA_INVOICE_STEP3B_V1
  const [invoiceErrorId, setInvoiceErrorId] = useState(null); // ZENORIA_INVOICE_STEP3B_V1
  const [invoiceErrorMsg, setInvoiceErrorMsg] = useState(""); // ZENORIA_INVOICE_STEP3B_V1
  const [adminNotice, setAdminNotice] = useState(""); // ZENORIA_ADMIN_TRANSFER_V1 : message de succes apres une action
  const [incidents, setIncidents] = useState([]); // ZENORIA_MP3_5E
  const [incidentsState, setIncidentsState] = useState("loading"); // ZENORIA_L6_ETAT_INCONNU : "loading" | "ok" | "error"
  const [incidentsError, setIncidentsError] = useState(""); // ZENORIA_L6_ETAT_INCONNU
  useEffect(() => {
    if (!adminNotice) return undefined;
    const t = setTimeout(() => setAdminNotice(""), 8000);
    return () => clearTimeout(t);
  }, [adminNotice]);
  const CARRIERS = ["Colissimo", "Mondial Relay", "Chronopost", "DPD", "Colis Privé", "En main propre"]; // ZENORIA_HAND_DELIVERY_V1
  const HAND_CARRIER = "En main propre"; // ZENORIA_HAND_DELIVERY_V1

  const updateOrderStatus = async (orderId, action, extra) => {
    setShippingBusyId(orderId);
    try {
      const { data: adminAuth } = await supabase.auth.getSession(); // ZENORIA_ADMIN_ORDER_AUTH_V1
      const adminToken = adminAuth && adminAuth.session ? adminAuth.session.access_token : null;
      const res = await fetch("/api/admin/orders/update-status", {
        method: "POST",
        headers: { "Content-Type": "application/json", ...(adminToken ? { Authorization: "Bearer " + adminToken } : {}) },
        body: JSON.stringify({ orderId, action, ...extra }),
      });
      const data = await res.json();
      if (!data.ok) {
        setError((data && data.error) || "Échec de la mise à jour.");
      } else {
        await load();
      }
    } catch (e) {
      setError("Impossible de contacter le serveur.");
    } finally {
      setShippingBusyId(null);
    }
  };
  const [statusHistoryByOrder, setStatusHistoryByOrder] = useState({});
  const [productsById, setProductsById] = useState({});
  const [datePreset, setDatePreset] = useState("all"); // "today" | "7d" | "30d" | "custom" | "all"
  const [dateFrom, setDateFrom] = useState("");
  const [dateTo, setDateTo] = useState("");
    const [includeTestData, setIncludeTestData] = useState(() => {
    const h = peekOrdersHandoff(); // ZENORIA_HOME_5D_V1
    return Boolean(h && h.includeTest);
  });
  // ZENORIA_M1C_CASE_TEST : ouvert depuis le menu (sans choix venu de l'Accueil), la case TEST suit le mode Production,
  // comme les compteurs ; un choix venu de l'Accueil ou un clic sur la case n'est plus jamais ecrase par une actualisation.
  const testFollowsModeRef = useRef(null);
  if (testFollowsModeRef.current === null) {
    const h = peekOrdersHandoff();
    testFollowsModeRef.current = !(h && typeof h.includeTest === "boolean");
  }
    const [graceDays, setGraceDays] = useState(DEFAULT_BANK_TRANSFER.grace_days);
  useEffect(() => {
    clearOrdersHandoff(); // ZENORIA_HOME_5D_V1 : le filtre venu de l'Accueil n'est utilisé qu'à l'ouverture
  }, []);
  const [statusFilter, setStatusFilter] = useState(() => {
    const h = peekOrdersHandoff();
    return h && h.filter ? h.filter : "all";
  }); // ZENORIA_ORDERS_5B_V1
  const flaggedAccounts = useFlaggedAccounts(orders); // ZENORIA_FLAGGED_5E_V1
  // ZENORIA_NAV_5H_V1 : quand un filtre est choisi (bloc du parcours ou tuile de l'Accueil), la page se cale sur le parcours des commandes
  const ordersFlowRef = useRef(null);
  useEffect(() => {
    if (statusFilter === "all") return undefined;
    const t = setTimeout(() => {
      const el = ordersFlowRef.current;
      if (el && typeof el.scrollIntoView === "function") el.scrollIntoView({ behavior: "smooth", block: "start" });
    }, 80);
    return () => clearTimeout(t);
  }, [statusFilter]);
  const [view, setView] = useState("list"); // ZENORIA_ORDERS_6A_V1 : "list" (commandes) ou "history" (historique des actions)

  // ZENORIA_L6_ETAT_INCONNU : lecture des incidents. Toute erreur (panne, droits, SQL absent) laisse l'etat
  // « inconnu » : les actions sensibles restent bloquees, avec message et bouton Réessayer. Jamais de faux zero.
  const loadIncidents = useCallback(async () => {
    setIncidentsState("loading");
    setIncidentsError("");
    let result;
    try {
      result = incidentsLoadResult(await supabase.rpc("admin_payment_incidents", { p_status: null }), null);
    } catch (e) {
      result = incidentsLoadResult(null, e || new Error("network"));
    }
    if (result.state === "ok") {
      setIncidents(result.list);
      setIncidentsState("ok");
    } else {
      setIncidents([]);
      setIncidentsError(result.message);
      setIncidentsState("error");
    }
  }, []);

  const load = useCallback(async () => {
    setLoading(true);
    setError("");
    setIncidentsState("loading"); // ZENORIA_L6_ETAT_INCONNU : actions bloquees pendant le chargement
    const [
      { data: ordersData, error: ordersErr },
      { data: itemsData, error: itemsErr },
      { data: historyData, error: historyErr },
            { data: productsData },
      bankRes,
      modeRes,
    ] = await Promise.all([
      // ZENORIA_M1A_PAGINATION : lecture complete page par page (au-dela du plafond de 1 000 lignes de Supabase), tri stable sur id
      fetchAllRows(() => supabase.from("orders").select("*").order("created_at", { ascending: false }).order("id", { ascending: false })),
      fetchAllRows(() => supabase.from("order_items").select("*").order("id", { ascending: true })),
      fetchAllRows(() => supabase.from("order_status_history").select("*").order("changed_at", { ascending: true }).order("id", { ascending: true })),
            supabase.from("products").select("id, photos, slug, color, stone"),
      supabase.from("site_settings").select("value").eq("key", BANK_TRANSFER_KEY).maybeSingle(),
      supabase.from("site_settings").select("value").eq("key", "production_mode").maybeSingle(), // ZENORIA_M1C_CASE_TEST
    ]);
    if (testFollowsModeRef.current) setIncludeTestData(crmIncludeTestFromMode(modeRes && !modeRes.error ? readProductionMode(modeRes.data) : null)); // ZENORIA_M1C_CASE_TEST
    // ZENORIA_M1A_PAGINATION : une lecture incomplete (commandes, articles ou historique) n'affiche jamais de liste partielle
    const loadFailure = crmLoadFailure({ ordersErr, itemsErr, historyErr });
    if (loadFailure) {
      setError(loadFailure);
      setOrders([]);
      setItemsByOrder({});
      setStatusHistoryByOrder({});
    } else {
      setOrders(ordersData || []);
    }
    if (!loadFailure) {
      const grouped = {};
      (itemsData || []).forEach((it) => {
        if (!grouped[it.order_id]) grouped[it.order_id] = [];
        grouped[it.order_id].push(it);
      });
      setItemsByOrder(grouped);
    }
    if (!loadFailure) {
      const groupedHistory = {};
      (historyData || []).forEach((h) => {
        if (!groupedHistory[h.order_id]) groupedHistory[h.order_id] = [];
        groupedHistory[h.order_id].push(h);
      });
      setStatusHistoryByOrder(groupedHistory);
    }
        setProductsById(Object.fromEntries((productsData || []).map((p) => [p.id, p])));
    setGraceDays(parseBankTransfer(bankRes && !bankRes.error && bankRes.data ? bankRes.data.value : null).grace_days);
    await loadIncidents(); // ZENORIA_MP3_5E // ZENORIA_L6_ETAT_INCONNU
    setLoading(false);
  }, [loadIncidents]);

  useEffect(() => {
    load();
  }, [load]);

  const filteredOrders = useMemo(() => {
    return orders.filter((o) => {
      if (!includeTestData && o.is_test) return false;
      if (dateFrom) {
        const from = new Date(dateFrom + "T00:00:00");
        if (!o.created_at || new Date(o.created_at) < from) return false;
      }
      if (dateTo) {
        const to = new Date(dateTo + "T23:59:59");
        if (!o.created_at || new Date(o.created_at) > to) return false;
      }
      return true;
    });
  }, [orders, includeTestData, dateFrom, dateTo]);


  // ZENORIA_L6_COMPTEURS (E4) : commande gelee par un incident ouvert (etat des incidents connu uniquement ; inconnu -> rien n'est exclu).
  const isFrozen = (o) => incidentsState === "ok" && Boolean(openIncidentFor(o.id, incidents));
  const q = query.trim().toLowerCase();
    const visible = filteredOrders.filter((o) => {
    if (!matchesStatus(o, statusFilter, graceDays)) return false; // ZENORIA_ORDERS_5B_V1
    if (statusFilter === "alert" && isFrozen(o)) return false; // ZENORIA_L6_COMPTEURS (E4) : commande gelee = incident, pas alerte
    if (statusFilter === "incident" && (incidentsState !== "ok" || !openIncidentFor(o.id, incidents))) return false; // ZENORIA_MP3_5E // ZENORIA_L6_ETAT_INCONNU
    if (!q) return true;
    const email = (o.guest_email || "").toLowerCase();
    const ref = String(o.id);
    const reference = formatOrderReference(o).toLowerCase();
    return email.includes(q) || ref.includes(q) || reference.includes(q.replace(/\s+/g, ""));
  });

  const setPreset = (preset) => {
    setDatePreset(preset);
    // ZENORIA_ORDER_DATES_V1 : les bornes sont des jours calendaires de Paris (l'ancien calcul en UTC donnait la veille entre minuit et 1 h/2 h)
    const today = parisDay(new Date());
    if (preset === "today") {
      setDateFrom(today);
      setDateTo(today);
    } else if (preset === "7d") {
      setDateFrom(addDaysToParisDay(today, -6));
      setDateTo(today);
    } else if (preset === "30d") {
      setDateFrom(addDaysToParisDay(today, -29));
      setDateTo(today);
    } else {
      setDateFrom("");
      setDateTo("");
    }
  };

    // ZENORIA_ORDERS_5B_V1 : alertes, parcours et chiffre d'affaires à la date d'encaissement
  const baseOrders = orders.filter((o) => includeTestData || !o.is_test);
  const alertCount = baseOrders.filter((o) => matchesStatus(o, "alert", graceDays) && !isFrozen(o)).length; // ZENORIA_L6_COMPTEURS (E4)
  const segments = ORDER_SEGMENTS.map((s) => ({ ...s, count: filteredOrders.filter((o) => matchesStatus(o, s.key, graceDays)).length })); // ZENORIA_ORDERS_5B2_V1 : les 5 états sont toujours affichés, même à 0
  const cashed = baseOrders.filter((o) => ["paid", "shipped", "delivered"].includes(o.status) && o.paid_at);
  const revenueCashed = cashed
    .filter((o) => (!dateFrom || parisDay(o.paid_at) >= dateFrom) && (!dateTo || parisDay(o.paid_at) <= dateTo))
    .reduce((s, o) => s + Number(o.total || 0), 0);
  const chart = (() => {
    const end = dateTo || parisDay(new Date());
    const start = dateFrom && dateFrom <= end ? dateFrom : addDaysToParisDay(end, -29);
    const n = Math.max(1, Math.min(92, Math.round((Date.parse(end) - Date.parse(start)) / 86400000) + 1));
    const days = [];
    for (let i = n - 1; i >= 0; i -= 1) days.push(addDaysToParisDay(end, -i));
    const totals = Object.fromEntries(days.map((d) => [d, 0]));
    cashed.forEach((o) => {
      const d = parisDay(o.paid_at);
      if (Object.prototype.hasOwnProperty.call(totals, d)) totals[d] += Number(o.total || 0);
    });
    const values = days.map((d) => totals[d]);
    return { days, values, total: values.reduce((a, b) => a + b, 0), max: Math.max(1, ...values) };
  })();
    // ZENORIA_ORDERS_5B3_V1 : les 4 cartes de chiffres sont retirées (chiffre d'affaires et parcours en tête de page)

  return (
    <>
            {/* ZENORIA_ADMIN_NAV_5A_V1 : Facturation et Moyens de paiement sont dans le groupe Réglages */}
      <div className="flex justify-between items-center mb-5 gap-3">
        <div>
          <h1 className="font-serif text-2xl">Commandes</h1>
          <p className="text-sm text-[#8b737e]">Les commandes passées sur le site</p>
        </div>
        <button
          onClick={load}
          disabled={loading}
          className="flex items-center gap-1.5 rounded-full border border-[#d9c5cc] hover:bg-[#f5edf1] px-4 h-10 text-sm disabled:opacity-60"
        >
          <RefreshCw size={15} className={loading ? "animate-spin" : ""} /> Actualiser
        </button>
      </div>

      {adminNotice && (
        <div role="status" data-testid="admin-notice" className="mb-5 rounded-xl bg-emerald-50 text-emerald-700 px-4 py-3 text-sm">{adminNotice}</div>
      )}
      {error && (
        <div className="mb-5 rounded-xl bg-red-50 text-red-600 px-4 py-3 text-sm" role="alert">
          {error}
        </div>
      )}
      {incidentsState === "error" && ( /* ZENORIA_L6_ETAT_INCONNU */
        <div role="alert" data-testid="incidents-unknown-banner" className="mb-5 rounded-xl bg-red-50 border border-red-200 text-red-700 px-4 py-3 text-sm flex flex-wrap items-center gap-3">
          <span className="flex-1 min-w-[220px]"><strong>État des incidents d&apos;encaissement inconnu.</strong> {incidentsError} Par sécurité, les actions sur les virements en attente et sur les incidents sont bloquées.</span>
          <button type="button" onClick={loadIncidents} data-testid="incidents-retry" className="rounded-full border border-red-300 text-red-700 hover:bg-red-100 text-xs font-medium px-4 h-9 transition">Réessayer</button>
        </div>
      )}

      {/* ZENORIA_ORDERS_6A_V1 : sous-onglets Commandes / Historique des actions */}
      <div className="flex gap-1 border-b border-[#eee2e5] mb-4" role="tablist" data-testid="orders-subtabs">
        {[
          ["list", "Commandes"],
          ["history", "Historique des actions"],
        ].map(([key, label]) => (
          <button
            key={key}
            type="button"
            role="tab"
            aria-selected={view === key}
            onClick={() => setView(key)}
            data-testid={"orders-subtab-" + key}
            className={`px-4 h-10 text-sm rounded-t-lg border border-b-0 -mb-px transition ${view === key ? "bg-white border-[#eee2e5] font-medium text-[#412f3b]" : "bg-[#f5edf1] border-transparent text-[#8b737e] hover:text-[#412f3b]"}`}
          >
            {label}
          </button>
        ))}
      </div>
      {view === "history" ? (
        <OrderActionsHistory
          orders={baseOrders}
          historyByOrder={statusHistoryByOrder}
          loading={loading}
          onOpenOrder={(order) => {
            setView("list");
            setStatusFilter("all");
            setPreset("all");
            setQuery(formatOrderReference(order));
            setOpenOrderId(order.id);
          }}
        />
      ) : (
      <>
      {/* ZENORIA_ORDERS_5B4_V1 : en-tête réorganisé.
          Ligne 1 : chiffre d'affaires (grand total, période, case TEST) à gauche ; graphe par jour à droite.
          Ligne 2 : période à gauche ; recherche à droite.
          Ligne 3 : parcours des commandes (5 blocs égaux), aide en dessous. */}
      <div className="rounded-2xl bg-white border border-[#eee2e5] px-5 py-4 mb-3" data-testid="orders-revenue-chart">
        <div className="flex flex-col md:flex-row gap-5">
          <div className="md:w-56 shrink-0">
            <div className="text-xs font-medium text-[#8b737e]">Chiffre d&apos;affaires encaissé</div>
            <div className="font-serif text-4xl text-[#8f6075] mt-1 leading-tight" data-testid="orders-revenue-total">{loading ? "—" : formatOrderPrice(revenueCashed)}</div>
            <div className="text-[11px] text-[#8b737e] mt-0.5">{dateFrom || dateTo ? "Sur la période choisie" : "Depuis l'ouverture"}</div>
            <label className="mt-3 inline-flex items-center gap-2 text-sm text-[#54434c]" title="Afficher aussi les données de test">
              <input type="checkbox" checked={includeTestData} onChange={(e) => { testFollowsModeRef.current = false; setIncludeTestData(e.target.checked); }} data-testid="orders-include-test" aria-label="Afficher aussi les données de test" className="h-4 w-4" />
              TEST
            </label>
          </div>
          <div className="flex-1 min-w-0">
            <div className="flex justify-between gap-2 text-[11px] text-[#8b737e]">
              <span>Par jour d&apos;encaissement · {chart.days.length} jours</span>
              <span>{formatOrderPrice(chart.total)}</span>
            </div>
            <div className="flex items-end gap-[3px] h-28 mt-2">
              {chart.values.map((v, i) => (
                <div
                  key={chart.days[i]}
                  title={formatParisDay(chart.days[i]) + " : " + formatOrderPrice(v)}
                  className="flex-1 rounded-t bg-[#8f6075]"
                  style={{ height: Math.max(2, Math.round((v / chart.max) * 100)) + "%", opacity: v ? 1 : 0.25 }}
                />
              ))}
            </div>
            <div className="flex justify-between text-[10px] text-[#8b737e] mt-1">
              <span>{formatParisDay(chart.days[0])}</span>
              <span>{formatParisDay(chart.days[chart.days.length - 1])}</span>
            </div>
          </div>
        </div>
      </div>
      {/* ZENORIA_NAV_5H_V1 : période sur une ligne (la date de fin reste avec la date de début), recherche en dessous, à gauche */}
        <div className="flex flex-col items-start gap-3 mb-3">
        <div className="flex flex-wrap items-center gap-2">
          {[
            ["today", "Aujourd'hui"],
            ["7d", "7 jours"],
            ["30d", "30 jours"],
            ["all", "Tout"],
          ].map(([key, label]) => (
            <button
              key={key}
              type="button"
              onClick={() => setPreset(key)}
              data-testid={"date-preset-" + key}
              className={`rounded-full px-3 h-8 text-xs border transition ${datePreset === key ? "bg-[#8f6075] text-white border-[#8f6075]" : "border-[#d9c5cc] text-[#54434c] hover:bg-[#f5edf1]"}`}
            >
              {label}
            </button>
          ))}
          <span className="text-[#d9c5cc]">|</span>
          <span className="inline-flex items-center gap-2 whitespace-nowrap" data-testid="orders-date-range"><input
            type="date"
            value={dateFrom}
            onChange={(e) => { setDatePreset("custom"); setDateFrom(e.target.value); }}
            data-testid="date-from"
            aria-label="Date de début"
            className="rounded-full border border-[#eadfe4] bg-white px-3 h-8 text-xs outline-none focus:border-[#8f6075]"
          />
          <span className="text-[#8b737e] text-xs">au</span>
          <input
            type="date"
            value={dateTo}
            onChange={(e) => { setDatePreset("custom"); setDateTo(e.target.value); }}
            data-testid="date-to"
            aria-label="Date de fin"
            className="rounded-full border border-[#eadfe4] bg-white px-3 h-8 text-xs outline-none focus:border-[#8f6075]"
          /></span>
        </div>
        <input
          type="search"
          value={query}
          onChange={(e) => setQuery(e.target.value)}
          placeholder="Rechercher par référence, e-mail ou numéro"
          aria-label="Rechercher une commande"
          data-testid="orders-search"
          className="w-full lg:w-80 rounded-full border border-[#eadfe4] bg-white px-4 h-10 text-sm outline-none focus:border-[#8f6075]"
        />
      </div>
      <div className="rounded-2xl bg-white border border-[#eee2e5] px-4 py-3.5 mb-4" ref={ordersFlowRef} style={{ scrollMarginTop: 84 }} data-testid="orders-flow">
        <div className="text-xs font-medium text-[#8b737e] mb-2">Parcours des commandes (période choisie, date de commande)</div>
        <div className="flex gap-px rounded-lg overflow-hidden">
          {segments.map((s) => (
            <button
              key={s.key}
              type="button"
              onClick={() => setStatusFilter(statusFilter === s.key ? "all" : s.key)}
              aria-pressed={statusFilter === s.key}
              data-testid={"orders-flow-" + s.key}
              style={{ flex: 1, background: s.color, opacity: s.count ? 1 : 0.5, boxShadow: statusFilter === s.key ? "inset 0 0 0 3px #342b32" : "none" }}
              className="min-h-[64px] min-w-0 px-1 py-1.5 text-white text-center overflow-hidden"
            >
              <span className="block text-[11px] font-medium truncate">{s.label}</span>
              <span className="block font-serif text-2xl leading-7">{loading ? "—" : s.count}</span>
              {s.key === "waiting" && alertCount > 0 && (
                <span className="mt-0.5 inline-block rounded-full bg-white text-red-700 px-2 text-[10px] font-semibold" data-testid="orders-flow-alert">dont {alertCount} en alerte</span>
              )}
            </button>
          ))}
        </div>
        <p className="mt-2 text-[11px] text-[#8b737e]">Cliquez sur un bloc pour filtrer la liste ; un second clic retire le filtre.</p>
        {statusFilter !== "all" && (
          <div className="flex flex-wrap items-center gap-3 mt-2">
            <span className="rounded-full bg-[#f5edf1] text-[#8f6075] px-3 py-1 text-xs" data-testid="orders-filter-label">Filtre : {STATUS_FILTER_LABELS[statusFilter]}</span>
            <button type="button" onClick={() => setStatusFilter("all")} className="text-xs text-[#8f6075] underline" data-testid="orders-filter-clear">Tout afficher</button>
          </div>
        )}
      </div>
                  {/* ZENORIA_ORDERS_5B3_V1 : parcours et chiffre d'affaires déplacés en tête de page */}
      <div className="bg-white rounded-2xl border border-[#eee2e5] overflow-x-auto mb-4">
        <table className="w-full min-w-[720px] text-sm" data-testid="orders-table">
          <thead>
            <tr className="bg-[#f5edf1] text-left text-[#8b737e]">
              <th className="px-4 py-3 font-medium">Référence</th>
              <th className="px-4 py-3 font-medium">Cliente</th>
              <th className="px-4 py-3 font-medium">Date</th>
              <th className="px-4 py-3 font-medium">Statut</th>
              <th className="px-4 py-3 font-medium">Montant</th>
              <th className="px-4 py-3 font-medium"></th>
            </tr>
          </thead>
          <tbody>
            {!loading && !error && statusFilter === "incident" && incidentsState !== "ok" && ( /* ZENORIA_L6_ETAT_INCONNU : jamais de fausse liste vide */
              <tr>
                <td colSpan={6} data-testid="incidents-filter-unknown" className="px-4 py-6 text-center text-red-700">
                  {incidentsState === "loading" ? "Chargement des incidents d'encaissement…" : "Impossible d'afficher les incidents d'encaissement : leur état est inconnu. Utilisez « Réessayer » ci-dessus."}
                </td>
              </tr>
            )}
            {!loading && !error && visible.length === 0 && !(statusFilter === "incident" && incidentsState !== "ok") && (
              <tr>
                <td colSpan={6} className="px-4 py-6 text-center text-[#8b737e]">
                  {q ? "Aucune commande ne correspond à cette recherche." : "Aucune commande pour le moment."}
                </td>
              </tr>
            )}
            {visible.map((o) => (
              <React.Fragment key={o.id}>
                <tr
                  className="border-t border-[#eee2e5] hover:bg-[#faf6f8] cursor-pointer transition"
                  data-testid="orders-row"
                  onClick={() => setOpenOrderId(openOrderId === o.id ? null : o.id)}
                >
                  <td className="px-4 py-3 whitespace-nowrap text-[#54434c]">
                    {formatOrderReference(o)}
                    {o.is_test && <span className="ml-1.5 rounded-full bg-amber-50 text-amber-700 px-1.5 py-0.5 text-[10px] align-middle">TEST</span>}
                      {openIncidentFor(o.id, incidents) && <span data-testid="orders-incident-badge" className="ml-1.5 rounded-full bg-red-600 text-white px-1.5 py-0.5 text-[10px] align-middle">Incident</span>} {/* ZENORIA_MP3_5E */}
                  </td>
                  <td className="px-4 py-3">
                    <span className="font-medium whitespace-nowrap">{o.guest_email || "Compte client"}</span>
                    {o.user_id && flaggedAccounts.get(o.user_id) && <FlaggedBadge count={flaggedAccounts.get(o.user_id).count} />}
                  </td>
                  <td className="px-4 py-3 whitespace-nowrap text-[#54434c]">{formatDateTime(o.created_at)}</td>
                  <td className="px-4 py-3">{orderStatusBadge(o.status)}</td>
                  <td className="px-4 py-3 whitespace-nowrap text-[#54434c]">{formatOrderPrice(o.total)}</td>
                  <td className="px-4 py-3 whitespace-nowrap">
                    <button
                      type="button"
                      onClick={(e) => { e.stopPropagation(); setOpenOrderId(openOrderId === o.id ? null : o.id); }}
                      className="text-xs text-[#8f6075] underline"
                      data-testid="orders-row-clickable"
                    >
                      {openOrderId === o.id ? "Masquer" : "Voir le détail"}
                    </button>
                  </td>
                </tr>
                {openOrderId === o.id && (
                  <tr className="border-t border-[#eee2e5] bg-[#faf6f8]">
                    <td colSpan={6} className="px-4 py-4">
                      {o.is_test && (
                        <div className="mb-4 rounded-lg bg-amber-50 border border-amber-200 text-amber-800 text-[12px] px-3 py-2">
                          Donnée de test : cette commande a été passée en mode test Stripe. Elle n&apos;est pas prise en compte dans les statistiques de production.
                        </div>
                      )}
                      <div className="mb-4">
                        <div className="text-xs font-medium text-[#8b737e] mb-3">Parcours de la commande</div>
                        {(() => {
                          const baseSteps = [
                            { label: "Panier validé", done: true, date: o.created_at },
                            { label: "Paiement confirmé", done: Boolean(o.paid_at), date: o.paid_at, dateOnly: o.payment_method === "transfer" },
                            { label: "Expédiée", done: Boolean((statusHistoryByOrder[o.id] || []).find((h) => h.status === "shipped")), date: (statusHistoryByOrder[o.id] || []).find((h) => h.status === "shipped")?.changed_at },
                            { label: "Livrée", done: Boolean((statusHistoryByOrder[o.id] || []).find((h) => h.status === "delivered")), date: (statusHistoryByOrder[o.id] || []).find((h) => h.status === "delivered")?.changed_at },
                          ];
                          // ZENORIA_ORDER_JOURNAL_V1 : commande annulee -> Panier valide, (Paiement confirme), puis Annulée en rouge
                          const cancelledEntry = (statusHistoryByOrder[o.id] || []).filter((h) => h.status === "cancelled").slice(-1)[0];
                          const steps = o.status === "cancelled"
                            ? [
                                baseSteps[0],
                                ...(o.paid_at ? [baseSteps[1]] : []),
                                { label: "Annulée", done: true, danger: true, date: o.cancelled_at || (cancelledEntry ? cancelledEntry.changed_at : null) },
                              ]
                            : baseSteps;
                          return (
                            <div className="flex items-start">
                              {steps.map((step, i) => (
                                <React.Fragment key={step.label}>
                                  <div className="flex flex-col items-center text-center" style={{ minWidth: 92 }}>
                                    <span className={`h-3 w-3 rounded-full shrink-0 ${step.danger ? "bg-red-500" : step.done ? "bg-[#8f6075]" : "bg-[#eadfe4]"}`} />
                                    <span className={`mt-1.5 text-[12px] leading-4 ${step.danger ? "text-red-700 font-medium" : step.done ? "text-[#412f3b] font-medium" : "text-[#a79aa1]"}`}>{step.label}</span>
                                    <span className="text-[10px] text-[#8b737e] leading-4">{step.done && step.date ? (step.dateOnly ? formatDateOnly(step.date) : formatDateTime(step.date)) : step.done ? "" : "En attente"}</span>
                                  </div>
                                  {i < steps.length - 1 && (
                                    <div className={`h-[2px] flex-1 mt-1.5 ${steps[i + 1].done ? "bg-[#8f6075]" : "bg-[#eadfe4]"}`} />
                                  )}
                                </React.Fragment>
                              ))}
                            </div>
                          );
                        })()}
                      </div>

                      {o.user_id && flaggedAccounts.get(o.user_id) && (
                        <div data-testid="flagged-order-note" className="mb-4 rounded-lg bg-red-50 border border-red-200 text-red-800 text-[12px] px-3 py-2">
                          Compte à surveiller : {flaggedAccounts.get(o.user_id).count} annulations par la cliente sur les 30 derniers jours.
                        </div>
                      )}
                      {incidentActionsBlocked(o, incidentsState) ? ( /* ZENORIA_L6_ETAT_INCONNU : etat des incidents inconnu -> actions sensibles bloquees */
                        <>
                          {o.status === "cancelled" && <TransferPanel order={o} history={statusHistoryByOrder[o.id]} graceDays={graceDays} onDone={(msg) => { setAdminNotice(msg); load(); }} />} {/* information d'annulation, sans action */}
                          <div role="alert" data-testid="incident-actions-blocked" className="mb-4 rounded-xl bg-red-50 border border-red-200 text-red-700 px-4 py-3 text-[13px]">
                            {incidentsState === "loading" ? "Vérification des incidents d'encaissement en cours…" : <>Actions sur le virement bloquées : l&apos;état des incidents d&apos;encaissement est inconnu. {incidentsError}</>}
                            {incidentsState === "error" && <button type="button" onClick={loadIncidents} data-testid="incident-actions-retry" className="ml-2 rounded-full border border-red-300 text-red-700 hover:bg-red-100 text-xs font-medium px-3 h-8 transition">Réessayer</button>}
                          </div>
                        </>
                      ) : (
                        <>
                          {!(openIncidentFor(o.id, incidents) && o.status === "pending_transfer") && <TransferPanel order={o} history={statusHistoryByOrder[o.id]} graceDays={graceDays} onDone={(msg) => { setAdminNotice(msg); load(); }} />} {/* ZENORIA_MP3_5E : actions normales masquees pendant un incident */}
                          <IncidentPanel order={o} incident={openIncidentFor(o.id, incidents)} onDone={(msg) => { setAdminNotice(msg); load(); if (typeof onIncidentChanged === "function") onIncidentChanged(); }} /> {/* ZENORIA_MP3_5E */}
                        </>
                      )}
                      <RefundPanel order={o} onDone={(msg) => { setAdminNotice(msg); load(); }} /> {/* ZENORIA_ADMIN_REFUND_V1 */}
                      <RelistPanel order={o} items={itemsByOrder[o.id]} onDone={(msg) => { setAdminNotice(msg); load(); }} /> {/* ZENORIA_MP3_5C_PART2 */}
                      {/* ShippingPanel : transporteur, numéro de suivi, actions d'expédition */}
                      {/* ZENORIA_ORDER_JOURNAL_V1 : le bloc Expédition n'a pas de sens sur une commande annulée */}
                      {o.status !== "cancelled" && (
                      <div className="mb-4 rounded-xl bg-white border border-[#eee2e5] px-4 py-3.5">
                        <div className="text-xs font-medium text-[#8b737e] mb-2.5">Expédition</div>
                        {!["paid", "shipped", "delivered"].includes(o.status) && (
                          <p data-testid="shipping-locked" className="text-[12px] text-[#8b737e] mb-2">L&apos;expédition sera possible une fois la commande payée.</p>
                        )}
                        {o.carrier ? ( /* ZENORIA_HAND_DELIVERY_V1 : le bloc suit le transporteur (toujours renseigne), pas la note/numero (facultatif en main propre) */
                          <p className="text-[13px] text-[#54434c] leading-5 mb-2">
                            {o.carrier === HAND_CARRIER ? (
                              <>{o.carrier}{o.tracking_number && <> · Note : <strong>{o.tracking_number}</strong></>}</>
                            ) : (
                              <>{o.carrier} · Suivi : <strong>{o.tracking_number}</strong></>
                            )}
                            {o.shipped_at && <span className="text-[#8b737e]"> · expédiée le {formatDateTime(o.shipped_at)}</span>}
                          </p>
                        ) : (
                          <div className="flex flex-wrap items-center gap-2 mb-2.5">
                            <select
                              value={(shippingDraft[o.id] || {}).carrier || CARRIERS[0]}
                              onChange={(e) => setShippingDraft((prev) => ({ ...prev, [o.id]: { ...prev[o.id], carrier: e.target.value } }))}
                              data-testid="shipping-carrier"
                              className="rounded-full border border-[#eadfe4] bg-white px-3 h-9 text-[13px] outline-none focus:border-[#8f6075]"
                            >
                              {CARRIERS.map((c) => (
                                <option key={c} value={c}>{c}</option>
                              ))}
                            </select>
                            <input
                              type="text"
                              placeholder={((shippingDraft[o.id] || {}).carrier || CARRIERS[0]) === HAND_CARRIER ? "Note (facultatif, visible par la cliente)" : "Numéro de suivi"}
                              maxLength={((shippingDraft[o.id] || {}).carrier || CARRIERS[0]) === HAND_CARRIER ? 200 : 60}
                              value={(shippingDraft[o.id] || {}).trackingNumber || ""}
                              onChange={(e) => setShippingDraft((prev) => ({ ...prev, [o.id]: { ...prev[o.id], trackingNumber: e.target.value } }))}
                              data-testid="shipping-tracking-number"
                              className="flex-1 min-w-[160px] rounded-full border border-[#eadfe4] bg-white px-3 h-9 text-[13px] outline-none focus:border-[#8f6075]"
                            />
                          </div>
                        )}
                        <div className="flex flex-wrap gap-2">
                          <button
                            type="button"
                            disabled={shippingBusyId === o.id || Boolean(o.carrier) || !["paid", "shipped"].includes(o.status)}
                            onClick={() => {
                              const draft = shippingDraft[o.id] || {};
                              updateOrderStatus(o.id, "ship", {
                                carrier: draft.carrier || CARRIERS[0],
                                trackingNumber: draft.trackingNumber || "",
                              });
                            }}
                            data-testid="mark-shipped"
                            className="rounded-full bg-[#8f6075] hover:bg-[#71485b] text-white text-xs font-medium px-4 h-9 transition disabled:opacity-50 disabled:cursor-not-allowed"
                          >
                            Marquer comme expédiée
                          </button>
                          <button
                            type="button"
                            disabled={shippingBusyId === o.id || !["paid", "shipped"].includes(o.status)}
                            onClick={() => updateOrderStatus(o.id, "deliver")}
                            data-testid="mark-delivered"
                            className="rounded-full border border-[#8f6075] text-[#8f6075] hover:bg-[#8f6075] hover:text-white text-xs font-medium px-4 h-9 transition disabled:opacity-50 disabled:cursor-not-allowed"
                          >
                            Marquer comme livrée
                          </button>
                          {/* ZENORIA_INVOICE_STEP3B_V1 : facture générée à la demande (recomposée depuis des données figées) */}
                          {["paid", "shipped", "delivered"].includes(o.status) && (
                            <button
                              type="button"
                              onClick={async () => {
                                setInvoiceBusyId(o.id);
                                setInvoiceErrorId(null);
                                await downloadInvoiceAdmin(o.id, (msg) => { setInvoiceErrorId(o.id); setInvoiceErrorMsg(msg); });
                                setInvoiceBusyId(null);
                              }}
                              disabled={invoiceBusyId === o.id}
                              data-testid="invoice-download-admin"
                              className="flex items-center gap-1.5 rounded-full border border-[#d9c5cc] text-[#54434c] hover:bg-[#f5edf1] text-xs font-medium px-4 h-9 transition disabled:opacity-50"
                            >
                              <FileDown size={13} /> {invoiceBusyId === o.id ? "Génération…" : "Facture"}
                            </button>
                          )}
                        </div>
                        {invoiceErrorId === o.id && (
                          <div role="alert" className="mt-2 rounded-xl bg-red-50 text-red-600 px-3 py-2 text-xs">{invoiceErrorMsg}</div>
                        )}
                      </div>
                      )}
                      <div className="grid md:grid-cols-2 gap-4">
                        <div>
                          <div className="text-xs font-medium text-[#8b737e] mb-1.5">Articles</div>
                          <ul className="space-y-2 text-[13px] text-[#54434c]">
                            {(itemsByOrder[o.id] || []).map((it) => (
                              <li key={it.id} className="flex items-center justify-between gap-2">
                                <span className="flex items-center gap-2 min-w-0">
                                  <OrderItemThumb product={productsById[it.product_id]} />
                                  <span className="truncate">{it.qty} × {it.product_name}</span>
                                </span>
                                <span className="shrink-0">{formatOrderPrice(it.product_price * it.qty)}</span>
                              </li>
                            ))}
                            {(itemsByOrder[o.id] || []).length === 0 && (
                              <li className="text-[#8b737e]">Aucun article enregistré.</li>
                            )}
                          </ul>
                        </div>
                        <div>
                          <div className="text-xs font-medium text-[#8b737e] mb-1.5">Adresse de livraison</div>
                          <p className="text-[13px] text-[#54434c] leading-5">
                            {o.shipping_full_name || "—"}<br />
                            {o.shipping_address_line1 || ""}{o.shipping_address_line2 ? `, ${o.shipping_address_line2}` : ""}<br />
                            {o.shipping_postal_code || ""} {o.shipping_city || ""}<br />
                            {o.shipping_country || ""}
                          </p>
                          <div className="text-xs font-medium text-[#8b737e] mt-3 mb-1.5">Totaux</div>
                          <p className="text-[13px] text-[#54434c] leading-5">
                            Sous-total : {formatOrderPrice(o.subtotal)}<br />
                            {Number(o.discount) > 0 && <>Remise : -{formatOrderPrice(o.discount)}<br /></>}
                            Livraison : {Number(o.shipping) === 0 ? "Offerte" : formatOrderPrice(o.shipping)}<br />
                            <strong>Total : {formatOrderPrice(o.total)}</strong>
                          </p>
                        </div>
                      </div>
                      <OrderHistoryLog history={statusHistoryByOrder[o.id]} />
                    </td>
                  </tr>
                )}
              </React.Fragment>
            ))}
          </tbody>
        </table>
      </div>

      <p className="text-[11px] leading-4 text-[#8b737e]">
        Les commandes par carte sont créées automatiquement par le webhook de paiement Stripe. Pour un virement, l&apos;encaissement, la prolongation et l&apos;annulation se font depuis le détail de la commande.
      </p>
      </>
      )}
    </>
  );
}
