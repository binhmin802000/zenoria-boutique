// MP7-2b: additive pure helper. No database or payment side effects.
export const BANK_TRANSFER_TEST_KEY = "bank_transfer_test";
export const TEST_BANK = Object.freeze({beneficiary:"ZENORIA TEST",iban:"TEST-NON-UTILISABLE",bic:""});
export function parseBankTransferTest(value) {
  if (!value || typeof value !== "object" || Array.isArray(value) || Object.keys(value).length !== 3) return null;
  return Object.keys(TEST_BANK).every(k => Object.prototype.hasOwnProperty.call(value,k) && value[k] === TEST_BANK[k]) ? {...TEST_BANK} : null;
}
export function isTestTransferReady(value) { return parseBankTransferTest(value) !== null; }
export function resolveBankTransferForOrder({isTest, commercial, testBank, validateCommercial, readError=false}={}) {
  const deny=code=>({ok:false,code});
  if(readError || typeof isTest !== "boolean") return deny("BANK_CONFIG_UNAVAILABLE");
  if(!commercial || !Number.isInteger(commercial.delay_days) || commercial.delay_days<1 || commercial.delay_days>60) return deny("BANK_DELAY_INVALID");
  const grace= commercial.grace_days === undefined ? 2 : commercial.grace_days;
  if(!Number.isInteger(grace)||grace<0||grace>30) return deny("BANK_GRACE_INVALID");
  const bank=isTest ? parseBankTransferTest(testBank) : commercial;
  if(!bank || (!isTest && (typeof validateCommercial!=="function" || bank.iban===TEST_BANK.iban || !validateCommercial(bank)))) return deny("BANK_NOT_READY");
  return {ok:true,bank:{beneficiary:bank.beneficiary,iban:bank.iban,bic:bank.bic||"",delay_days:commercial.delay_days,grace_days:grace}};
}
