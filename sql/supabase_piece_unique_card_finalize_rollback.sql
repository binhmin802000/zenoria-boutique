-- ZENORIA - Lot 4A-0
-- Rollback de la fonction atomique de finalisation Stripe.
-- Ne modifie ni les commandes ni les reservations existantes.

drop function if exists public.finalize_card_payment(
  bigint, text, text, text, text, text, text, text, text, text, timestamptz
);
