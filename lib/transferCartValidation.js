// MP3-4b: validate without silently changing the cart.
export function validateTransferCart(items) {
  if (!Array.isArray(items) || !items.length || items.length > 50) return {ok:false,code:"INVALID_ITEMS"};
  const seen = new Set(), normalized = [];
  for (const item of items) {
    if (!item || typeof item !== "object" || Array.isArray(item)) return {ok:false,code:"INVALID_ITEMS"};
    const {id,qty} = item;
    if (!Number.isSafeInteger(id) || id <= 0 || seen.has(id)) return {ok:false,code:"INVALID_ITEMS"};
    if (!Number.isSafeInteger(qty) || qty < 1 || qty > 999) return {ok:false,code:"INVALID_QTY"};
    seen.add(id); normalized.push({id,qty});
  }
  return {ok:true,items:normalized};
}
export function buildTransferLines(items, rows) {
  const byId = new Map((rows || []).map(p => [Number(p.id),p]));
  const lines = [];
  for (const {id,qty} of items) {
    const row = byId.get(id);
    if (!row || row.active !== true) return {ok:false,code:"PRODUCT_UNAVAILABLE",productIds:[id]};
    if (row.is_unique === true && qty !== 1) return {ok:false,code:"UNIQUE_QTY",productIds:[id]};
    lines.push({product:{id:row.id,name:row.name,price:Number(row.price),promoPrice:row.promo_price == null ? null : Number(row.promo_price),isUnique:row.is_unique === true},qty});
  }
  if (items.reduce((sum,i)=>sum+i.qty,0)>2) return {ok:false,code:"TRANSFER_CAP"};
  return {ok:true,lines};
}
