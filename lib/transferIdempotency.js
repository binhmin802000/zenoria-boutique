const uuid = /^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;
export const validTransferKey = k => typeof k === 'string' && uuid.test(k);
export const attemptSlot = userId => 'zenoria_transfer_v1:' + userId;
export function readAttempt(storage, userId) {
  const raw = storage.getItem(attemptSlot(userId));
  if (raw === null) return null;
  const value = JSON.parse(raw);
  if (!validTransferKey(value?.key) || !/^[0-9a-f]{64}$/.test(value?.fingerprint)) throw new Error('TRANSFER_STORAGE_INVALID');
  return value;
}
export function transferIntent(items, promoCode, shipping) {
  const text = x => String(x || '').trim();
  return JSON.stringify({v:1,items:items.map(({id,qty})=>[id,qty]).sort((a,b)=>a[0]-b[0]),promoCode:text(promoCode).toUpperCase(),shipping:['fullName','line1','line2','postalCode','city','phone'].map(k=>text(shipping[k]))});
}
export async function prepareAttempt(storage,userId,intent,cryptoApi=globalThis.crypto) {
  const previous=readAttempt(storage,userId);
  const key=previous?.key || cryptoApi.randomUUID();
  const bytes=await cryptoApi.subtle.digest('SHA-256',new TextEncoder().encode(key+'\n'+intent));
  const fingerprint=Array.from(new Uint8Array(bytes),b=>b.toString(16).padStart(2,'0')).join('');
  if(previous) return {key,changed:previous.fingerprint!==fingerprint};
  if (readAttempt(storage,userId)) return prepareAttempt(storage,userId,intent,cryptoApi);
  storage.setItem(attemptSlot(userId),JSON.stringify({key,fingerprint}));
  return {key,changed:false};
}
export function forgetAttempt(storage,userId,key) {
  if(readAttempt(storage,userId)?.key===key) storage.removeItem(attemptSlot(userId));
}
