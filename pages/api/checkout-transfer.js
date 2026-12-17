// ZENORIA_API_CHECKOUT_TRANSFER_V1
// ============================================================
// pages/api/checkout-transfer.js — cree une commande en attente de
// virement (pending_transfer), via la fonction SQL create_transfer_order
// (reservee a service_role).
//
// SECURITE : les prix ne sont JAMAIS pris depuis la requete envoyee par
// le navigateur. Ils sont relus depuis Supabase (table products), puis
// le total est recalcule avec EXACTEMENT la meme logique que le site
// et que le paiement par carte (lib/cartTotals.js). La fonction SQL
// recontrole elle-meme chaque prix et le sous-total (lot 1), en filet
// de securite supplementaire.
//
// Entree attendue (POST, JSON) :
//   {
//     items: [{ id, qty }, ...],
//     promoCode: "CODE" | null,
//     shipping: { fullName, line1, line2, postalCode, city, phone }
//   }
//
// Sortie :
//   succes -> { ok: true, orderId, total, dueAt }
//   erreur -> { ok: false, error: "..." }
// ============================================================
import { createHash } from "node:crypto";
import { validTransferKey, transferIntent } from "@/lib/transferIdempotency";
import { supabase } from "@/lib/supabase";
import { supabaseAdmin } from "@/lib/supabaseAdmin";
import { SITE_SETTINGS_TABLE } from "@/lib/siteSettings";
import { SHIPPING_KEY } from "@/lib/shippingSettings";
import { computeTotals, effectivePrice } from "@/lib/cartTotals";
import { validateTransferCheckout } from "@/lib/bankTransferValidation";

import { validateTransferCart, buildTransferLines } from "@/lib/transferCartValidation";
import { validPrices, validShipping, validPromo, validTotals } from "@/lib/transferFinancialValidation";

function errorForCode(code) {
  const map = {
    IDEMPOTENCY_CONFLICT: {status:409,message:"Cette tentative correspond à un autre panier ou à une autre adresse. Vérifiez la commande précédente."},
    IDEMPOTENCY_RETIRED: {status:409,message:"Cette tentative est fermée. Vérifiez la commande précédente avant de recommencer."},
    FINANCIAL_CHANGED: { status: 409, message: "Les montants ont changé. Vérifiez votre panier." },
    FINANCIAL_INVALID: { status: 503, message: "Le paiement est temporairement indisponible." },
    PROMO_INVALID: { status: 409, message: "Ce code promotionnel n’est plus valide." },
    STOCK_UNAVAILABLE: {status:409,message:"La quantité disponible d’un bijou de votre panier a changé. Vérifiez votre panier."},
    PRODUCTION_MODE_CHANGED: {status:409,message:"Les conditions de commande ont changé. Vérifiez votre panier."},
    PRODUCTION_MODE_INVALID: {status:503,message:"Le paiement est temporairement indisponible."},
    PAYMENT_CONFIG_INVALID: {status:503,message:"Le paiement est temporairement indisponible."},
    RESERVATION_MISMATCH: {status:409,message:"La réservation a changé. Vérifiez votre panier."},
    INVALID_EXPIRATION: {status:503,message:"Le paiement est temporairement indisponible."},
    ORDER_STATE: {status:409,message:"La commande ne peut pas être créée dans son état actuel."},
    AUTH_REQUIRED: { status: 401, message: "Un compte est nécessaire pour payer par virement. Connectez-vous ou créez votre compte." },
    INVALID_EMAIL: { status: 400, message: "Adresse e-mail invalide." },
    INVALID_ITEMS: { status: 400, message: "Panier invalide." },
    INVALID_TOTALS: { status: 400, message: "Impossible de calculer le total. Réessayez." },
    INVALID_ADDRESS: { status: 400, message: "Adresse de livraison invalide." },
    TRANSFER_DISABLED: { status: 403, message: "Le paiement par virement est momentanément indisponible. Merci de réessayer plus tard ou de nous contacter." },
    INVALID_QTY: { status: 400, message: "Quantité invalide pour un article." },
    UNIQUE_QTY: { status: 409, message: "Cette pièce unique est limitée à un seul exemplaire." },
    PRODUCT_UNAVAILABLE: { status: 409, message: "Un article de votre panier n'est plus disponible." },
    PIECE_UNAVAILABLE: { status: 409, message: "Une pièce unique de votre panier vient d'être réservée ou vendue. Retirez-la de votre panier pour continuer. Si cette bague vous intéresse, écrivez-nous." },
    PRICE_MISMATCH: { status: 409, message: "Le prix d'un article a changé. Merci de recharger votre panier." },
    SUBTOTAL_MISMATCH: { status: 409, message: "Le total a changé. Merci de recharger votre panier." },
    TRANSFER_CAP: { status: 409, message: "Deux bagues maximum peuvent être en attente de virement sur votre compte. Vérifiez votre panier et vos commandes en attente." },
  };
  const key = String(code || "").split(":")[0].trim();
  return (Object.hasOwn(map, key) && map[key]) || { status: 500, message: "Impossible de créer la commande pour le moment." };
}

export default async function handler(req, res) {
  if (req.method !== "POST") {
    res.setHeader("Allow", "POST");
    return res.status(405).json({ ok: false, error: "méthode non autorisée" });
  }

  try {
    // 1) Authentification OBLIGATOIRE : le virement exige un compte, sans exception invité.
    const authorization = req.headers.authorization;
    const match = typeof authorization === "string" && /^Bearer ([^\s]+)$/i.exec(authorization);
    if (!match) {
      return res.status(401).json({ ok: false, error: "Un compte est nécessaire pour payer par virement. Connectez-vous ou créez votre compte." });
    }
    let authResult;
    try {
      authResult = await supabaseAdmin.auth.getUser(match[1]);
    } catch (authCatchErr) {
      console.error("[checkout-transfer] erreur auth.getUser :", authCatchErr && authCatchErr.message, authCatchErr && authCatchErr.stack);
      return res.status(503).json({ ok: false, error: "Vérification de connexion indisponible. Réessayez." });
    }
    if (authResult.error) {
      console.error("[checkout-transfer] authResult.error :", authResult.error.message, "status:", authResult.error.status);
      const status = Number(authResult.error.status);
      const unavailable = !status || status >= 500 || status === 429;
      return res.status(unavailable ? 503 : 401).json({
        ok: false,
        error: unavailable ? "Vérification de connexion indisponible. Réessayez." : "Session expirée ou invalide. Reconnectez-vous.",
      });
    }
    const checkoutUser = authResult.data && authResult.data.user;
    if (!checkoutUser || !checkoutUser.id || !checkoutUser.email) {
      return res.status(401).json({ ok: false, error: "Reconnectez-vous avant de payer." });
    }

    const { items, promoCode, shipping, idempotencyKey, action } = req.body || {};
    res.setHeader("Cache-Control", "no-store");
    if (!validTransferKey(idempotencyKey) || (action != null && action !== "recover")) {
      return res.status(400).json({ok:false,code:"INVALID_IDEMPOTENCY_KEY",error:"Tentative de commande invalide. Rechargez la page."});
    }
    const key = idempotencyKey.toLowerCase();
    const lookup = async retire => {
      const {data,error} = await supabaseAdmin.rpc("mp3_transfer_attempt", {p_user_id:checkoutUser.id,p_key:key,p_retire:retire});
      if (error || !["found","missing","retired"].includes(data?.state)) return null;
      return data;
    };
    const replay = row => res.status(200).json({ok:true,orderId:row.order_id,total:row.total,dueAt:row.due_at,status:row.status,isTest:row.is_test,replayed:true});
    const unavailableAttempt = () => res.status(503).json({ok:false,error:"Vérification de la commande indisponible. Réessayez sans changer de tentative."});
    const conflict = code => res.status(409).json({ok:false,code,error:errorForCode(code).message});
    if (action === "recover") {
      const previous = await lookup(true);
      if (!previous || previous.state === "missing") return unavailableAttempt();
      return previous.state === "found" ? replay(previous) : res.status(200).json({ok:true,retired:true});
    }

    if (!Array.isArray(items) || items.length === 0) {
      return res.status(400).json({ ok: false, error: "panier vide" });
    }
    if (!shipping || typeof shipping !== "object") {
      return res.status(400).json({ ok: false, error: "adresse de livraison manquante" });
    }

    // 2) Relit les vrais produits en base (jamais les prix envoyes par le navigateur)
    const checked = validateTransferCart(items);
    if (!checked.ok) { const {status,message}=errorForCode(checked.code); return res.status(status).json({ok:false,error:message,code:checked.code}); }
    if (Array.isArray(shipping) || (promoCode != null && typeof promoCode !== "string")) {
      return res.status(400).json({ok:false,error:"Données de commande invalides."});
    }
    const fingerprint = createHash("sha256").update(key + "\n" + transferIntent(checked.items,promoCode,shipping)).digest("hex");
    const previous = await lookup(false);
    if (!previous) return unavailableAttempt();
    if (previous.state === "retired") return conflict("IDEMPOTENCY_RETIRED");
    if (previous.state === "found") return previous.fingerprint === fingerprint ? replay(previous) : conflict("IDEMPOTENCY_CONFLICT");
    const ids = checked.items.map(it => it.id);
    const { data: productsRows, error: prodErr } = await supabase
      .from("products")
      .select("id, name, price, promo_price, stock, active, is_unique")
      .in("id", ids)
      .eq("active", true);

    if (prodErr) {
      return res.status(500).json({ ok: false, error: "impossible de lire le catalogue" });
    }

    const built = buildTransferLines(checked.items, productsRows);
    if (!built.ok) { const {status,message}=errorForCode(built.code); return res.status(status).json({ok:false,error:message,code:built.code,...(built.productIds ? {productIds:built.productIds}: {})}); }
    const lines = built.lines;
    // MP3-4c: never fall back to default financial settings at checkout.
    const unavailable = () => res.status(503).json({ ok: false, error: "Le paiement est temporairement indisponible." });
    if (!validPrices(productsRows)) return unavailable();
    if (promoCode != null && typeof promoCode !== "string") {
      return res.status(400).json({ ok: false, error: "Code promotionnel invalide." });
    }
    const normalizedPromoCode = (promoCode || "").trim().toUpperCase();
    let promo = null;
    if (normalizedPromoCode) {
      const { data: promoRow, error: promoErr } = await supabase.from("promo_codes")
        .select("code, type, value, active, starts_at, ends_at")
        .eq("code", normalizedPromoCode).eq("active", true).maybeSingle();
      if (promoErr) return unavailable();
      if (!validPromo(promoRow)) {
        return res.status(409).json({ ok: false, error: "Ce code promotionnel n’est plus valide." });
      }
      promo = promoRow;
    }
    const { data: settingsRows, error: shippingErr } = await supabase.from(SITE_SETTINGS_TABLE)
      .select("key, value").in("key", [SHIPPING_KEY]);
    const shippingCfg = (settingsRows || []).find(r => r.key === SHIPPING_KEY)?.value;
    if (shippingErr || !validShipping(shippingCfg)) return unavailable();
    const totals = computeTotals(lines, promo, shippingCfg);
    if (!validTotals(totals)) return unavailable();

    // 7) Construit le tableau d'items au format attendu par create_transfer_order
    //    (unit_price doit matcher le regex '^[0-9]{1,6}(\.[0-9]{1,2})?$' cote SQL)
    const rpcItems = lines.map((l) => ({
      product_id: l.product.id,
      qty: l.qty,
      unit_price: effectivePrice(l.product).toFixed(2),
    }));

    // MP7-2c-3: server-side configuration, no banking details in response.
    const { data: modeRows, error: modeErr } = await supabaseAdmin.from(SITE_SETTINGS_TABLE).select("key, value").in("key", ["production_mode", "payment_methods", "bank_transfer", "bank_transfer_test"]);
    const cfg = Object.fromEntries((modeRows || []).map(r => [r.key, r.value]));
    const decision = validateTransferCheckout({mode: cfg.production_mode, paymentMethods: cfg.payment_methods, commercial: cfg.bank_transfer, testBank: cfg.bank_transfer_test, environment: process.env.ZENORIA_ENV, vercelEnv: process.env.VERCEL_ENV, readError: Boolean(modeErr)});
    if (!decision.ok) return res.status(["METHOD_DISABLED", "ENVIRONMENT_BLOCKED"].includes(decision.code) ? 403 : 503).json({ok:false,error:"Le paiement par virement est momentanément indisponible. Merci de réessayer plus tard ou de nous contacter."});
    const isTest = decision.isTest;

    // 8) Appelle la fonction SQL atomique (service_role, verifie tout en interne :
    //    prix, plafond, reservation des pieces uniques, historique)
    const { data: rpcResult, error: rpcError } = await supabaseAdmin.rpc("mp3_create_transfer_once", {
      p_key: key,
      p_fingerprint: fingerprint,
      p_user_id: checkoutUser.id,
      p_email: checkoutUser.email,
      p_items: rpcItems,
      p_subtotal: totals.subtotal,
      p_discount: totals.discount,
      p_shipping: totals.shipping,
      p_total: totals.total,
      p_promo_code: normalizedPromoCode || null,
      p_ship_name: String(shipping.fullName || "").trim(),
      p_ship_line1: String(shipping.line1 || "").trim(),
      p_ship_line2: shipping.line2 ? String(shipping.line2).trim() : null,
      p_ship_postal: String(shipping.postalCode || "").trim(),
      p_ship_city: String(shipping.city || "").trim(),
      p_ship_phone: shipping.phone ? String(shipping.phone).trim() : null,
      p_is_test: isTest,
    });

    if (rpcError) {
      // ZENORIA_STEP3B_V1 : code d'erreur de la fonction SQL (ex. « PIECE_UNAVAILABLE:18,21 ») ; les codes inconnus sont journalisés (code seulement, sans donnée personnelle)
      const rawMessage = String(rpcError.message || "");
      const { status, message } = errorForCode(rawMessage);
      const errorCode = rawMessage.split(":")[0].trim();
      const body = { ok: false, error: message };
      if (errorCode.startsWith("IDEMPOTENCY_")) body.code = errorCode;
      if (["PIECE_UNAVAILABLE", "STOCK_UNAVAILABLE", "PRODUCT_UNAVAILABLE"].includes(errorCode)) {
        body.code = errorCode;
        body.productIds = (rawMessage.split(":")[1] || "").split(",").map((s) => Number(s.trim())).filter((n) => Number.isFinite(n) && n > 0);
      }
      if (status >= 500) {
        console.error("[checkout-transfer] échec de create_transfer_order :", errorCode.slice(0, 80) || "(sans code)", rpcError.code || "");
      }
      return res.status(status).json(body);
    }

    if (rpcResult?.replayed === true) return replay(rpcResult);
    return res.status(200).json({
      ok: true,
      orderId: rpcResult.order_id,
      total: rpcResult.total,
      dueAt: rpcResult.due_at,
    });
  } catch (err) {
    console.error("[checkout-transfer]", err && err.message ? err.message : err);
    return res.status(500).json({ ok: false, error: "erreur lors de la création de la commande" });
  }
}