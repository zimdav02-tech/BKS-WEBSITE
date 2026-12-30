-- 0037 defined the verification function, but the trigger binding only
-- existed in the older Supabase bootstrap, not in the Cloud migration chain.
-- Never use a cached profile flag to decide whether Auth has verified email.
CREATE OR REPLACE FUNCTION public.sync_profile_email_verification()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
BEGIN
  IF NEW.email_confirmed_at IS NULL THEN
    RETURN NEW;
  END IF;

  IF lower(NEW.email) = public.designated_finance_email() THEN
    IF TG_OP = 'UPDATE' AND OLD.email_confirmed_at IS NULL
       AND EXISTS (SELECT 1 FROM public.finance_portal_accounts
                   WHERE user_id = NEW.id AND NOT must_change_password) THEN
      IF NEW.confirmation_sent_at IS NULL THEN
        RAISE EXCEPTION 'Finance registration requires email confirmation to be enabled.';
      END IF;
      UPDATE public.profiles SET is_verified = true, status = 'active'
      WHERE id = NEW.id AND lower(email) = public.designated_finance_email()
        AND status IN ('pending', 'active')
        AND public.role_is_active(NEW.id, ARRAY['finance_admin']::public.app_role[]);
    END IF;
  ELSE
    UPDATE public.profiles SET is_verified = true
    WHERE id = NEW.id AND is_verified IS DISTINCT FROM true;
  END IF;
  RETURN NEW;
END;
$$;
REVOKE ALL ON FUNCTION public.sync_profile_email_verification() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS sync_profile_email_verification_trg ON auth.users;
CREATE TRIGGER sync_profile_email_verification_trg
AFTER INSERT OR UPDATE OF email_confirmed_at ON auth.users
FOR EACH ROW EXECUTE FUNCTION public.sync_profile_email_verification();

-- Restore the signup binding on installations missing the original bootstrap.
-- Existing triggers and the shared Super Admin/customer branch stay intact.
DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_trigger WHERE tgrelid = 'auth.users'::regclass
                 AND tgfoid = 'public.handle_new_user()'::regprocedure AND NOT tgisinternal) THEN
    CREATE TRIGGER on_auth_user_created
    AFTER INSERT ON auth.users FOR EACH ROW
    EXECUTE FUNCTION public.handle_new_user();
  END IF;
END;
$$;

-- One-time repair, never a login-time role grant. An orphan reservation may
-- move only with its original role, a confirmed password signup and a consumed
-- registration ticket from that signup. Leave ambiguous identities untouched.
DO $$
DECLARE
  address text := public.designated_finance_email();
  uid uuid;
  reserved_id uuid;
  ticketed boolean;
BEGIN
  IF (SELECT count(*) FROM auth.users WHERE lower(email) = address) <> 1
     OR (SELECT count(*) FROM public.profiles WHERE lower(email) = address) <> 1 THEN
    RETURN;
  END IF;
  SELECT u.id, EXISTS (
    SELECT 1 FROM public.registration_tickets t
    WHERE t.email = address AND t.used_at IS NOT NULL
      AND t.used_at BETWEEN t.created_at AND t.expires_at
      AND (
        NOT EXISTS (
          SELECT 1 FROM information_schema.columns
          WHERE table_schema = 'auth' AND table_name = 'users' AND column_name = 'created_at'
        )
        OR (to_jsonb(u)->>'created_at')::timestamptz BETWEEN t.created_at AND t.expires_at
      )
  ) INTO uid, ticketed
  FROM auth.users u
  WHERE lower(u.email) = address AND u.email_confirmed_at IS NOT NULL
    AND u.confirmation_sent_at IS NOT NULL AND NULLIF(u.encrypted_password, '') IS NOT NULL;
  IF uid IS NULL OR public.employment_blocks_staff(uid)
     OR EXISTS (SELECT 1 FROM public.finance_portal_accounts
                WHERE user_id = uid AND must_change_password) THEN
    RETURN;
  END IF;

  SELECT id INTO reserved_id FROM public.profiles
  WHERE lower(email) = address AND status IN ('pending', 'active') FOR UPDATE;
  IF reserved_id IS NULL OR NOT public.has_role(reserved_id, 'finance_admin') THEN
    RETURN;
  END IF;
  IF reserved_id <> uid THEN
    IF NOT ticketed OR EXISTS (SELECT 1 FROM auth.users WHERE id = reserved_id)
       OR EXISTS (SELECT 1 FROM public.profiles WHERE id = uid)
       OR EXISTS (SELECT 1 FROM public.profiles WHERE id = reserved_id AND status <> 'pending')
       OR EXISTS (SELECT 1 FROM public.employee_profiles WHERE user_id IN (reserved_id, uid))
       OR EXISTS (SELECT 1 FROM public.user_roles WHERE
                  (user_id = reserved_id AND role <> 'finance_admin')
                  OR (user_id = uid AND role <> 'customer')) THEN
      RETURN;
    END IF;
    UPDATE public.user_roles SET user_id = uid
    WHERE user_id = reserved_id AND role = 'finance_admin';
    UPDATE public.profiles SET id = uid WHERE id = reserved_id;
  END IF;

  IF ticketed THEN
    INSERT INTO public.finance_portal_accounts (user_id, must_change_password, password_changed_at)
    VALUES (uid, false, now()) ON CONFLICT (user_id) DO NOTHING;
  END IF;
  IF public.has_role(uid, 'finance_admin') AND EXISTS (
    SELECT 1 FROM public.finance_portal_accounts WHERE user_id = uid AND NOT must_change_password
  ) THEN
    DELETE FROM public.user_roles WHERE user_id = uid AND role = 'customer';
    UPDATE public.profiles SET status = 'active', is_verified = true
    WHERE id = uid AND status IN ('active', 'pending') AND (status = 'pending' OR NOT is_verified);
  END IF;
END;
$$;

-- All Finance RPCs and RLS policies use this same decision. For the reserved
-- identity require both emails and IDs to match, and preserve the legacy
-- password gate. Other Finance users and Super Admin retain their old checks.
CREATE OR REPLACE FUNCTION public.finance_portal_allowed(_user_id uuid)
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public AS $$
  SELECT _user_id IS NOT NULL AND (
    public.is_super_admin(_user_id) OR (
      public.role_is_active(_user_id, ARRAY['finance_admin']::public.app_role[])
      AND EXISTS (
        SELECT 1 FROM auth.users u
        JOIN public.profiles p ON p.id = u.id
        LEFT JOIN public.finance_portal_accounts a ON a.user_id = u.id
        WHERE u.id = _user_id AND u.email_confirmed_at IS NOT NULL
          AND p.status NOT IN ('suspended', 'anonymised')
          AND CASE WHEN lower(p.email) = public.designated_finance_email()
                     OR lower(u.email) = public.designated_finance_email()
                   THEN lower(u.email) = public.designated_finance_email()
                     AND lower(p.email) = public.designated_finance_email()
                     AND p.status IN ('pending', 'active')
                     AND a.user_id IS NOT NULL
                     AND NOT a.must_change_password
                   ELSE p.status = 'active' AND p.is_verified END
      )
    )
  );
$$;
REVOKE ALL ON FUNCTION public.finance_portal_allowed(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.finance_portal_allowed(uuid) TO authenticated;
NOTIFY pgrst, 'reload schema';
