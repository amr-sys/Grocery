-- Migration 004: Checkout, Orders, Order Items & Atomic place_order RPC
-- Safe, idempotent migration. Preserves all existing tables, data, and cart RPCs.
-- Note on inventory: public."Products"."Quantity" holds remaining unreserved stock because
-- Migration 003 reserves/deducts units in public."Products"."Quantity" when items are added
-- to public.cart_items. place_order locks cart_items and Products FOR UPDATE, validates
-- product availability/prices, records snapshot order_items, and clears cart_items
-- (finalizing the stock deduction without double-decrementing reserved units).

-- 1. Orders table
CREATE TABLE IF NOT EXISTS public.orders (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  customer_name text NOT NULL CHECK (char_length(btrim(customer_name)) >= 2),
  phone_number text NOT NULL CHECK (char_length(btrim(phone_number)) >= 7),
  delivery_address text NOT NULL CHECK (char_length(btrim(delivery_address)) >= 5),
  city_area text NOT NULL CHECK (char_length(btrim(city_area)) >= 2),
  delivery_instructions text,
  subtotal numeric(10, 2) NOT NULL CHECK (subtotal >= 0),
  delivery_fee numeric(10, 2) NOT NULL CHECK (delivery_fee >= 0),
  total_amount numeric(10, 2) NOT NULL CHECK (total_amount >= 0 AND total_amount = round(subtotal + delivery_fee, 2)),
  payment_method text NOT NULL DEFAULT 'cash_on_delivery' CHECK (payment_method IN ('cash_on_delivery')),
  payment_status text NOT NULL DEFAULT 'unpaid' CHECK (payment_status IN ('unpaid', 'paid', 'refunded')),
  order_status text NOT NULL DEFAULT 'pending' CHECK (order_status IN ('pending', 'confirmed', 'preparing', 'out_for_delivery', 'delivered', 'cancelled')),
  idempotency_key uuid NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT orders_user_id_idempotency_key_key UNIQUE (user_id, idempotency_key)
);

CREATE INDEX IF NOT EXISTS orders_user_id_created_at_idx
  ON public.orders (user_id, created_at DESC);

CREATE OR REPLACE TRIGGER set_orders_updated_at
  BEFORE UPDATE ON public.orders
  FOR EACH ROW
  EXECUTE FUNCTION private.set_updated_at();

-- 2. Order Items table (immutable historical product snapshots)
CREATE TABLE IF NOT EXISTS public.order_items (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  order_id uuid NOT NULL REFERENCES public.orders(id) ON DELETE CASCADE,
  product_id bigint REFERENCES public."Products"(id) ON DELETE SET NULL,
  product_name text NOT NULL CHECK (char_length(btrim(product_name)) >= 1),
  product_image text,
  unit_price numeric(10, 2) NOT NULL CHECK (unit_price >= 0),
  quantity integer NOT NULL CHECK (quantity >= 1),
  item_total numeric(10, 2) NOT NULL CHECK (item_total >= 0 AND item_total = round(unit_price * quantity, 2)),
  created_at timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS order_items_order_id_idx
  ON public.order_items (order_id);

CREATE INDEX IF NOT EXISTS order_items_product_id_idx
  ON public.order_items (product_id);

-- 3. Least-privilege grants & Row Level Security
ALTER TABLE public.orders ENABLE ROW LEVEL SECURITY;

REVOKE ALL ON TABLE public.orders FROM PUBLIC, anon, authenticated;
GRANT SELECT ON TABLE public.orders TO authenticated;
GRANT ALL ON TABLE public.orders TO service_role;

DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_policies
    WHERE schemaname = 'public'
      AND tablename = 'orders'
      AND policyname = 'Users can view their own orders'
  ) THEN
    CREATE POLICY "Users can view their own orders"
      ON public.orders
      FOR SELECT
      TO authenticated
      USING ((select auth.uid()) = user_id);
  END IF;
END $$;

ALTER TABLE public.order_items ENABLE ROW LEVEL SECURITY;

REVOKE ALL ON TABLE public.order_items FROM PUBLIC, anon, authenticated;
GRANT SELECT ON TABLE public.order_items TO authenticated;
GRANT ALL ON TABLE public.order_items TO service_role;

DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_policies
    WHERE schemaname = 'public'
      AND tablename = 'order_items'
      AND policyname = 'Users can view their own order items'
  ) THEN
    CREATE POLICY "Users can view their own order items"
      ON public.order_items
      FOR SELECT
      TO authenticated
      USING (
        EXISTS (
          SELECT 1
          FROM public.orders o
          WHERE o.id = order_id
            AND o.user_id = (select auth.uid())
        )
      );
  END IF;
END $$;

-- 4. Atomic Server-Authoritative Order Placement RPC
--    Delivery fee is fixed server-side (4.99) and never accepted from the client.
CREATE OR REPLACE FUNCTION public.place_order(
  customer_name text,
  phone_number text,
  delivery_address text,
  city_area text,
  delivery_instructions text DEFAULT NULL,
  payment_method text DEFAULT 'cash_on_delivery',
  idempotency_key uuid DEFAULT NULL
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
    RAISE EXCEPTION 'AUTH_REQUIRED: Please sign in to place your order.'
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

  -- 4. Serialize concurrent checkout calls per user to make idempotency and cart consumption race-free
  PERFORM pg_advisory_xact_lock(hashtext(v_user_id::text));

  -- 5. Idempotency replay check: return existing order if already created for this key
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

  -- 6. Lock user's cart items and corresponding Products rows in deterministic product_id order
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

    -- Units in cart_items are already reserved from Products."Quantity" by Migration 003 RPCs.
    -- Verify remaining unreserved stock is non-negative (never allow corrupted negative stock).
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

  -- 8. Create immutable product snapshot order_items from locked cart + Products rows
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

  -- 9. Clear the authenticated user's cart (finalizes reserved stock reduction)
  DELETE FROM public.cart_items
  WHERE user_id = v_user_id;

  -- 10. Return complete order payload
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

-- 5. Restrict execution to authenticated users only
REVOKE ALL ON FUNCTION public.place_order(text, text, text, text, text, text, uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.place_order(text, text, text, text, text, text, uuid) TO authenticated;

NOTIFY pgrst, 'reload schema';
