// MP3-4c: validate inputs and outputs, without duplicating computeTotals.
const cents = n => Math.round(n * 100);
export function money(n) {
  return typeof n === "number" && Number.isFinite(n) && n >= 0 &&
    Number.isSafeInteger(cents(n)) && Math.abs(n * 100 - cents(n)) < 1e-6;
}
const unitPrice = n => money(n) && n <= 999999.99; // SQL unit_price accepts six integer digits.
export function validPrices(rows) {
  return Array.isArray(rows) && rows.length > 0 && rows.every(p => p &&
    unitPrice(p.price) && (p.promo_price == null || unitPrice(p.promo_price)));
}
export function validShipping(v) {
  return !!v && typeof v === "object" && !Array.isArray(v) && typeof v.enabled === "boolean" &&
    Number.isInteger(v.threshold) && v.threshold >= 1 && v.threshold <= 1000 &&
    money(v.fee) && v.fee >= 0.5 && v.fee <= 50;
}
export function validPromo(p, now = Date.now()) {
  if (!p || p.active !== true || !Number.isFinite(now)) return false;
  const start = p.starts_at == null ? -Infinity : typeof p.starts_at === "string" ? Date.parse(p.starts_at) : NaN;
  const end = p.ends_at == null ? Infinity : typeof p.ends_at === "string" ? Date.parse(p.ends_at) : NaN;
  if (!(start <= now && now < end)) return false;
  if (p.type === "shipping") return true; // Legacy type, no financial effect.
  if (p.type === "percent") return typeof p.value === "number" && Number.isFinite(p.value) && p.value >= 0 && p.value <= 100;
  return p.type === "fixed" && money(p.value);
}
export function validTotals(t) {
  return !!t && [t.subtotal, t.discount, t.shipping, t.total].every(money) &&
    t.discount <= t.subtotal && t.total >= 0.5 &&
    cents(t.total) === cents(t.subtotal) - cents(t.discount) + cents(t.shipping);
}
