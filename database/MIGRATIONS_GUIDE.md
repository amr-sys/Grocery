# LUXE Grocery — Supabase SQL Migrations Guide

## Migration Files

1. `database/migrations/001_normalize_profiles_and_create_trigger.sql` *(Already applied on FreshCart)*
   - Normalizes `public.profiles` (`id`, `email`, `full_name`, `created_at`, `updated_at`) and installs `private.handle_new_user()` + `on_auth_user_created` trigger on `auth.users`.
2. `database/migrations/002_configure_profiles_and_products_rls_and_grants.sql` *(Already applied on FreshCart)*
   - Configures least-privilege table grants and Row Level Security on `public.profiles` and `public."Products"`.
3. `database/migrations/003_shopping_cart_rpc.sql` *(Already applied on FreshCart)*
   - Preserves the existing `public.cart_items` and `public."Products"` tables and existing rows.
   - Adds non-negative stock / minimum cart quantity check constraints and foreign-key indexes.
   - Replaces legacy `cart_items` policy with `SELECT`-only RLS using `(select auth.uid()) = user_id` while preventing client-side writes outside the RPCs.
   - Creates 4 atomic, row-locked PostgreSQL RPC functions:
     - `public.add_to_cart(product_id bigint)`
     - `public.increase_cart_quantity(product_id bigint)`
     - `public.decrease_cart_quantity(product_id bigint)`
     - `public.remove_from_cart(product_id bigint)`
4. `database/migrations/004_orders_and_checkout.sql` *(Already applied on FreshCart)*
   - Creates `public.orders` and `public.order_items` (immutable historical product snapshots).
   - Configures least-privilege `SELECT`-only grants and RLS for `authenticated`.
   - Installs atomic, idempotent `public.place_order(...)` RPC (`SECURITY DEFINER`, `SET search_path = ''`, server-authoritative pricing & `4.99` delivery fee).
5. `database/migrations/005_recommendation_rpcs.sql` *(Already applied on FreshCart)*
   - Adds partial index `orders_eligible_created_at_idx` for eligible non-cancelled orders.
   - Installs read-only, anonymized `public.get_recommendation_baskets(p_max_orders integer)` and `public.get_popular_products(p_limit integer)` RPCs (`SECURITY DEFINER`, `SET search_path = ''`, executable only by `authenticated`, zero PII exposed).
6. `database/migrations/006_personalized_recommendation_engine.sql` *(Already applied on FreshCart)*
   - Adds `public.user_purchase_history` (strict per-user RLS via `(select auth.uid()) = user_id`), `public.product_sales_stats`, `public.product_co_occurrences`, and `public.association_rules`.
   - Installs `private.recompute_recommendation_stats(p_user_id uuid)` and `trg_orders_refresh_recommendation_stats` on `public.orders` (status updates / deletes), and updates `public.place_order(...)` to automatically recompute user history, sales stats, co-occurrences, and association rules on every completed order.
   - Installs `public.get_personalized_recommendations(p_cart_product_ids bigint[], p_limit integer)` (`SECURITY INVOKER`) implementing Priority 1 (personalized), Priority 2 (cart-based), and Priority 3 (popular fallback) recommendations.

---

## How to Run `003_shopping_cart_rpc.sql` in Supabase

1. Open the **Supabase Dashboard** and select your **FreshCart** project (`cspvtysjctzywukbbowb`).
2. In the left sidebar, click **SQL Editor** → **New query**.
3. Open `database/migrations/003_shopping_cart_rpc.sql` from this repository, copy its full contents, and paste them into the SQL Editor.
4. Click **Run** (or press `Ctrl+Enter`).
5. Confirm it finishes with **Success** (no errors).

### Quick Verification Query

Run this read-only check in the **SQL Editor** afterwards:

```sql
SELECT proname, prosecdef, proconfig
FROM pg_proc p
JOIN pg_namespace n ON n.oid = p.pronamespace
WHERE n.nspname = 'public'
  AND proname IN (
    'add_to_cart',
    'increase_cart_quantity',
    'decrease_cart_quantity',
    'remove_from_cart'
  )
ORDER BY proname;
```

You should see all 4 functions with `prosecdef = true` and `proconfig = {search_path=""}`.
