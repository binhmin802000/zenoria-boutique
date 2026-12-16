// MP7: preserve the existing caller signature; the server owns the current values.
import { supabase } from "@/lib/supabase";
export class TransferNotReadyError extends Error {}
export async function setPaymentMethod(currentMethods, savedBank, field, next) {
 if (!["stripe_enabled", "transfer_enabled"].includes(field) || typeof next !== "boolean") throw new Error("INVALID_PAYMENT_SWITCH");
 const {data,error}=await supabase.rpc("admin_set_payment_method",{p_field:field,p_enabled:next});
 if(error){if(error.message?.includes("TRANSFER_NOT_READY")) throw new TransferNotReadyError("Coordonnees bancaires du mode actif incompletes ou invalides."); throw error;}
 if(!data || typeof data.stripe_enabled!=="boolean" || typeof data.transfer_enabled!=="boolean") throw new Error("PAYMENT_CONFIG_INVALID");
 return data;
}
