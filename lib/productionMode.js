// MP1: pure server-side decision; no I/O and no secrets returned.
export function decideProductionMode({ mode, environment, vercelEnv, paymentMethods, method, stripeKey, readError = false } = {}) {
  const deny = (code) => ({ allowed: false, code });
  if (readError || !mode || typeof mode.enabled !== "boolean" || Object.keys(mode).length !== 1) return deny("MODE_UNAVAILABLE");
  if (!paymentMethods || typeof paymentMethods.stripe_enabled !== "boolean" || typeof paymentMethods.transfer_enabled !== "boolean") return deny("PAYMENT_CONFIG_INVALID");
  if (method !== "card" && method !== "transfer") return deny("METHOD_INVALID");
  if (!(method === "card" ? paymentMethods.stripe_enabled : paymentMethods.transfer_enabled)) return deny("METHOD_DISABLED");
  // MP1 authorizes only Vercel Production; future commercial Workers requires explicit integration.
  const commercial = environment === "production" && vercelEnv === "production";
  if (mode.enabled && !commercial) return deny("ENVIRONMENT_BLOCKED");
  if (method === "card") {
    const key = typeof stripeKey === "string" ? stripeKey : "";
    const live = /^sk_live_[A-Za-z0-9]+$/.test(key);
    const test = /^sk_test_[A-Za-z0-9]+$/.test(key);
    if (mode.enabled ? !live : !test) return deny("STRIPE_MODE_MISMATCH");
  }
  return { allowed: true, isTest: !mode.enabled };
}
