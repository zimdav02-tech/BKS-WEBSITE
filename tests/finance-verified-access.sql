\set ON_ERROR_STOP on

-- 0037 was reapplied by the password-claim upgrade check. Restore 0038.
\ir ../supabase/migrations/20261230140000_finance_verified_access.sql

DO $$
DECLARE
  finance_id uuid;
  other_id uuid;
  reserved_id uuid := gen_random_uuid();
BEGIN
  SELECT id INTO STRICT finance_id FROM auth.users WHERE email = public.designated_finance_email();
  SELECT id INTO STRICT other_id FROM auth.users WHERE email = 'finance.other@example.com';

  IF NOT EXISTS (
    SELECT 1 FROM pg_trigger
    WHERE tgrelid = 'auth.users'::regclass
      AND tgname = 'sync_profile_email_verification_trg'
      AND NOT tgisinternal
  ) OR NOT EXISTS (
    SELECT 1 FROM pg_trigger
    WHERE tgrelid = 'auth.users'::regclass
      AND tgfoid = 'public.handle_new_user()'::regprocedure
      AND NOT tgisinternal
  ) THEN
    RAISE EXCEPTION 'Finance signup or email-verification trigger is missing.';
  END IF;

  UPDATE public.profiles SET status = 'active', is_verified = true WHERE id = finance_id;
  IF NOT public.finance_portal_allowed(finance_id) THEN
    RAISE EXCEPTION 'A verified linked Finance account was denied.';
  END IF;

  -- Stale profile flags must not override Auth confirmation for this identity.
  DROP TRIGGER IF EXISTS sync_profile_email_verification_trg ON auth.users;
  UPDATE public.profiles SET status = 'pending', is_verified = false WHERE id = finance_id;
  IF NOT public.finance_portal_allowed(finance_id) THEN
    RAISE EXCEPTION 'Auth verification was ignored because the profile flag was stale.';
  END IF;
  IF (SELECT email_confirmed_at FROM auth.users WHERE id = finance_id) IS NULL THEN
    RAISE EXCEPTION 'The Finance Auth user lost email confirmation.';
  END IF;

  UPDATE auth.users SET email_confirmed_at = NULL WHERE id = finance_id;
  IF public.finance_portal_allowed(finance_id) THEN
    RAISE EXCEPTION 'An unverified Finance account opened the portal.';
  END IF;
  UPDATE auth.users SET email_confirmed_at = now() WHERE id = finance_id;

  UPDATE public.profiles SET status = 'suspended' WHERE id = finance_id;
  IF public.finance_portal_allowed(finance_id) THEN
    RAISE EXCEPTION 'A suspended Finance account opened the portal.';
  END IF;
  UPDATE public.profiles SET status = 'pending', is_verified = false WHERE id = finance_id;

  IF public.finance_portal_allowed(other_id) OR public.has_role(other_id, 'finance_admin') THEN
    RAISE EXCEPTION 'A customer received Finance access.';
  END IF;

  -- Reproduce a signup that created Auth before the profile was re-keyed.
  -- The role guard refuses to park finance_admin on an id with no Auth user,
  -- so construct that broken state with triggers paused, then restore them.
  SET session_replication_role = replica;
  UPDATE public.user_roles SET user_id = reserved_id
  WHERE user_id = finance_id AND role = 'finance_admin';
  UPDATE public.profiles SET id = reserved_id, status = 'pending', is_verified = false
  WHERE id = finance_id;
  DELETE FROM public.finance_portal_accounts WHERE user_id = finance_id;
  INSERT INTO public.user_roles (user_id, role) VALUES (finance_id, 'customer');
  SET session_replication_role = origin;
  IF public.finance_portal_allowed(finance_id) OR public.has_role(finance_id, 'finance_admin') THEN
    RAISE EXCEPTION 'An unlinked Finance identity was granted access.';
  END IF;
END $$;

\ir ../supabase/migrations/20261230140000_finance_verified_access.sql

DO $$
DECLARE
  finance_id uuid;
  other_id uuid;
BEGIN
  SELECT id INTO STRICT finance_id FROM auth.users WHERE email = public.designated_finance_email();
  SELECT id INTO STRICT other_id FROM auth.users WHERE email = 'finance.other@example.com';

  IF NOT EXISTS (SELECT 1 FROM public.profiles WHERE id = finance_id AND status = 'active' AND is_verified)
     OR EXISTS (SELECT 1 FROM public.profiles WHERE lower(email) = public.designated_finance_email() AND id <> finance_id)
     OR NOT public.has_role(finance_id, 'finance_admin')
     OR public.has_role(finance_id, 'customer')
     OR NOT public.finance_portal_allowed(finance_id) THEN
    RAISE EXCEPTION 'The verified Finance identity was not repaired onto the Auth user.';
  END IF;
  IF public.finance_portal_allowed(other_id) OR NOT public.has_role(other_id, 'customer') THEN
    RAISE EXCEPTION 'Repair changed an ordinary customer.';
  END IF;
  IF (SELECT count(*) FROM public.profiles WHERE lower(email) = public.designated_finance_email()) <> 1 THEN
    RAISE EXCEPTION 'Repair created a second Finance profile.';
  END IF;
END $$;
