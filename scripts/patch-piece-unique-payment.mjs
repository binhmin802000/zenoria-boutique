// ZENORIA - Lot 4A-0 - patch checkout pieces uniques
// Usage: node scripts/patch-piece-unique-payment.mjs --dry-run
//        node scripts/patch-piece-unique-payment.mjs --apply
import fs from 'node:fs';
import path from 'node:path';

const apply = process.argv.includes('--apply');
const dryRun = process.argv.includes('--dry-run');
if (!apply && !dryRun) {
  console.error('Utilisez --dry-run ou --apply.');
  process.exit(2);
}

const file = path.join(process.cwd(), 'pages', 'api', 'checkout.js');
const original = fs.readFileSync(file, 'utf8');
const eol = original.includes('\r\n') ? '\r\n' : '\n';
let text = original;

function occurrences(haystack, needle) {
  let count = 0, pos = 0;
  while ((pos = haystack.indexOf(needle, pos)) !== -1) { count++; pos += needle.length; }
  return count;
}
function replaceOne(label, from, to) {
  const n = occurrences(text, from);
  if (n !== 1) throw new Error(`${label}: attendu 1 repere, trouve ${n}`);
  text = text.replace(from, to);
  console.log(`OK repere: ${label}`);
}

try {
  replaceOne(
    'select products + is_unique',
    '.select("id, name, price, promo_price, stock, active")',
    '.select("id, name, price, promo_price, stock, active, is_unique")'
  );

  replaceOne(
    'quantite unique serveur',
    '      const qty = Math.max(1, Math.min(10, Math.floor(Number(it.qty) || 1))); // meme plafond que le site',
    [
      '      const requestedQty = Math.floor(Number(it.qty) || 1);',
      '      if (row.is_unique === true && requestedQty !== 1) {',
      '        return res.status(400).json({ ok: false, error: `La piece unique « ${row.name} » est limitee a un seul exemplaire.` });',
      '      }',
      '      const qty = row.is_unique === true ? 1 : Math.max(1, Math.min(10, requestedQty));'
    ].join(eol)
  );

  replaceOne(
    'propagation isUnique',
    '            row.promo_price !== null && row.promo_price !== undefined ? Number(row.promo_price) : null,',
    [
      '            row.promo_price !== null && row.promo_price !== undefined ? Number(row.promo_price) : null,',
      '          isUnique: row.is_unique === true,'
    ].join(eol)
  );

  replaceOne(
    'marqueurs reservation avant pending',
    '    let pendingOrderId = null;',
    [
      '    const hasUniquePieces = lines.some((l) => l.product.isUnique === true);',
      '    const holdExpiresAt = new Date(Date.now() + (31 * 60 * 1000)).toISOString();',
      
      '    let pendingOrderId = null;',
      '    let uniquePiecesReserved = false;'
    ].join(eol)
  );

  replaceOne(
    'gestion pending + reservation',
    `      if (pendingErr) {${eol}        console.error("[checkout] échec création commande pending :", pendingErr.message);${eol}      } else {${eol}        pendingOrderId = pendingOrder.id;${eol}        const pendingItems = lines.map((l) => ({${eol}          order_id: pendingOrderId,${eol}          product_id: l.product.id,${eol}          product_name: l.product.name,${eol}          product_price: effectivePrice(l.product),${eol}          qty: l.qty,${eol}        }));${eol}        const { error: pendingItemsErr } = await supabaseAdmin.from("order_items").insert(pendingItems);${eol}        if (pendingItemsErr) {${eol}          console.error("[checkout] échec création order_items (pending) :", pendingItemsErr.message);${eol}        }${eol}      }`,
    `      if (pendingErr) {${eol}        console.error("[checkout] échec création commande pending :", pendingErr.message);${eol}        if (hasUniquePieces) return res.status(503).json({ ok: false, error: "Impossible de reserver cette piece pour le moment. Merci de reessayer." });${eol}      } else {${eol}        pendingOrderId = pendingOrder.id;${eol}        const pendingItems = lines.map((l) => ({${eol}          order_id: pendingOrderId,${eol}          product_id: l.product.id,${eol}          product_name: l.product.name,${eol}          product_price: effectivePrice(l.product),${eol}          qty: l.qty,${eol}        }));${eol}        const { error: pendingItemsErr } = await supabaseAdmin.from("order_items").insert(pendingItems);${eol}        if (pendingItemsErr) {${eol}          console.error("[checkout] échec création order_items (pending) :", pendingItemsErr.message);${eol}          if (hasUniquePieces) return res.status(503).json({ ok: false, error: "Impossible de reserver cette piece pour le moment. Merci de reessayer." });${eol}        } else if (hasUniquePieces) {${eol}          const { error: reserveErr } = await supabaseAdmin.rpc("reserve_order_pieces", {${eol}            p_order_id: pendingOrderId,${eol}            p_expires_at: holdExpiresAt,${eol}          });${eol}          if (reserveErr) {${eol}            const msg = String(reserveErr.message || "");${eol}            if (msg.includes("PIECE_UNAVAILABLE")) {${eol}              return res.status(409).json({ ok: false, error: "Cette piece unique vient d'etre reservee par une autre cliente." });${eol}            }${eol}            console.error("[checkout] échec reservation piece unique :", reserveErr.message);${eol}            return res.status(503).json({ ok: false, error: "Impossible de reserver cette piece pour le moment. Merci de reessayer." });${eol}          }${eol}          uniquePiecesReserved = true;${eol}        }${eol}      }`
  );

  replaceOne(
    'expiration session Stripe 30 minutes',
    `      mode: "payment",${eol}      line_items: stripeLineItems,`,
    `      mode: "payment",${eol}      line_items: stripeLineItems,${eol}      expires_at: Math.floor(Date.now() / 1000) + (30 * 60),`
  );

  replaceOne(
    'creation Stripe protegee',
    '    const session = await stripe.checkout.sessions.create(sessionParams);',
    [
      '    let session;',
      '    try {',
      '      session = await stripe.checkout.sessions.create(sessionParams);',
      '    } catch (stripeErr) {',
      '      if (uniquePiecesReserved && pendingOrderId) {',
      '        const { error: releaseErr } = await supabaseAdmin.rpc("release_order_pieces", { p_order_id: pendingOrderId, p_reason: "payment_failed" });',
      '        if (releaseErr) console.error("[checkout] échec liberation apres erreur Stripe :", releaseErr.message);',
      '      }',
      '      throw stripeErr;',
      '    }'
    ].join(eol)
  );

  replaceOne(
    'liaison session Stripe',
    `      if (linkErr) {${eol}        console.error("[checkout] échec liaison stripe_session_id :", linkErr.message);${eol}      }`,
    `      if (linkErr) {${eol}        console.error("[checkout] échec liaison stripe_session_id :", linkErr.message);${eol}        if (hasUniquePieces) {${eol}          try { await stripe.checkout.sessions.expire(session.id); } catch (expireErr) { console.error("[checkout] échec expiration session Stripe :", expireErr && expireErr.message ? expireErr.message : expireErr); }${eol}          if (uniquePiecesReserved) {${eol}            const { error: releaseErr } = await supabaseAdmin.rpc("release_order_pieces", { p_order_id: pendingOrderId, p_reason: "payment_failed" });${eol}            if (releaseErr) console.error("[checkout] échec liberation apres liaison Stripe :", releaseErr.message);${eol}          }${eol}          return res.status(503).json({ ok: false, error: "Impossible de finaliser la reservation pour le moment. Merci de reessayer." });${eol}        }${eol}      }`
  );

  if (text === original) throw new Error('Aucune modification produite.');
  console.log(`Mode: ${dryRun ? 'DRY-RUN' : 'APPLY'}`);
  console.log('Tous les reperes sont conformes.');
  console.log('Modifications preparees: is_unique, qty=1 serveur, reservation 30 min, expires_at Stripe, release/expire sur echec.');
  if (dryRun) {
    console.log('VERIFICATION SEULE : aucun fichier modifie.');
  } else {
    fs.writeFileSync(file, text, 'utf8');
    console.log(`Fichier modifie: ${path.relative(process.cwd(), file)}`);
  }
} catch (err) {
  console.error(`ECHEC: ${err.message}`);
  console.error('Aucune ecriture effectuee.');
  process.exit(1);
}
