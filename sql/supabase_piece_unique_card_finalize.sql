-- ZENORIA - Lot 4A-0
-- Finalisation atomique d'un paiement Stripe pour une commande existante.
-- PREPARATION UNIQUEMENT : ne pas executer ce fichier sans validation.

create or replace function public.finalize_card_payment(
  p_order_id bigint,
  p_guest_email text,
  p_stripe_payment_intent text,
  p_shipping_full_name text,
  p_shipping_address_line1 text,
  p_shipping_address_line2 text,
  p_shipping_postal_code text,
  p_shipping_city text,
  p_shipping_country text,
  p_shipping_phone text,
  p_paid_at timestamptz
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_order public.orders%rowtype;
  v_piece_result jsonb;
  v_conflicts jsonb;
begin
  -- Verrouille la commande pendant toute la transition.
  select *
    into v_order
    from public.orders
   where id = p_order_id
   for update;

  if not found then
    raise exception 'ORDER_NOT_FOUND';
  end if;

  -- Idempotence : un webhook Stripe peut etre renvoye.
  if v_order.status in ('paid', 'shipped', 'delivered', 'refunded') then
    return jsonb_build_object(
      'ok', true,
      'already_paid', true,
      'order_id', p_order_id
    );
  end if;

  if v_order.status <> 'pending' then
    raise exception 'ORDER_STATE:%', v_order.status;
  end if;

  if v_order.payment_method <> 'card' then
    raise exception 'PAYMENT_METHOD:%', v_order.payment_method;
  end if;

  -- La fonction existante transforme les reservations actives des
  -- pieces uniques en "consumed". Pour les produits classiques,
  -- elle ne fait rien.
  v_piece_result := public.consume_order_pieces(p_order_id);
  v_conflicts := coalesce(v_piece_result -> 'conflicts', '[]'::jsonb);

  if jsonb_array_length(v_conflicts) > 0 then
    raise exception 'PIECE_CONFLICT:%', v_conflicts::text;
  end if;

  update public.orders
     set status = 'paid',
         guest_email = p_guest_email,
         stripe_payment_intent = p_stripe_payment_intent,
         shipping_full_name = p_shipping_full_name,
         shipping_address_line1 = p_shipping_address_line1,
         shipping_address_line2 = p_shipping_address_line2,
         shipping_postal_code = p_shipping_postal_code,
         shipping_city = p_shipping_city,
         shipping_country = coalesce(nullif(p_shipping_country, ''), 'France'),
         shipping_phone = p_shipping_phone,
         paid_at = coalesce(p_paid_at, now())
   where id = p_order_id;

  insert into public.order_status_history (
    order_id,
    status,
    note
  )
  values (
    p_order_id,
    'paid',
    'Paiement confirme par Stripe (webhook)'
  );

  return jsonb_build_object(
    'ok', true,
    'already_paid', false,
    'order_id', p_order_id,
    'pieces', v_piece_result
  );
end;
$$;

-- Fonction exclusivement serveur : le webhook utilise le client service_role.
revoke all on function public.finalize_card_payment(
  bigint, text, text, text, text, text, text, text, text, text, timestamptz
) from public;

revoke all on function public.finalize_card_payment(
  bigint, text, text, text, text, text, text, text, text, text, timestamptz
) from anon;

revoke all on function public.finalize_card_payment(
  bigint, text, text, text, text, text, text, text, text, text, timestamptz
) from authenticated;

grant execute on function public.finalize_card_payment(
  bigint, text, text, text, text, text, text, text, text, text, timestamptz
) to service_role;
