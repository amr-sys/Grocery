-- Migration 005: Read-Only Anonymized Recommendation & Popular Products RPCs
-- Safe, additive migration. Does NOT weaken or modify existing RLS on orders or order_items.
--
-- Order Eligibility Decision:
--   Eligible orders are all placed orders with `order_status <> 'cancelled'`
--   (i.e. 'pending', 'confirmed', 'preparing', 'out_for_delivery', 'delivered').
--   Rationale: `place_order` creates valid completed checkouts with initial status
--   'pending' and no admin status-progression workflow exists yet in the app.
--   Items in `public.cart_items` are never counted as completed purchases, and
--   `order_items` rows with NULL `product_id` are excluded.

CREATE INDEX IF NOT EXISTS orders_eligible_created_at_idx
  ON public.orders (created_at DESC)
  WHERE order_status <> 'cancelled';

-- 1. RPC: get_recommendation_baskets(p_max_orders)
--    Returns strictly anonymized (basket_id, product_id) pairs from eligible orders
--    for Dart-side Apriori association rule mining. Zero PII or user_id is returned.
CREATE OR REPLACE FUNCTION public.get_recommendation_baskets(
  p_max_orders integer DEFAULT 1000
)
RETURNS TABLE (
  basket_id uuid,
  product_id bigint
)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_user_id uuid := auth.uid();
  v_limit integer := LEAST(GREATEST(COALESCE(p_max_orders, 1000), 1), 5000);
BEGIN
  IF v_user_id IS NULL THEN
    RAISE EXCEPTION 'AUTH_REQUIRED: Please sign in to load recommendations.'
      USING ERRCODE = '42501';
  END IF;

  RETURN QUERY
  WITH recent_eligible_orders AS (
    SELECT o.id
    FROM public.orders o
    WHERE o.order_status <> 'cancelled'
      AND EXISTS (
        SELECT 1
        FROM public.order_items oi_check
        WHERE oi_check.order_id = o.id
          AND oi_check.product_id IS NOT NULL
      )
    ORDER BY o.created_at DESC
    LIMIT v_limit
  )
  SELECT DISTINCT
    reo.id AS basket_id,
    oi.product_id
  FROM recent_eligible_orders reo
  JOIN public.order_items oi ON oi.order_id = reo.id
  WHERE oi.product_id IS NOT NULL
  ORDER BY reo.id, oi.product_id;
END;
$$;

-- 2. RPC: get_popular_products(p_limit)
--    Returns globally best-selling in-stock product IDs ranked by SUM(order_items.quantity)
--    across eligible non-cancelled orders. Used strictly as new-user fallback.
CREATE OR REPLACE FUNCTION public.get_popular_products(
  p_limit integer DEFAULT 10
)
RETURNS TABLE (
  product_id bigint,
  total_units_sold bigint,
  order_count bigint
)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_user_id uuid := auth.uid();
  v_limit integer := LEAST(GREATEST(COALESCE(p_limit, 10), 1), 50);
BEGIN
  IF v_user_id IS NULL THEN
    RAISE EXCEPTION 'AUTH_REQUIRED: Please sign in to load popular products.'
      USING ERRCODE = '42501';
  END IF;

  RETURN QUERY
  SELECT
    oi.product_id,
    SUM(oi.quantity)::bigint AS total_units_sold,
    COUNT(DISTINCT oi.order_id)::bigint AS order_count
  FROM public.order_items oi
  JOIN public.orders o ON o.id = oi.order_id
  JOIN public."Products" p ON p.id = oi.product_id
  WHERE o.order_status <> 'cancelled'
    AND oi.product_id IS NOT NULL
    AND COALESCE(p."Quantity", 0) > 0
  GROUP BY oi.product_id
  ORDER BY total_units_sold DESC, order_count DESC, oi.product_id ASC
  LIMIT v_limit;
END;
$$;

-- 3. Restrict execution strictly to authenticated users
REVOKE ALL ON FUNCTION public.get_recommendation_baskets(integer) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_recommendation_baskets(integer) TO authenticated;

REVOKE ALL ON FUNCTION public.get_popular_products(integer) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_popular_products(integer) TO authenticated;

NOTIFY pgrst, 'reload schema';
