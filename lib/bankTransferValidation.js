// MP7-2c-1: strict checkout validation, using the existing IBAN validator.
import { isTransferReady, isValidBic } from "./paymentSettings.js";
import { resolveBankTransferForOrder } from "./bankTransferMode.js";
import { decideProductionMode } from "./productionMode.js";
export function validateTransferCheckout({mode, environment, vercelEnv, paymentMethods, commercial, testBank, readError=false}={}) {
 const decision=decideProductionMode({mode,environment,vercelEnv,paymentMethods,method:"transfer",readError});
 if(!decision.allowed) return {ok:false,code:decision.code};
 const result=resolveBankTransferForOrder({isTest:decision.isTest,commercial,testBank,readError,validateCommercial:b=>typeof b.beneficiary==="string" && typeof b.iban==="string" && (b.bic===undefined || b.bic==="" || (typeof b.bic==="string" && isValidBic(b.bic))) && isTransferReady(b)});
 if(!result.ok) return result;
 // No banking details in checkout result: instructions are served by the authorized RPC.
 return {ok:true,isTest:decision.isTest,delay_days:result.bank.delay_days,grace_days:result.bank.grace_days};
}
