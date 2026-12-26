-- Migration 002 (Already applied on FreshCart as version 20261207173648)
-- Configures least-privilege table grants and Row Level Security on
-- public.profiles and public."Products".

DO $$
BEGIN
  IF to_regprocedure('public.handel_new_user()') IS NOT NULL THEN
    REVOKE ALL ON FUNCTION public.handel_new_user() FROM PUBLIC, anon, authenticated, service_role;
    ALTER FUNCTION public.handel_new_user() SECURITY INVOKER;
  END IF;
END $$;

ALTER TABLE public.profiles ENABLE ROW LEVEL SECURITY;

REVOKE ALL ON TABLE public.profiles FROM PUBLIC, anon, authenticated;
GRANT SELECT ON TABLE public.profiles TO authenticated;
GRANT UPDATE (full_name, updated_at) ON TABLE public.profiles TO authenticated;
GRANT ALL ON TABLE public.profiles TO service_role;

DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_policies
    WHERE schemaname = 'public'
      AND tablename = 'profiles'
      AND policyname = 'Users can view their own profile'
  ) THEN
    CREATE POLICY "Users can view their own profile"
      ON public.profiles
      FOR SELECT
      TO authenticated
      USING ((select auth.uid()) = id);
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM pg_policies
    WHERE schemaname = 'public'
      AND tablename = 'profiles'
      AND policyname = 'Users can update their own profile'
  ) THEN
    CREATE POLICY "Users can update their own profile"
      ON public.profiles
      FOR UPDATE
      TO authenticated
      USING ((select auth.uid()) = id)
      WITH CHECK ((select auth.uid()) = id);
  END IF;
END $$;

ALTER TABLE public."Products" ENABLE ROW LEVEL SECURITY;

REVOKE ALL ON TABLE public."Products" FROM PUBLIC, anon, authenticated;
GRANT SELECT ON TABLE public."Products" TO anon, authenticated;
GRANT ALL ON TABLE public."Products" TO service_role;

DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_policies
    WHERE schemaname = 'public'
      AND tablename = 'Products'
      AND policyname = 'Products are readable by everyone'
  ) THEN
    CREATE POLICY "Products are readable by everyone"
      ON public."Products"
      FOR SELECT
      TO anon, authenticated
      USING (true);
  END IF;
END $$;
