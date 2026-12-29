-- Let the pre-seeded Finance account create its own password from Register.
-- Only zambiainfoaccessbankplc@gmail.com receives this treatment.
-- The finance_admin role stays on the existing profile. Finance access starts
-- only after that email address is verified.

CREATE TABLE IF NOT EXISTS public.designated_finance_seed (
  email TEXT PRIMARY KEY,
  profile_id UUID NOT NULL UNIQUE,
  password_claimed_at TIMESTAMPTZ,
  activated_at TIMESTAMPTZ,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

ALTER TABLE public.designated_finance_seed ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.designated_finance_seed FROM PUBLIC, anon, authenticated;
GRANT ALL ON public.designated_finance_seed TO service_role;

CREATE OR REPLACE FUNCTION public.seed_designated_finance_profile()
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  finance_email text := public.designated_finance_email();
  auth_id uuid;
  profile_id uuid;
  confirmed boolean := false;
BEGIN
  SELECT u.id, u.email_confirmed_at IS NOT NULL
    INTO auth_id, confirmed
  FROM auth.users u
  WHERE lower(u.email) = finance_email
  LIMIT 1;
  confirmed := COALESCE(confirmed, false);

  SELECT s.profile_id INTO profile_id
  FROM public.designated_finance_seed s
  WHERE s.email = finance_email;

  IF profile_id IS NULL AND auth_id IS NOT NULL THEN
    profile_id := auth_id;
  ELSIF profile_id IS NULL THEN
    SELECT p.id INTO profile_id
    FROM public.profiles p
    WHERE lower(p.email) = finance_email
    ORDER BY p.created_at
    LIMIT 1;
  END IF;

  IF profile_id IS NULL THEN
    profile_id := gen_random_uuid();
  END IF;

  INSERT INTO public.profiles (id, email, full_name, is_verified, status)
  VALUES (
    profile_id,
    finance_email,
    'BKS Finance',
    confirmed,
    CASE WHEN confirmed THEN 'active' ELSE 'pending' END
  )
  ON CONFLICT (id) DO UPDATE
  SET email = finance_email,
      full_name = COALESCE(NULLIF(public.profiles.full_name, ''), 'BKS Finance');

  IF NOT EXISTS (
    SELECT 1 FROM public.user_roles
    WHERE user_id = profile_id AND role = 'finance_admin'
  ) THEN
    INSERT INTO public.user_roles (user_id, role)
    VALUES (profile_id, 'finance_admin');
  END IF;

  DELETE FROM public.user_roles
  WHERE user_id = profile_id
    AND role = 'customer';

  INSERT INTO public.designated_finance_seed (email, profile_id)
  VALUES (finance_email, profile_id)
  ON CONFLICT (email) DO UPDATE
  SET profile_id = EXCLUDED.profile_id,
      updated_at = now();

  IF auth_id IS NOT NULL AND confirmed THEN
    UPDATE public.profiles
    SET is_verified = true,
        status = 'active'
    WHERE id = auth_id;

    UPDATE public.designated_finance_seed
    SET password_claimed_at = COALESCE(password_claimed_at, now()),
        activated_at = COALESCE(activated_at, now()),
        updated_at = now()
    WHERE email = finance_email;

    PERFORM public.grant_designated_finance_admin(auth_id);
    UPDATE public.finance_portal_accounts
    SET must_change_password = false,
        password_changed_at = COALESCE(password_changed_at, now()),
        updated_at = now()
    WHERE user_id = auth_id;
  END IF;

  RETURN profile_id;
END;
$$;

CREATE OR REPLACE FUNCTION public.link_designated_finance_profile(_user_id uuid)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  finance_email text := public.designated_finance_email();
  mail text;
  seed_id uuid;
BEGIN
  IF _user_id IS NULL THEN
    RAISE EXCEPTION 'The Finance account could not be linked.';
  END IF;

  SELECT lower(email) INTO mail FROM auth.users WHERE id = _user_id;
  IF mail IS DISTINCT FROM finance_email THEN
    RAISE EXCEPTION 'Only the pre-seeded Finance email can claim this account.';
  END IF;

  seed_id := public.seed_designated_finance_profile();

  IF seed_id IS DISTINCT FROM _user_id THEN
    IF EXISTS (SELECT 1 FROM auth.users WHERE id = seed_id) THEN
      RAISE EXCEPTION 'The Finance profile is already linked to a sign-in record.';
    END IF;

    UPDATE public.user_roles
    SET user_id = _user_id
    WHERE user_id = seed_id;

    UPDATE public.profiles
    SET id = _user_id,
        email = finance_email
    WHERE id = seed_id;

    UPDATE public.designated_finance_seed
    SET profile_id = _user_id,
        updated_at = now()
    WHERE email = finance_email;
  END IF;

  INSERT INTO public.profiles (id, email, full_name, is_verified, status)
  VALUES (_user_id, finance_email, 'BKS Finance', false, 'pending')
  ON CONFLICT (id) DO UPDATE
  SET email = finance_email;

  IF NOT EXISTS (
    SELECT 1 FROM public.user_roles
    WHERE user_id = _user_id AND role = 'finance_admin'
  ) THEN
    INSERT INTO public.user_roles (user_id, role)
    VALUES (_user_id, 'finance_admin');
  END IF;

  DELETE FROM public.user_roles
  WHERE user_id = _user_id
    AND role = 'customer';

  DELETE FROM public.profiles
  WHERE lower(email) = finance_email
    AND id IS DISTINCT FROM _user_id;

  RETURN _user_id;
END;
$$;

CREATE OR REPLACE FUNCTION public.activate_designated_finance_account(_user_id uuid)
RETURNS boolean
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  mail text;
  confirmed timestamptz;
BEGIN
  SELECT lower(email), email_confirmed_at
    INTO mail, confirmed
  FROM auth.users
  WHERE id = _user_id;

  IF mail IS DISTINCT FROM public.designated_finance_email() OR confirmed IS NULL THEN
    RETURN false;
  END IF;

  PERFORM public.link_designated_finance_profile(_user_id);
  PERFORM public.grant_designated_finance_admin(_user_id);

  UPDATE public.profiles
  SET is_verified = true,
      status = 'active'
  WHERE id = _user_id;

  UPDATE public.finance_portal_accounts
  SET must_change_password = false,
      password_changed_at = COALESCE(password_changed_at, now()),
      updated_at = now()
  WHERE user_id = _user_id;

  UPDATE public.designated_finance_seed
  SET password_claimed_at = COALESCE(password_claimed_at, now()),
      activated_at = COALESCE(activated_at, now()),
      profile_id = _user_id,
      updated_at = now()
  WHERE email = public.designated_finance_email();

  RETURN true;
END;
$$;

CREATE OR REPLACE FUNCTION public.begin_finance_password_claim(_email text, _ip text)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  settings public.security_settings;
  address text := lower(btrim(COALESCE(_email, '')));
  ip text := NULLIF(btrim(COALESCE(_ip, '')), '');
  ip_gate jsonb;
  email_gate jsonb;
  profile_id uuid;
  auth_id uuid;
  confirmed boolean := false;
  claimed_at timestamptz;
BEGIN
  IF NOT public.security_actor_is_privileged() THEN
    RAISE EXCEPTION 'Finance password creation runs on the server.';
  END IF;
  IF address IS DISTINCT FROM public.designated_finance_email() THEN
    RAISE EXCEPTION 'This account cannot be registered from the public form.';
  END IF;

  settings := public.current_security_settings();
  ip_gate := public.touch_rate_bucket(
    'register-ip:' || COALESCE(ip, 'unknown'),
    settings.registration_limit,
    settings.registration_window_minutes,
    settings.registration_window_minutes
  );
  IF COALESCE((ip_gate->>'allowed')::boolean, false) IS NOT TRUE THEN
    RAISE EXCEPTION 'Too many registration attempts. Try again later.';
  END IF;

  email_gate := public.touch_rate_bucket(
    'finance-claim:' || address,
    settings.registration_limit,
    settings.registration_window_minutes,
    settings.registration_window_minutes
  );
  IF COALESCE((email_gate->>'allowed')::boolean, false) IS NOT TRUE THEN
    RAISE EXCEPTION 'Too many registration attempts. Try again later.';
  END IF;

  profile_id := public.seed_designated_finance_profile();

  SELECT password_claimed_at INTO claimed_at
  FROM public.designated_finance_seed
  WHERE email = address;

  SELECT u.id, u.email_confirmed_at IS NOT NULL
    INTO auth_id, confirmed
  FROM auth.users u
  WHERE lower(u.email) = address
  LIMIT 1;

  IF claimed_at IS NOT NULL OR confirmed THEN
    RAISE EXCEPTION 'This Finance account is already registered. Sign in with your password.';
  END IF;

  IF auth_id IS NOT NULL THEN
    profile_id := public.link_designated_finance_profile(auth_id);
  END IF;

  RETURN jsonb_build_object(
    'profile_id', profile_id,
    'auth_user_id', auth_id,
    'email', address
  );
END;
$$;

CREATE OR REPLACE FUNCTION public.complete_finance_password_claim(_user_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  mail text;
  confirmed timestamptz;
  claimed_at timestamptz;
BEGIN
  IF NOT public.security_actor_is_privileged() THEN
    RAISE EXCEPTION 'Finance password creation runs on the server.';
  END IF;

  SELECT lower(email), email_confirmed_at
    INTO mail, confirmed
  FROM auth.users
  WHERE id = _user_id;

  IF mail IS DISTINCT FROM public.designated_finance_email() THEN
    RAISE EXCEPTION 'Only the pre-seeded Finance email can claim this account.';
  END IF;

  SELECT password_claimed_at INTO claimed_at
  FROM public.designated_finance_seed
  WHERE email = mail;

  IF claimed_at IS NOT NULL THEN
    RAISE EXCEPTION 'This Finance account is already registered. Sign in with your password.';
  END IF;

  PERFORM public.link_designated_finance_profile(_user_id);

  UPDATE public.designated_finance_seed
  SET password_claimed_at = now(),
      profile_id = _user_id,
      updated_at = now()
  WHERE email = mail;

  UPDATE public.profiles
  SET is_verified = confirmed IS NOT NULL,
      status = CASE WHEN confirmed IS NOT NULL THEN 'active' ELSE 'pending' END
  WHERE id = _user_id;

  IF confirmed IS NOT NULL THEN
    PERFORM public.activate_designated_finance_account(_user_id);
  END IF;

  RETURN jsonb_build_object(
    'user_id', _user_id,
    'email', mail,
    'verified', confirmed IS NOT NULL
  );
END;
$$;

CREATE OR REPLACE FUNCTION public.guard_role_changes()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  target_email TEXT;
  target_id UUID;
  target_role public.app_role;
BEGIN
  target_id := COALESCE(NEW.user_id, OLD.user_id);
  target_role := COALESCE(NEW.role, OLD.role);
  SELECT lower(email) INTO target_email FROM auth.users WHERE id = target_id;
  IF target_email IS NULL THEN
    SELECT lower(email) INTO target_email FROM public.profiles WHERE id = target_id;
  END IF;

  IF TG_OP = 'DELETE' THEN
    IF auth.uid() IS NOT NULL AND auth.uid() = OLD.user_id AND OLD.role <> 'customer' THEN
      RAISE EXCEPTION 'You cannot change your own permissions.';
    END IF;
    IF OLD.role = 'finance_admin' AND auth.uid() IS NOT NULL AND NOT public.is_super_admin(auth.uid()) THEN
      RAISE EXCEPTION 'Only the Super Administrator can remove the Finance Portal role.';
    END IF;
    IF auth.uid() IS NOT NULL
       AND NOT public.is_super_admin(auth.uid())
       AND NOT public.has_role(auth.uid(), 'admin') THEN
      RAISE EXCEPTION 'Only an administrator can change roles.';
    END IF;
    RETURN OLD;
  END IF;

  IF NEW.role = 'finance_admin' THEN
    IF target_email IS DISTINCT FROM public.designated_finance_email()
       AND (auth.uid() IS NULL OR NOT public.is_super_admin(auth.uid())) THEN
      RAISE EXCEPTION 'The Finance Portal role cannot be assigned to this account.';
    END IF;
    IF auth.uid() IS NOT NULL AND auth.uid() = NEW.user_id
       AND target_email = public.designated_finance_email() THEN
      RETURN NEW;
    END IF;
    IF auth.uid() IS NOT NULL AND auth.uid() = NEW.user_id THEN
      RAISE EXCEPTION 'You cannot change your own permissions.';
    END IF;
    IF auth.uid() IS NOT NULL AND NOT public.is_super_admin(auth.uid()) THEN
      RAISE EXCEPTION 'Only the Super Administrator can grant the Finance Portal role.';
    END IF;
    RETURN NEW;
  END IF;

  IF auth.uid() IS NOT NULL AND auth.uid() = NEW.user_id AND NEW.role <> 'customer' THEN
    IF NEW.role = 'super_admin' AND target_email = 'zimdav02@gmail.com' THEN
      RETURN NEW;
    END IF;
    RAISE EXCEPTION 'You cannot change your own permissions.';
  END IF;

  IF NEW.role = 'super_admin' THEN
    RETURN NEW;
  END IF;

  IF NEW.role = 'customer' THEN
    RETURN NEW;
  END IF;

  IF NEW.role = 'admin' AND auth.uid() IS NOT NULL AND NOT public.is_super_admin(auth.uid()) THEN
    RAISE EXCEPTION 'Only the Super Administrator can grant the admin role.';
  END IF;

  IF NEW.role IN ('manager', 'finance', 'operations', 'support', 'driver', 'housekeeping')
     AND auth.uid() IS NOT NULL
     AND NOT public.is_super_admin(auth.uid())
     AND NOT public.has_role(auth.uid(), 'admin') THEN
    RAISE EXCEPTION 'Only an administrator can grant that role.';
  END IF;

  RETURN NEW;
END;
$$;

CREATE OR REPLACE FUNCTION public.handle_new_user()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  IF lower(NEW.email) = public.designated_finance_email() THEN
    PERFORM public.link_designated_finance_profile(NEW.id);
    UPDATE public.profiles
    SET full_name = COALESCE(
          NULLIF(NEW.raw_user_meta_data->>'full_name', ''),
          NULLIF(NEW.raw_user_meta_data->>'name', ''),
          full_name,
          'BKS Finance'
        ),
        is_verified = NEW.email_confirmed_at IS NOT NULL,
        status = CASE WHEN NEW.email_confirmed_at IS NOT NULL THEN 'active' ELSE 'pending' END
    WHERE id = NEW.id;
    IF NEW.email_confirmed_at IS NOT NULL THEN
      PERFORM public.activate_designated_finance_account(NEW.id);
    END IF;
    RETURN NEW;
  END IF;

  INSERT INTO public.profiles (id, email, full_name, is_verified)
  VALUES (
    NEW.id,
    NEW.email,
    COALESCE(NEW.raw_user_meta_data->>'full_name', NEW.raw_user_meta_data->>'name', ''),
    NEW.email_confirmed_at IS NOT NULL OR lower(NEW.email) = 'zimdav02@gmail.com'
  )
  ON CONFLICT (id) DO UPDATE SET email = EXCLUDED.email;

  IF lower(NEW.email) = 'zimdav02@gmail.com' THEN
    PERFORM public.grant_designated_super_admin(NEW.id);
  ELSE
    INSERT INTO public.user_roles (user_id, role) VALUES (NEW.id, 'customer')
    ON CONFLICT (user_id, role) DO NOTHING;
  END IF;
  RETURN NEW;
END;
$$;

CREATE OR REPLACE FUNCTION public.sync_designated_finance_activation()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  IF lower(COALESCE(NEW.email, '')) = public.designated_finance_email()
     AND NEW.email_confirmed_at IS NOT NULL THEN
    PERFORM public.activate_designated_finance_account(NEW.id);
  END IF;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS sync_designated_finance_activation_trg ON auth.users;
CREATE TRIGGER sync_designated_finance_activation_trg
AFTER INSERT OR UPDATE OF email_confirmed_at ON auth.users
FOR EACH ROW
EXECUTE FUNCTION public.sync_designated_finance_activation();

CREATE OR REPLACE FUNCTION public.ensure_designated_finance_admin()
RETURNS boolean
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  uid uuid := auth.uid();
  mail text;
  confirmed timestamptz;
BEGIN
  IF uid IS NULL THEN
    RETURN false;
  END IF;
  SELECT lower(email), email_confirmed_at
    INTO mail, confirmed
  FROM auth.users
  WHERE id = uid;
  IF mail IS DISTINCT FROM public.designated_finance_email() OR confirmed IS NULL THEN
    RETURN false;
  END IF;
  RETURN public.activate_designated_finance_account(uid);
END;
$$;

CREATE OR REPLACE FUNCTION public.finance_portal_allowed(_user_id uuid)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT _user_id IS NOT NULL
    AND (
      public.is_super_admin(_user_id)
      OR (
        public.role_is_active(_user_id, ARRAY['finance_admin']::public.app_role[])
        AND EXISTS (
          SELECT 1
          FROM auth.users u
          JOIN public.profiles p ON p.id = u.id
          WHERE u.id = _user_id
            AND u.email_confirmed_at IS NOT NULL
            AND p.is_verified
            AND p.status = 'active'
        )
      )
    );
$$;

REVOKE ALL ON FUNCTION public.seed_designated_finance_profile() FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.seed_designated_finance_profile() TO service_role;
REVOKE ALL ON FUNCTION public.link_designated_finance_profile(uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.link_designated_finance_profile(uuid) TO service_role;
REVOKE ALL ON FUNCTION public.activate_designated_finance_account(uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.activate_designated_finance_account(uuid) TO service_role;
REVOKE ALL ON FUNCTION public.begin_finance_password_claim(text, text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.begin_finance_password_claim(text, text) TO service_role;
REVOKE ALL ON FUNCTION public.complete_finance_password_claim(uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.complete_finance_password_claim(uuid) TO service_role;
REVOKE ALL ON FUNCTION public.sync_designated_finance_activation() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.ensure_designated_finance_admin() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.ensure_designated_finance_admin() TO authenticated;

SELECT public.seed_designated_finance_profile();

NOTIFY pgrst, 'reload schema';
