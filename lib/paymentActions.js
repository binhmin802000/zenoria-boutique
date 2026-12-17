// MP7: preserve the existing caller signature; the server owns the current values.
import { supabase } from "@/lib/supabase";
export class TransferNotReadyError extends Error {}
export const CARD_LOCKED_MESSAGE = "La carte bancaire ne peut pas être activée en mode Production tant que Stripe Production n'est pas branché.";
export async function setPaymentMethod(currentMethods, savedBank, field, next) {
 if (!["stripe_enabled", "transfer_enabled"].includes(field) || typeof next !== "boolean") throw new Error("INVALID_PAYMENT_SWITCH");
 const {data,error}=await supabase.rpc("admin_set_payment_method",{p_field:field,p_enabled:next});
 if(error){if(error.message?.includes("TRANSFER_NOT_READY")) throw new TransferNotReadyError("Coordonnees bancaires du mode actif incompletes ou invalides.");
 // ZENORIA_O3_VERROU_CARTE : refus du verrou base (mode Production actif, cle Stripe de test)
 if(error.message?.includes("CARD_REQUIRES_STRIPE_PRODUCTION")) throw new Error(CARD_LOCKED_MESSAGE); throw error;}
 if(!data || typeof data.stripe_enabled!=="boolean" || typeof data.transfer_enabled!=="boolean") throw new Error("PAYMENT_CONFIG_INVALID");
 return data;
}
