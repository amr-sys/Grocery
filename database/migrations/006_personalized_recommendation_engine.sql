-- Migration 006: Personalized Market Basket Analysis Recommendation Engine
-- Safe, additive migration. Preserves all existing tables, RLS, cart RPCs, and checkout behavior.
--
-- Components added:
--   1. public.user_purchase_history   (strictly per-user RLS via auth.uid())
--   2. public.product_sales_stats     (global non-PII product sales counts)
--   3. public.product_co_occurrences  (canonical pairwise co-occurrence counts across eligible orders)
--   4. public.association_rules       (directional MBA rules with support, confidence, lift)
--   5. private.recompute_recommendation_stats(p_user_id uuid)
--   6. private.handle_order_recommendation_sync() + trigger on public.orders (UPDATE status / DELETE)
--   7. Updated public.place_order(...) to automatically refresh recommendation stats on every order
--   8. public.get_personalized_recommendations(p_cart_product_ids bigint[], p_limit integer)
--   9. Updated public.get_popular_products(p_limit integer) to read from public.product_sales_stats
--
-- Eligible orders: order_status <> 'cancelled' (same convention as Migration 005).

-- ============================================================================
-- 1. Tables
-- ============================================================================

CREATE TABLE IF NOT EXISTS public.user_purchase_history (
  user_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  product_id bigint NOT NULL REFERENCES public."Products"(id) ON DELETE CASCADE,
  total_quantity bigint NOT NULL DEFAULT 0 CHECK (total_quantity >= 0),
  order_count bigint NOT NULL DEFAULT 0 CHECK (order_count >= 0),
  last_purchased_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (user_id, product_id)
);

CREATE INDEX IF NOT EXISTS user_purchase_history_user_rank_idx
  ON public.user_purchase_history (user_id, order_count DESC, last_purchased_at DESC);

CREATE TABLE IF NOT EXISTS public.product_sales_stats (
  product_id bigint PRIMARY KEY REFERENCES public."Products"(id) ON DELETE CASCADE,
  total_units_sold bigint NOT NULL DEFAULT 0 CHECK (total_units_sold >= 0),
  order_count bigint NOT NULL DEFAULT 0 CHECK (order_count >= 0),
  updated_at timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS product_sales_stats_units_idx
  ON public.product_sales_stats (total_units_sold DESC, order_count DESC, product_id ASC);

CREATE TABLE IF NOT EXISTS public.product_co_occurrences (
  product_a_id bigint NOT NULL REFERENCES public."Products"(id) ON DELETE CASCADE,
  product_b_id bigint NOT NULL REFERENCES public."Products"(id) ON DELETE CASCADE,
  co_occurrence_count bigint NOT NULL DEFAULT 0 CHECK (co_occurrence_count >= 0),
  updated_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (product_a_id, product_b_id),
  CHECK (product_a_id < product_b_id)
);

CREATE INDEX IF NOT EXISTS product_co_occurrences_b_idx
  ON public.product_co_occurrences (product_b_id, co_occurrence_count DESC);

CREATE TABLE IF NOT EXISTS public.association_rules (
  antecedent_product_id bigint NOT NULL REFERENCES public."Products"(id) ON DELETE CASCADE,
  consequent_product_id bigint NOT NULL REFERENCES public."Products"(id) ON DELETE CASCADE,
  support_count bigint NOT NULL CHECK (support_count >= 0),
  support double precision NOT NULL CHECK (support >= 0),
  confidence double precision NOT NULL CHECK (confidence >= 0),
  lift double precision NOT NULL CHECK (lift >= 0),
  updated_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (antecedent_product_id, consequent_product_id),
  CHECK (antecedent_product_id <> consequent_product_id)
);

CREATE INDEX IF NOT EXISTS association_rules_antecedent_rank_idx
  ON public.association_rules (antecedent_product_id, confidence DESC, lift DESC, support DESC);

-- ============================================================================
-- 2. Row Level Security & Least-Privilege Grants
-- ============================================================================

ALTER TABLE public.user_purchase_history ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.product_sales_stats ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.product_co_occurrences ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.association_rules ENABLE ROW LEVEL SECURITY;

REVOKE ALL ON TABLE public.user_purchase_history FROM PUBLIC, anon, authenticated;
GRANT SELECT ON TABLE public.user_purchase_history TO authenticated;

REVOKE ALL ON TABLE public.product_sales_stats FROM PUBLIC, anon, authenticated;
GRANT SELECT ON TABLE public.product_sales_stats TO authenticated;

REVOKE ALL ON TABLE public.product_co_occurrences FROM PUBLIC, anon, authenticated;
GRANT SELECT ON TABLE public.product_co_occurrences TO authenticated;

REVOKE ALL ON TABLE public.association_rules FROM PUBLIC, anon, authenticated;
GRANT SELECT ON TABLE public.association_rules TO authenticated;

DROP POLICY IF EXISTS "Users can view their own purchase history" ON public.user_purchase_history;
CREATE POLICY "Users can view their own purchase history"
  ON public.user_purchase_history
  FOR SELECT
  TO authenticated
  USING ((SELECT auth.uid()) = user_id);

DROP POLICY IF EXISTS "Authenticated users can view product sales stats" ON public.product_sales_stats;
CREATE POLICY "Authenticated users can view product sales stats"
  ON public.product_sales_stats
  FOR SELECT
  TO authenticated
  USING (true);

DROP POLICY IF EXISTS "Authenticated users can view product co-occurrences" ON public.product_co_occurrences;
CREATE POLICY "Authenticated users can view product co-occurrences"
  ON public.product_co_occurrences
  FOR SELECT
  TO authenticated
  USING (true);

DROP POLICY IF EXISTS "Authenticated users can view association rules" ON public.association_rules;
CREATE POLICY "Authenticated users can view association rules"
  ON public.association_rules
  FOR SELECT
  TO authenticated
  USING (true);

-- ============================================================================
-- 3. Internal Recomputation Function & Trigger (private schema)
-- ============================================================================

CREATE OR REPLACE FUNCTION private.recompute_recommendation_stats(
  p_user_id uuid DEFAULT NULL
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_total_orders bigint := 0;
BEGIN
  -- Serialize concurrent rebuilds safely inside the transaction.
  PERFORM pg_advisory_xact_lock(hashtext('luxe_grocery_recommendation_stats'));

  -- A. Refresh user_purchase_history (scoped to p_user_id when provided, else all users)
  IF p_user_id IS NOT NULL THEN
    DELETE FROM public.user_purchase_history
    WHERE user_id = p_user_id;

    INSERT INTO public.user_purchase_history (
      user_id,
      product_id,
      total_quantity,
      order_count,
      last_purchased_at
    )
    SELECT
      o.user_id,
      oi.product_id,
      SUM(oi.quantity)::bigint AS total_quantity,
      COUNT(DISTINCT o.id)::bigint AS order_count,
      MAX(o.created_at) AS last_purchased_at
    FROM public.orders o
    JOIN public.order_items oi ON oi.order_id = o.id
    JOIN public."Products" p ON p.id = oi.product_id
    WHERE o.user_id = p_user_id
      AND o.order_status <> 'cancelled'
      AND oi.product_id IS NOT NULL
    GROUP BY o.user_id, oi.product_id;
  ELSE
    DELETE FROM public.user_purchase_history;

    INSERT INTO public.user_purchase_history (
      user_id,
      product_id,
      total_quantity,
      order_count,
      last_purchased_at
    )
    SELECT
      o.user_id,
      oi.product_id,
      SUM(oi.quantity)::bigint AS total_quantity,
      COUNT(DISTINCT o.id)::bigint AS order_count,
      MAX(o.created_at) AS last_purchased_at
    FROM public.orders o
    JOIN public.order_items oi ON oi.order_id = o.id
    JOIN public."Products" p ON p.id = oi.product_id
    WHERE o.order_status <> 'cancelled'
      AND oi.product_id IS NOT NULL
    GROUP BY o.user_id, oi.product_id;
  END IF;

  -- B. Rebuild global product_sales_stats from all eligible orders
  DELETE FROM public.product_sales_stats;

  INSERT INTO public.product_sales_stats (
    product_id,
    total_units_sold,
    order_count,
    updated_at
  )
  SELECT
    oi.product_id,
    SUM(oi.quantity)::bigint AS total_units_sold,
    COUNT(DISTINCT o.id)::bigint AS order_count,
    now()
  FROM public.orders o
  JOIN public.order_items oi ON oi.order_id = o.id
  JOIN public."Products" p ON p.id = oi.product_id
  WHERE o.order_status <> 'cancelled'
    AND oi.product_id IS NOT NULL
  GROUP BY oi.product_id;

  -- C. Rebuild canonical pairwise product_co_occurrences
  DELETE FROM public.product_co_occurrences;

  INSERT INTO public.product_co_occurrences (
    product_a_id,
    product_b_id,
    co_occurrence_count,
    updated_at
  )
  WITH order_products AS (
    SELECT DISTINCT o.id AS order_id, oi.product_id
    FROM public.orders o
    JOIN public.order_items oi ON oi.order_id = o.id
    JOIN public."Products" p ON p.id = oi.product_id
    WHERE o.order_status <> 'cancelled'
      AND oi.product_id IS NOT NULL
  )
  SELECT
    a.product_id AS product_a_id,
    b.product_id AS product_b_id,
    COUNT(DISTINCT a.order_id)::bigint AS co_occurrence_count,
    now()
  FROM order_products a
  JOIN order_products b
    ON a.order_id = b.order_id
   AND a.product_id < b.product_id
  GROUP BY a.product_id, b.product_id;

  -- D. Rebuild directional association_rules with real Support, Confidence, and Lift
  DELETE FROM public.association_rules;

  SELECT COUNT(DISTINCT o.id)::bigint
  INTO v_total_orders
  FROM public.orders o
  JOIN public.order_items oi ON oi.order_id = o.id
  JOIN public."Products" p ON p.id = oi.product_id
  WHERE o.order_status <> 'cancelled'
    AND oi.product_id IS NOT NULL;

  IF v_total_orders > 0 THEN
    INSERT INTO public.association_rules (
      antecedent_product_id,
      consequent_product_id,
      support_count,
      support,
      confidence,
      lift,
      updated_at
    )
    WITH directed_pairs AS (
      SELECT
        c.product_a_id AS antecedent_id,
        c.product_b_id AS consequent_id,
        c.co_occurrence_count AS support_count
      FROM public.product_co_occurrences c
      UNION ALL
      SELECT
        c.product_b_id AS antecedent_id,
        c.product_a_id AS consequent_id,
        c.co_occurrence_count AS support_count
      FROM public.product_co_occurrences c
    )
    SELECT
      dp.antecedent_id,
      dp.consequent_id,
      dp.support_count,
      (dp.support_count::double precision / v_total_orders::double precision) AS support,
      (dp.support_count::double precision / sa.order_count::double precision) AS confidence,
      (
        (dp.support_count::double precision / sa.order_count::double precision)
        / NULLIF(sb.order_count::double precision / v_total_orders::double precision, 0)
      ) AS lift,
      now()
    FROM directed_pairs dp
    JOIN public.product_sales_stats sa ON sa.product_id = dp.antecedent_id
    JOIN public.product_sales_stats sb ON sb.product_id = dp.consequent_id
    WHERE dp.support_count >= 1
      AND sa.order_count > 0
      AND sb.order_count > 0;
  END IF;
END;
$$;

REVOKE ALL ON FUNCTION private.recompute_recommendation_stats(uuid) FROM PUBLIC, anon, authenticated;

-- Trigger helper for order cancellations or deletions
CREATE OR REPLACE FUNCTION private.handle_order_recommendation_sync()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
BEGIN
  IF TG_OP = 'DELETE' THEN
    PERFORM private.recompute_recommendation_stats(OLD.user_id);
    RETURN OLD;
  ELSIF TG_OP = 'UPDATE' AND OLD.order_status IS DISTINCT FROM NEW.order_status THEN
    PERFORM private.recompute_recommendation_stats(NEW.user_id);
    RETURN NEW;
  END IF;
  RETURN NEW;
END;
$$;

REVOKE ALL ON FUNCTION private.handle_order_recommendation_sync() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS trg_orders_refresh_recommendation_stats ON public.orders;
CREATE TRIGGER trg_orders_refresh_recommendation_stats
  AFTER UPDATE OF order_status OR DELETE
  ON public.orders
  FOR EACH ROW
  EXECUTE FUNCTION private.handle_order_recommendation_sync();

-- ============================================================================
-- 4. Update public.place_order(...) to automatically update recommendations
--    (Preserves exact signature, validation, idempotency, and response payload)
-- ============================================================================

CREATE OR REPLACE FUNCTION public.place_order(
  customer_name text,
  phone_number text,
  delivery_address text,
  city_area text,
  delivery_instructions text DEFAULT NULL::text,
  payment_method text DEFAULT 'cash_on_delivery'::text,
  idempotency_key uuid DEFAULT NULL::uuid
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
#variable_conflict use_column
DECLARE
  v_user_id uuid := auth.uid();
  v_delivery_fee constant numeric(10, 2) := 4.99;

  v_customer_name text := NULLIF(btrim(COALESCE(place_order.customer_name, '')), '');
  v_phone text := NULLIF(btrim(COALESCE(place_order.phone_number, '')), '');
  v_address text := NULLIF(btrim(COALESCE(place_order.delivery_address, '')), '');
  v_city text := NULLIF(btrim(COALESCE(place_order.city_area, '')), '');
  v_instructions text := NULLIF(btrim(COALESCE(place_order.delivery_instructions, '')), '');
  v_payment_method text := COALESCE(NULLIF(btrim(COALESCE(place_order.payment_method, '')), ''), 'cash_on_delivery');
  v_idempotency_key uuid := place_order.idempotency_key;

  v_phone_digits text;
  v_existing_order public.orders%ROWTYPE;
  v_order public.orders%ROWTYPE;
  v_cart_row record;

  v_product_name text;
  v_product_image text;
  v_unit_price numeric;
  v_product_stock bigint;
  v_item_count integer := 0;
  v_subtotal numeric(10, 2) := 0.00;
  v_total_amount numeric(10, 2) := 0.00;
  v_items_json jsonb;
BEGIN
  -- 1. Authentication check
  IF v_user_id IS NULL THEN
    RAISE EXCEPTION 'AUTH_REQUIRED: Please sign in to place an order.'
      USING ERRCODE = '42501';
  END IF;

  -- 2. Idempotency key validation
  IF v_idempotency_key IS NULL THEN
    RAISE EXCEPTION 'INVALID_IDEMPOTENCY_KEY: Order request reference is required.'
      USING ERRCODE = '22023';
  END IF;

  -- 3. Input validation
  IF v_customer_name IS NULL OR char_length(v_customer_name) < 2 THEN
    RAISE EXCEPTION 'INVALID_INPUT: Please enter a valid full name.'
      USING ERRCODE = '22023';
  END IF;

  IF v_phone IS NULL OR v_phone ~ '[^0-9+\-\s()]' THEN
    RAISE EXCEPTION 'INVALID_PHONE: Please enter a valid phone number.'
      USING ERRCODE = '22023';
  END IF;

  v_phone_digits := regexp_replace(v_phone, '[^0-9]', '', 'g');
  IF char_length(v_phone_digits) < 7 OR char_length(v_phone_digits) > 15 THEN
    RAISE EXCEPTION 'INVALID_PHONE: Phone number must contain between 7 and 15 digits.'
      USING ERRCODE = '22023';
  END IF;

  IF v_address IS NULL OR char_length(v_address) < 5 THEN
    RAISE EXCEPTION 'INVALID_INPUT: Please enter a complete delivery address.'
      USING ERRCODE = '22023';
  END IF;

  IF v_city IS NULL OR char_length(v_city) < 2 THEN
    RAISE EXCEPTION 'INVALID_INPUT: Please enter your city or area.'
      USING ERRCODE = '22023';
  END IF;

  IF v_payment_method <> 'cash_on_delivery' THEN
    RAISE EXCEPTION 'INVALID_PAYMENT_METHOD: Unsupported payment method.'
      USING ERRCODE = '22023';
  END IF;

  -- 4. Serialize concurrent checkout calls per user
  PERFORM pg_advisory_xact_lock(hashtext(v_user_id::text));

  -- 5. Idempotency replay check
  SELECT *
  INTO v_existing_order
  FROM public.orders o
  WHERE o.user_id = v_user_id
    AND o.idempotency_key = v_idempotency_key;

  IF FOUND THEN
    SELECT COALESCE(
      jsonb_agg(
        jsonb_build_object(
          'id', oi.id,
          'order_id', oi.order_id,
          'product_id', oi.product_id,
          'product_name', oi.product_name,
          'product_image', oi.product_image,
          'unit_price', oi.unit_price,
          'quantity', oi.quantity,
          'item_total', oi.item_total,
          'created_at', oi.created_at
        )
        ORDER BY oi.created_at ASC, oi.id ASC
      ),
      '[]'::jsonb
    )
    INTO v_items_json
    FROM public.order_items oi
    WHERE oi.order_id = v_existing_order.id;

    RETURN jsonb_build_object(
      'id', v_existing_order.id,
      'user_id', v_existing_order.user_id,
      'customer_name', v_existing_order.customer_name,
      'phone_number', v_existing_order.phone_number,
      'delivery_address', v_existing_order.delivery_address,
      'city_area', v_existing_order.city_area,
      'delivery_instructions', v_existing_order.delivery_instructions,
      'subtotal', v_existing_order.subtotal,
      'delivery_fee', v_existing_order.delivery_fee,
      'total_amount', v_existing_order.total_amount,
      'payment_method', v_existing_order.payment_method,
      'payment_status', v_existing_order.payment_status,
      'order_status', v_existing_order.order_status,
      'idempotency_key', v_existing_order.idempotency_key,
      'created_at', v_existing_order.created_at,
      'updated_at', v_existing_order.updated_at,
      'order_items', v_items_json
    );
  END IF;

  -- 6. Lock user's cart items and corresponding Products rows
  FOR v_cart_row IN
    SELECT ci.id, ci.product_id, ci.quantity
    FROM public.cart_items ci
    WHERE ci.user_id = v_user_id
    ORDER BY ci.product_id ASC
    FOR UPDATE
  LOOP
    v_item_count := v_item_count + 1;

    IF v_cart_row.quantity IS NULL OR v_cart_row.quantity < 1 THEN
      RAISE EXCEPTION 'INVALID_CART_QUANTITY: Cart contains an invalid item quantity.'
        USING ERRCODE = 'P0001';
    END IF;

    SELECT
      NULLIF(btrim(COALESCE(p."Product_Name", '')), ''),
      NULLIF(btrim(COALESCE(p."Image_URL", '')), ''),
      p."Price",
      p."Quantity"
    INTO v_product_name, v_product_image, v_unit_price, v_product_stock
    FROM public."Products" p
    WHERE p.id = v_cart_row.product_id
    FOR UPDATE;

    IF NOT FOUND OR v_product_name IS NULL THEN
      RAISE EXCEPTION 'PRODUCT_NOT_FOUND: One or more products in your cart are no longer available.'
        USING ERRCODE = 'P0002';
    END IF;

    IF v_unit_price IS NULL OR v_unit_price < 0 THEN
      RAISE EXCEPTION 'INVALID_PRODUCT_PRICE: Product pricing is unavailable for "%".', v_product_name
        USING ERRCODE = 'P0001';
    END IF;

    IF COALESCE(v_product_stock, 0) < 0 THEN
      RAISE EXCEPTION 'OUT_OF_STOCK: Insufficient stock for "%".', v_product_name
        USING ERRCODE = 'P0001';
    END IF;

    v_subtotal := v_subtotal + round(round(v_unit_price, 2) * v_cart_row.quantity, 2);
  END LOOP;

  IF v_item_count = 0 THEN
    RAISE EXCEPTION 'EMPTY_CART: Your shopping cart is empty.'
      USING ERRCODE = 'P0001';
  END IF;

  v_total_amount := round(v_subtotal + v_delivery_fee, 2);

  -- 7. Create the authoritative order record
  INSERT INTO public.orders (
    user_id,
    customer_name,
    phone_number,
    delivery_address,
    city_area,
    delivery_instructions,
    subtotal,
    delivery_fee,
    total_amount,
    payment_method,
    payment_status,
    order_status,
    idempotency_key
  )
  VALUES (
    v_user_id,
    v_customer_name,
    v_phone,
    v_address,
    v_city,
    v_instructions,
    v_subtotal,
    v_delivery_fee,
    v_total_amount,
    v_payment_method,
    'unpaid',
    'pending',
    v_idempotency_key
  )
  RETURNING * INTO v_order;

  -- 8. Create immutable product snapshot order_items
  WITH inserted_items AS (
    INSERT INTO public.order_items (
      order_id,
      product_id,
      product_name,
      product_image,
      unit_price,
      quantity,
      item_total
    )
    SELECT
      v_order.id,
      p.id,
      btrim(p."Product_Name"),
      NULLIF(btrim(COALESCE(p."Image_URL", '')), ''),
      round(p."Price", 2),
      ci.quantity,
      round(round(p."Price", 2) * ci.quantity, 2)
    FROM public.cart_items ci
    JOIN public."Products" p ON p.id = ci.product_id
    WHERE ci.user_id = v_user_id
    ORDER BY ci.created_at ASC, ci.id ASC
    RETURNING *
  )
  SELECT COALESCE(
    jsonb_agg(
      jsonb_build_object(
        'id', ii.id,
        'order_id', ii.order_id,
        'product_id', ii.product_id,
        'product_name', ii.product_name,
        'product_image', ii.product_image,
        'unit_price', ii.unit_price,
        'quantity', ii.quantity,
        'item_total', ii.item_total,
        'created_at', ii.created_at
      )
      ORDER BY ii.created_at ASC, ii.id ASC
    ),
    '[]'::jsonb
  )
  INTO v_items_json
  FROM inserted_items ii;

  -- 9. Clear the authenticated user's cart
  DELETE FROM public.cart_items
  WHERE user_id = v_user_id;

  -- 10. Dynamically update user purchase history, sales stats, co-occurrences & association rules
  PERFORM private.recompute_recommendation_stats(v_user_id);

  -- 11. Return complete order payload
  RETURN jsonb_build_object(
    'id', v_order.id,
    'user_id', v_order.user_id,
    'customer_name', v_order.customer_name,
    'phone_number', v_order.phone_number,
    'delivery_address', v_order.delivery_address,
    'city_area', v_order.city_area,
    'delivery_instructions', v_order.delivery_instructions,
    'subtotal', v_order.subtotal,
    'delivery_fee', v_order.delivery_fee,
    'total_amount', v_order.total_amount,
    'payment_method', v_order.payment_method,
    'payment_status', v_order.payment_status,
    'order_status', v_order.order_status,
    'idempotency_key', v_order.idempotency_key,
    'created_at', v_order.created_at,
    'updated_at', v_order.updated_at,
    'order_items', v_items_json
  );
END;
$$;

REVOKE ALL ON FUNCTION public.place_order(text, text, text, text, text, text, uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.place_order(text, text, text, text, text, text, uuid) TO authenticated;

-- ============================================================================
-- 5. Hybrid Personalized Recommendation RPC
--    Priority 1: Personalized (auth.uid() purchase history + association rules)
--    Priority 2: Cart-based (current cart items + association rules)
--    Priority 3: Popular fallback (global sales stats, excluding cart items)
-- ============================================================================

CREATE OR REPLACE FUNCTION public.get_personalized_recommendations(
  p_cart_product_ids bigint[] DEFAULT '{}'::bigint[],
  p_limit integer DEFAULT 10
)
RETURNS TABLE (
  product_id bigint,
  score double precision,
  max_confidence double precision,
  max_lift double precision,
  max_support double precision,
  matching_rule_count bigint,
  total_units_sold bigint,
  recommendation_source text,
  is_best_seller_fallback boolean,
  reason text
)
LANGUAGE plpgsql
STABLE
SECURITY INVOKER
SET search_path = ''
AS $$
DECLARE
  v_user_id uuid := auth.uid();
  v_limit integer := LEAST(GREATEST(COALESCE(p_limit, 10), 1), 50);
  v_cart_ids bigint[];
BEGIN
  IF v_user_id IS NULL THEN
    RAISE EXCEPTION 'AUTH_REQUIRED: Please sign in to load recommendations.'
      USING ERRCODE = '42501';
  END IF;

  -- Sanitize cart IDs (positive, deduplicated).
  SELECT COALESCE(array_agg(DISTINCT id), '{}'::bigint[])
  INTO v_cart_ids
  FROM unnest(COALESCE(p_cart_product_ids, '{}'::bigint[])) AS id
  WHERE id IS NOT NULL AND id > 0;

  RETURN QUERY
  WITH user_history AS (
    SELECT
      uph.product_id,
      uph.order_count,
      uph.total_quantity,
      uph.last_purchased_at
    FROM public.user_purchase_history uph
    WHERE uph.user_id = v_user_id
      AND uph.order_count > 0
  ),
  -- Priority 1: Personalized recommendations driven by this user's completed purchases
  personalized_matches AS (
    SELECT
      ar.consequent_product_id AS product_id,
      (
        ar.confidence
        * LEAST(GREATEST(ar.lift, 0.25), 10.0)
        * (1.0 + ar.support)
        * (1.0 + LEAST(uh.order_count, 5)::double precision * 0.25)
        * (CASE WHEN uh_cand.product_id IS NULL THEN 1.65 ELSE 0.75 END)
      ) AS rule_weight,
      ar.confidence,
      ar.lift,
      ar.support,
      ant_p."Product_Name" AS ant_name,
      ROW_NUMBER() OVER (
        PARTITION BY ar.consequent_product_id
        ORDER BY ar.confidence DESC, ar.lift DESC, uh.order_count DESC, ar.support DESC
      ) AS best_ant_rn
    FROM user_history uh
    JOIN public.association_rules ar
      ON ar.antecedent_product_id = uh.product_id
    JOIN public."Products" cand_p
      ON cand_p.id = ar.consequent_product_id
    JOIN public."Products" ant_p
      ON ant_p.id = ar.antecedent_product_id
    LEFT JOIN user_history uh_cand
      ON uh_cand.product_id = ar.consequent_product_id
    WHERE COALESCE(cand_p."Quantity", 0) > 0
      AND NOT (ar.consequent_product_id = ANY(v_cart_ids))
  ),
  personalized_ranked AS (
    SELECT
      pm.product_id,
      (MAX(pm.rule_weight) + (SUM(pm.rule_weight) - MAX(pm.rule_weight)) * 0.25)::double precision AS score,
      MAX(pm.confidence)::double precision AS max_confidence,
      MAX(pm.lift)::double precision AS max_lift,
      MAX(pm.support)::double precision AS max_support,
      COUNT(*)::bigint AS matching_rule_count,
      COALESCE(pss.total_units_sold, 0)::bigint AS total_units_sold,
      'personalized'::text AS recommendation_source,
      false AS is_best_seller_fallback,
      ('Because you bought ' || COALESCE(MAX(CASE WHEN pm.best_ant_rn = 1 THEN pm.ant_name END), 'similar items'))::text AS reason,
      1 AS priority_tier
    FROM personalized_matches pm
    LEFT JOIN public.product_sales_stats pss ON pss.product_id = pm.product_id
    GROUP BY pm.product_id, pss.total_units_sold
  ),
  -- Priority 2: Cart-based recommendations (frequently bought with current cart contents)
  cart_matches AS (
    SELECT
      ar.consequent_product_id AS product_id,
      (
        ar.confidence
        * LEAST(GREATEST(ar.lift, 0.25), 10.0)
        * (1.0 + ar.support)
      ) AS rule_weight,
      ar.confidence,
      ar.lift,
      ar.support,
      ant_p."Product_Name" AS ant_name,
      ROW_NUMBER() OVER (
        PARTITION BY ar.consequent_product_id
        ORDER BY ar.confidence DESC, ar.lift DESC, ar.support DESC
      ) AS best_ant_rn
    FROM unnest(v_cart_ids) AS c(product_id)
    JOIN public.association_rules ar
      ON ar.antecedent_product_id = c.product_id
    JOIN public."Products" cand_p
      ON cand_p.id = ar.consequent_product_id
    JOIN public."Products" ant_p
      ON ant_p.id = ar.antecedent_product_id
    WHERE COALESCE(cand_p."Quantity", 0) > 0
      AND NOT (ar.consequent_product_id = ANY(v_cart_ids))
      AND NOT EXISTS (
        SELECT 1 FROM personalized_ranked pr WHERE pr.product_id = ar.consequent_product_id
      )
  ),
  cart_ranked AS (
    SELECT
      cm.product_id,
      (MAX(cm.rule_weight) + (SUM(cm.rule_weight) - MAX(cm.rule_weight)) * 0.25)::double precision AS score,
      MAX(cm.confidence)::double precision AS max_confidence,
      MAX(cm.lift)::double precision AS max_lift,
      MAX(cm.support)::double precision AS max_support,
      COUNT(*)::bigint AS matching_rule_count,
      COALESCE(pss.total_units_sold, 0)::bigint AS total_units_sold,
      'cart_association'::text AS recommendation_source,
      false AS is_best_seller_fallback,
      ('Frequently bought with ' || COALESCE(MAX(CASE WHEN cm.best_ant_rn = 1 THEN cm.ant_name END), 'your cart'))::text AS reason,
      2 AS priority_tier
    FROM cart_matches cm
    LEFT JOIN public.product_sales_stats pss ON pss.product_id = cm.product_id
    GROUP BY cm.product_id, pss.total_units_sold
  ),
  -- Priority 3: Global best sellers fallback (excludes out-of-stock & current cart items)
  popular_ranked AS (
    SELECT
      pss.product_id,
      pss.total_units_sold::double precision AS score,
      0.0::double precision AS max_confidence,
      0.0::double precision AS max_lift,
      0.0::double precision AS max_support,
      0::bigint AS matching_rule_count,
      pss.total_units_sold::bigint AS total_units_sold,
      'popular_fallback'::text AS recommendation_source,
      true AS is_best_seller_fallback,
      'Popular right now'::text AS reason,
      3 AS priority_tier
    FROM public.product_sales_stats pss
    JOIN public."Products" p ON p.id = pss.product_id
    WHERE pss.total_units_sold > 0
      AND COALESCE(p."Quantity", 0) > 0
      AND NOT (pss.product_id = ANY(v_cart_ids))
      AND NOT EXISTS (
        SELECT 1 FROM personalized_ranked pr WHERE pr.product_id = pss.product_id
      )
      AND NOT EXISTS (
        SELECT 1 FROM cart_ranked cr WHERE cr.product_id = pss.product_id
      )
  ),
  combined AS (
    SELECT * FROM personalized_ranked
    UNION ALL
    SELECT * FROM cart_ranked
    UNION ALL
    SELECT * FROM popular_ranked
  )
  SELECT
    c.product_id,
    c.score,
    c.max_confidence,
    c.max_lift,
    c.max_support,
    c.matching_rule_count,
    c.total_units_sold,
    c.recommendation_source,
    c.is_best_seller_fallback,
    c.reason
  FROM combined c
  ORDER BY
    c.priority_tier ASC,
    c.score DESC,
    c.max_confidence DESC,
    c.max_lift DESC,
    c.total_units_sold DESC,
    c.product_id ASC
  LIMIT v_limit;
END;
$$;

REVOKE ALL ON FUNCTION public.get_personalized_recommendations(bigint[], integer) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_personalized_recommendations(bigint[], integer) TO authenticated;

-- ============================================================================
-- 6. Update public.get_popular_products to read from precomputed sales stats
-- ============================================================================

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
SECURITY INVOKER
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
    pss.product_id,
    pss.total_units_sold,
    pss.order_count
  FROM public.product_sales_stats pss
  JOIN public."Products" p ON p.id = pss.product_id
  WHERE pss.total_units_sold > 0
    AND COALESCE(p."Quantity", 0) > 0
  ORDER BY pss.total_units_sold DESC, pss.order_count DESC, pss.product_id ASC
  LIMIT v_limit;
END;
$$;

REVOKE ALL ON FUNCTION public.get_popular_products(integer) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_popular_products(integer) TO authenticated;

-- ============================================================================
-- 7. Initial Backfill from Existing Eligible Orders
-- ============================================================================

SELECT private.recompute_recommendation_stats(NULL);

NOTIFY pgrst, 'reload schema';
