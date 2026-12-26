-- Migration 003: Atomic Shopping Cart & Inventory Reservation RPC Functions
-- Safe, idempotent migration. Does NOT recreate or drop public.cart_items or public."Products".
-- Run this script in Supabase Dashboard -> SQL Editor on project FreshCart.

-- 1. Preserve existing cart_items & Products tables; add defensive constraints & index if missing.
CREATE INDEX IF NOT EXISTS cart_items_user_id_idx
  ON public.cart_items (user_id);

CREATE INDEX IF NOT EXISTS cart_items_product_id_idx
  ON public.cart_items (product_id);

DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint
    WHERE conrelid = 'public.cart_items'::regclass
      AND conname = 'cart_items_quantity_min_check'
  ) THEN
    ALTER TABLE public.cart_items
      ADD CONSTRAINT cart_items_quantity_min_check CHECK (quantity >= 1);
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint
    WHERE conrelid = 'public."Products"'::regclass
      AND conname = 'products_quantity_non_negative_check'
  ) THEN
    ALTER TABLE public."Products"
      ADD CONSTRAINT products_quantity_non_negative_check CHECK (COALESCE("Quantity", 0) >= 0);
  END IF;
END $$;

-- 2. Ensure least-privilege grants and RLS on public.cart_items.
--    Signed-in users can SELECT their own cart items (and join Products);
--    all cart mutations must go atomically through the RPC functions below.
ALTER TABLE public.cart_items ENABLE ROW LEVEL SECURITY;

REVOKE ALL ON TABLE public.cart_items FROM PUBLIC, anon, authenticated;
GRANT SELECT ON TABLE public.cart_items TO authenticated;
GRANT ALL ON TABLE public.cart_items TO service_role;

DROP POLICY IF EXISTS "Users manage their own cart" ON public.cart_items;

DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_policies
    WHERE schemaname = 'public'
      AND tablename = 'cart_items'
      AND policyname = 'Users can view their own cart items'
  ) THEN
    CREATE POLICY "Users can view their own cart items"
      ON public.cart_items
      FOR SELECT
      TO authenticated
      USING ((select auth.uid()) = user_id);
  END IF;
END $$;

-- 3. RPC: add_to_cart(product_id)
--    Atomically locks the product row, verifies stock > 0, decrements "Products"."Quantity" by 1,
--    and inserts or increments public.cart_items for auth.uid().
CREATE OR REPLACE FUNCTION public.add_to_cart(product_id bigint)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
#variable_conflict use_column
DECLARE
  v_user_id uuid := auth.uid();
  v_product_id constant bigint := add_to_cart.product_id;
  v_stock bigint;
  v_new_stock bigint;
  v_new_cart_qty integer;
BEGIN
  IF v_user_id IS NULL THEN
    RAISE EXCEPTION 'AUTH_REQUIRED: Please sign in to add items to your cart.'
      USING ERRCODE = '42501';
  END IF;

  IF v_product_id IS NULL OR v_product_id <= 0 THEN
    RAISE EXCEPTION 'PRODUCT_NOT_FOUND: Invalid product.'
      USING ERRCODE = 'P0002';
  END IF;

  -- Lock the product row first to serialize concurrent inventory reservations.
  SELECT p."Quantity"
  INTO v_stock
  FROM public."Products" AS p
  WHERE p.id = v_product_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'PRODUCT_NOT_FOUND: This product is no longer available.'
      USING ERRCODE = 'P0002';
  END IF;

  IF COALESCE(v_stock, 0) <= 0 THEN
    RAISE EXCEPTION 'OUT_OF_STOCK: This product is currently out of stock.'
      USING ERRCODE = 'P0001';
  END IF;

  UPDATE public."Products" AS p
  SET "Quantity" = p."Quantity" - 1
  WHERE p.id = v_product_id
    AND COALESCE(p."Quantity", 0) > 0
  RETURNING p."Quantity" INTO v_new_stock;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'OUT_OF_STOCK: This product is currently out of stock.'
      USING ERRCODE = 'P0001';
  END IF;

  INSERT INTO public.cart_items (user_id, product_id, quantity)
  VALUES (v_user_id, v_product_id, 1)
  ON CONFLICT (user_id, product_id) DO UPDATE
  SET quantity = public.cart_items.quantity + 1
  RETURNING quantity INTO v_new_cart_qty;

  RETURN jsonb_build_object(
    'product_id', v_product_id,
    'cart_quantity', v_new_cart_qty,
    'product_stock', v_new_stock
  );
END;
$$;

-- 4. RPC: increase_cart_quantity(product_id)
--    Atomically increases an existing cart item by 1 while decrementing available stock by 1.
CREATE OR REPLACE FUNCTION public.increase_cart_quantity(product_id bigint)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_user_id uuid := auth.uid();
  v_product_id constant bigint := increase_cart_quantity.product_id;
  v_stock bigint;
  v_new_stock bigint;
  v_cart_qty integer;
  v_new_cart_qty integer;
BEGIN
  IF v_user_id IS NULL THEN
    RAISE EXCEPTION 'AUTH_REQUIRED: Please sign in to update your cart.'
      USING ERRCODE = '42501';
  END IF;

  IF v_product_id IS NULL OR v_product_id <= 0 THEN
    RAISE EXCEPTION 'PRODUCT_NOT_FOUND: Invalid product.'
      USING ERRCODE = 'P0002';
  END IF;

  -- Lock Products before cart_items consistently across all RPCs to prevent deadlocks.
  SELECT p."Quantity"
  INTO v_stock
  FROM public."Products" AS p
  WHERE p.id = v_product_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'PRODUCT_NOT_FOUND: This product is no longer available.'
      USING ERRCODE = 'P0002';
  END IF;

  SELECT ci.quantity
  INTO v_cart_qty
  FROM public.cart_items AS ci
  WHERE ci.user_id = v_user_id
    AND ci.product_id = v_product_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'CART_ITEM_NOT_FOUND: This item is not in your cart.'
      USING ERRCODE = 'P0002';
  END IF;

  IF COALESCE(v_stock, 0) <= 0 THEN
    RAISE EXCEPTION 'OUT_OF_STOCK: No additional stock is available for this product.'
      USING ERRCODE = 'P0001';
  END IF;

  UPDATE public."Products" AS p
  SET "Quantity" = p."Quantity" - 1
  WHERE p.id = v_product_id
    AND COALESCE(p."Quantity", 0) > 0
  RETURNING p."Quantity" INTO v_new_stock;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'OUT_OF_STOCK: No additional stock is available for this product.'
      USING ERRCODE = 'P0001';
  END IF;

  UPDATE public.cart_items AS ci
  SET quantity = ci.quantity + 1
  WHERE ci.user_id = v_user_id
    AND ci.product_id = v_product_id
  RETURNING ci.quantity INTO v_new_cart_qty;

  RETURN jsonb_build_object(
    'product_id', v_product_id,
    'cart_quantity', v_new_cart_qty,
    'product_stock', v_new_stock
  );
END;
$$;

-- 5. RPC: decrease_cart_quantity(product_id)
--    Atomically decreases cart quantity by 1 (minimum 1) and restores 1 unit to available stock.
CREATE OR REPLACE FUNCTION public.decrease_cart_quantity(product_id bigint)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_user_id uuid := auth.uid();
  v_product_id constant bigint := decrease_cart_quantity.product_id;
  v_cart_qty integer;
  v_new_cart_qty integer;
  v_new_stock bigint;
BEGIN
  IF v_user_id IS NULL THEN
    RAISE EXCEPTION 'AUTH_REQUIRED: Please sign in to update your cart.'
      USING ERRCODE = '42501';
  END IF;

  IF v_product_id IS NULL OR v_product_id <= 0 THEN
    RAISE EXCEPTION 'PRODUCT_NOT_FOUND: Invalid product.'
      USING ERRCODE = 'P0002';
  END IF;

  PERFORM 1
  FROM public."Products" AS p
  WHERE p.id = v_product_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'PRODUCT_NOT_FOUND: This product is no longer available.'
      USING ERRCODE = 'P0002';
  END IF;

  SELECT ci.quantity
  INTO v_cart_qty
  FROM public.cart_items AS ci
  WHERE ci.user_id = v_user_id
    AND ci.product_id = v_product_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'CART_ITEM_NOT_FOUND: This item is not in your cart.'
      USING ERRCODE = 'P0002';
  END IF;

  IF v_cart_qty <= 1 THEN
    RAISE EXCEPTION 'MIN_QUANTITY: Minimum cart quantity is 1. Use Remove to delete this item.'
      USING ERRCODE = 'P0001';
  END IF;

  UPDATE public.cart_items AS ci
  SET quantity = ci.quantity - 1
  WHERE ci.user_id = v_user_id
    AND ci.product_id = v_product_id
  RETURNING ci.quantity INTO v_new_cart_qty;

  UPDATE public."Products" AS p
  SET "Quantity" = COALESCE(p."Quantity", 0) + 1
  WHERE p.id = v_product_id
  RETURNING p."Quantity" INTO v_new_stock;

  RETURN jsonb_build_object(
    'product_id', v_product_id,
    'cart_quantity', v_new_cart_qty,
    'product_stock', v_new_stock
  );
END;
$$;

-- 6. RPC: remove_from_cart(product_id)
--    Atomically deletes the user's cart item and restores its full reserved quantity to stock.
CREATE OR REPLACE FUNCTION public.remove_from_cart(product_id bigint)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_user_id uuid := auth.uid();
  v_product_id constant bigint := remove_from_cart.product_id;
  v_removed_qty integer;
  v_new_stock bigint;
BEGIN
  IF v_user_id IS NULL THEN
    RAISE EXCEPTION 'AUTH_REQUIRED: Please sign in to update your cart.'
      USING ERRCODE = '42501';
  END IF;

  IF v_product_id IS NULL OR v_product_id <= 0 THEN
    RAISE EXCEPTION 'PRODUCT_NOT_FOUND: Invalid product.'
      USING ERRCODE = 'P0002';
  END IF;

  PERFORM 1
  FROM public."Products" AS p
  WHERE p.id = v_product_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'PRODUCT_NOT_FOUND: This product is no longer available.'
      USING ERRCODE = 'P0002';
  END IF;

  DELETE FROM public.cart_items AS ci
  WHERE ci.user_id = v_user_id
    AND ci.product_id = v_product_id
  RETURNING ci.quantity INTO v_removed_qty;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'CART_ITEM_NOT_FOUND: This item is not in your cart.'
      USING ERRCODE = 'P0002';
  END IF;

  UPDATE public."Products" AS p
  SET "Quantity" = COALESCE(p."Quantity", 0) + v_removed_qty
  WHERE p.id = v_product_id
  RETURNING p."Quantity" INTO v_new_stock;

  RETURN jsonb_build_object(
    'product_id', v_product_id,
    'removed_quantity', v_removed_qty,
    'product_stock', v_new_stock
  );
END;
$$;

-- 7. Least-privilege function execution permissions
REVOKE ALL ON FUNCTION public.add_to_cart(bigint) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.add_to_cart(bigint) TO authenticated;

REVOKE ALL ON FUNCTION public.increase_cart_quantity(bigint) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.increase_cart_quantity(bigint) TO authenticated;

REVOKE ALL ON FUNCTION public.decrease_cart_quantity(bigint) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.decrease_cart_quantity(bigint) TO authenticated;

REVOKE ALL ON FUNCTION public.remove_from_cart(bigint) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.remove_from_cart(bigint) TO authenticated;

-- 8. Ask PostgREST to reload its schema cache so the new RPCs are immediately callable.
NOTIFY pgrst, 'reload schema';
