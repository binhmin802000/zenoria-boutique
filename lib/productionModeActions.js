// ZENORIA_B2_BOUTON_MODE : bascule Mode Production / Test depuis Accueil › Configuration.
// L'ecran n'ecrit jamais production_mode lui-meme : il appelle la fonction SQL admin_set_production_mode (lot B1),
// qui verifie les droits et toutes les conditions (carte et virement coupes, conditions O3 vers Production).
// La confirmation « BINHEMI » est geree par SensitiveSwitch avant l'appel.
import { supabase } from "@/lib/supabase";

export const PRODUCTION_MODE_MESSAGES = {
  MODE_PAYMENTS_NOT_SUSPENDED: "Coupez d'abord la carte bancaire et le virement, puis recommencez.",
  MODE_PENDING_ORDERS: "Une commande est encore en attente de paiement : encaissez-la ou annulez-la avant de passer en mode Production.",
  MODE_LEGACY_TEST_INVOICES: "D'anciennes factures de test numérotées « FA- » existent encore : le passage en mode Production est impossible.",
  MODE_BANK_NOT_READY: "Les coordonnées bancaires réelles sont incomplètes ou invalides (bénéficiaire, IBAN, délais) : complétez-les dans Moyens de paiement.",
  MODE_TEST_BANK_INVALID: "Les coordonnées fictives de test sont absentes ou modifiées : bascule refusée.",
  MODE_SELLER_INCOMPLETE: "Les informations vendeur de la facturation sont incomplètes (nom, adresse, SIRET) : complétez-les dans Facturation.",
  MODE_PROTECTIONS_MISSING: "Une protection de la base de données est absente : bascule refusée par sécurité.",
  MODE_UNCHANGED: "Le site est déjà dans ce mode. Actualisez la page.",
  MODE_FORBIDDEN: "Seul un compte administrateur peut changer le mode.",
  MODE_INVALID: "Le réglage du mode est illisible : bascule refusée.",
  MODE_SETTING_INVALID: "Le réglage du mode est illisible : bascule refusée.",
};
export const PRODUCTION_MODE_MISSING_MESSAGE = "La bascule depuis l'écran n'est pas encore installée en base : aucun changement n'a été fait.";
export const PRODUCTION_MODE_UNKNOWN_MESSAGE = "Le mode n'a pas pu être changé. Actualisez la page pour vérifier le mode actuel.";

// Message clair pour une erreur renvoyee par Supabase (aucun code technique affiche).
export function productionModeErrorMessage(error) {
  const text = String((error && (error.message || error.details || error.hint)) || "");
  const code = error && error.code;
  for (const key of Object.keys(PRODUCTION_MODE_MESSAGES)) {
    if (new RegExp("\\b" + key + "\\b").test(text)) return PRODUCTION_MODE_MESSAGES[key];
  }
  if (code === "PGRST202" || /admin_set_production_mode/.test(text)) return PRODUCTION_MODE_MISSING_MESSAGE;
  return PRODUCTION_MODE_UNKNOWN_MESSAGE;
}

// Element de l'ecran Configuration (meme forme que les interrupteurs sensibles Carte / Virement / TVA).
// mode : true / false / autre (illisible) ; paymentMethods : valeur de payment_methods (ou null).
export function productionModeOverviewItem(mode, paymentMethods) {
  const pm = paymentMethods && typeof paymentMethods === "object" ? paymentMethods : null;
  const known = mode === true || mode === false;
  const paymentsOff = !!pm && pm.stripe_enabled === false && pm.transfer_enabled === false;
  const item = {
    id: "production_mode",
    label: "Mode Production",
    flag: known ? mode : null,
    sensitive: true,
    disabled: !paymentsOff,
    sub: mode === true ? "Actif : vraies commandes, vraies coordonnées bancaires." : mode === false ? "Mode Test : commandes de test, coordonnées fictives." : "Réglage illisible.",
  };
  if (known && !paymentsOff) item.description = "Pour changer de mode, coupez d'abord la carte bancaire et le virement.";
  item.warningText = mode === true
    ? "Retour en mode Test : les nouvelles commandes seront des commandes de test (coordonnées fictives, factures TEST-FA). Les commandes déjà passées gardent leur nature. Pensez ensuite à réactiver le virement si besoin."
    : mode === false
      ? "Passage en mode Production : les nouvelles commandes seront réelles et afficheront vos vraies coordonnées bancaires. La carte reste verrouillée tant que Stripe Production n'est pas branché. Réactivez ensuite le virement pour rouvrir les ventes."
      : undefined;
  return item;
}

export async function setProductionMode(next) {
  if (typeof next !== "boolean") throw new Error(PRODUCTION_MODE_MESSAGES.MODE_INVALID);
  const { data, error } = await supabase.rpc("admin_set_production_mode", { p_enabled: next });
  if (error) throw new Error(productionModeErrorMessage(error));
  if (!data || data.enabled !== next) throw new Error(PRODUCTION_MODE_UNKNOWN_MESSAGE);
  return data;
}
