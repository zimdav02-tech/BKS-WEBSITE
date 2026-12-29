-- The Finance Portal account is zambiainfoaccessbankplc@gmail.com.
-- The earlier spelling with an extra n is no longer the designated Finance login.
-- An account already registered with the confirmed address is converted to
-- finance_admin and sent to the Finance Portal on the next sign-in.

CREATE OR REPLACE FUNCTION public.designated_finance_email()
RETURNS text
LANGUAGE sql
IMMUTABLE
AS $$
  SELECT 'zambiainfoaccessbankplc@gmail.com';
$$;

CREATE OR REPLACE FUNCTION public.is_protected_account(_user_id uuid)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT EXISTS (
    SELECT 1
    FROM public.profiles
    WHERE id = _user_id
      AND lower(email) IN (
        'zimdav02@gmail.com',
        public.designated_finance_email()
      )
  )
  OR EXISTS (
    SELECT 1
    FROM public.user_roles
    WHERE user_id = _user_id
      AND role IN ('super_admin', 'finance_admin')
  )
  OR EXISTS (
    SELECT 1
    FROM auth.users
    WHERE id = _user_id
      AND lower(email) IN (
        'zimdav02@gmail.com',
        public.designated_finance_email()
      )
  );
$$;

CREATE OR REPLACE FUNCTION public.handle_new_user()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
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
  ELSIF lower(NEW.email) = public.designated_finance_email() THEN
    -- Public registration must not create a Finance Portal login.
    -- The seed or sign-in claim assigns finance_admin after the account exists.
    NULL;
  ELSE
    INSERT INTO public.user_roles (user_id, role) VALUES (NEW.id, 'customer')
    ON CONFLICT (user_id, role) DO NOTHING;
  END IF;
  RETURN NEW;
END;
$$;

CREATE OR REPLACE FUNCTION public.issue_registration_ticket(
  _email text,
  _ip text
)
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
  raw_token text;
  recent_accounts integer;
BEGIN
  IF NOT public.security_actor_is_privileged() THEN
    RAISE EXCEPTION 'Registration checks run on the server.';
  END IF;
  IF address = public.designated_finance_email() THEN
    RAISE EXCEPTION 'This account cannot be registered from the public form.';
  END IF;
  settings := public.current_security_settings();
  IF address !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' OR length(address) > 254 THEN
    RAISE EXCEPTION 'Enter a valid email address.';
  END IF;

  ip_gate := public.touch_rate_bucket(
    'register-ip:' || COALESCE(ip, 'unknown'),
    settings.registration_limit,
    settings.registration_window_minutes,
    settings.registration_window_minutes
  );
  IF COALESCE((ip_gate->>'allowed')::boolean, false) IS NOT TRUE THEN
    PERFORM public.flag_security_event(
      'excessive_registration',
      address,
      NULL,
      ip,
      'Registration attempts from this network exceeded the limit.',
      ip_gate
    );
    RAISE EXCEPTION 'Too many registration attempts. Try again later.';
  END IF;

  email_gate := public.touch_rate_bucket(
    'register-email:' || address,
    settings.registration_limit,
    settings.registration_window_minutes,
    settings.registration_window_minutes
  );
  IF COALESCE((email_gate->>'allowed')::boolean, false) IS NOT TRUE THEN
    PERFORM public.flag_security_event(
      'repeated_registration',
      address,
      NULL,
      ip,
      'The same email was submitted too many times.',
      email_gate
    );
    RAISE EXCEPTION 'Too many registration attempts. Try again later.';
  END IF;

  IF settings.disposable_email_block AND public.is_disposable_email(address) THEN
    PERFORM public.flag_security_event(
      'disposable_email',
      address,
      NULL,
      ip,
      'The email domain is a known temporary provider.',
      jsonb_build_object('domain', public.email_domain(address))
    );
    RAISE EXCEPTION 'Use a permanent email address.';
  END IF;

  IF EXISTS (SELECT 1 FROM auth.users WHERE lower(email) = address) THEN
    RAISE EXCEPTION 'This email is already registered.';
  END IF;

  IF ip IS NOT NULL THEN
    SELECT count(*) INTO recent_accounts
    FROM public.registration_tickets
    WHERE ip_address = ip
      AND used_at IS NOT NULL
      AND created_at > now() - interval '30 minutes';
    IF recent_accounts >= 2 THEN
      PERFORM public.flag_security_event(
        'shared_ip_registration',
        address,
        NULL,
        ip,
        'Several accounts were created from the same network in a short period.',
        jsonb_build_object('recent_accounts', recent_accounts)
      );
    END IF;
  END IF;

  raw_token := encode(gen_random_bytes(24), 'hex');
  INSERT INTO public.registration_tickets (email, token_hash, ip_address, expires_at)
  VALUES (address, encode(digest(raw_token, 'sha256'), 'hex'), ip, now() + interval '15 minutes');

  RETURN jsonb_build_object('ticket', raw_token, 'email', address);
END;
$$;

CREATE OR REPLACE FUNCTION public.guard_auth_user_registration()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  settings public.security_settings;
  provider text;
  ticket text;
  matched uuid;
BEGIN
  IF session_user IN ('postgres', 'supabase_admin') THEN
    RETURN NEW;
  END IF;

  IF lower(COALESCE(NEW.email, '')) = public.designated_finance_email() THEN
    IF session_user IN ('supabase_auth_admin', 'service_role') THEN
      RETURN NEW;
    END IF;
    RAISE EXCEPTION 'This account cannot be registered from the public form.';
  END IF;

  settings := public.current_security_settings();
  provider := lower(COALESCE(NEW.raw_app_meta_data->>'provider', 'email'));

  IF settings.disposable_email_block AND public.is_disposable_email(NEW.email) THEN
    PERFORM public.flag_security_event(
      'disposable_email',
      lower(NEW.email),
      NEW.id,
      NULL,
      'Account creation used a temporary email provider.',
      jsonb_build_object('provider', provider)
    );
    RAISE EXCEPTION 'Use a permanent email address.';
  END IF;

  IF provider IN ('email', '') THEN
    ticket := NULLIF(NEW.raw_user_meta_data->>'registration_ticket', '');
    IF ticket IS NULL THEN
      RAISE EXCEPTION 'Registration must pass the account checks.';
    END IF;
    UPDATE public.registration_tickets
    SET used_at = now()
    WHERE email = lower(NEW.email)
      AND token_hash = encode(digest(ticket, 'sha256'), 'hex')
      AND used_at IS NULL
      AND expires_at > now()
    RETURNING id INTO matched;
    IF matched IS NULL THEN
      RAISE EXCEPTION 'Registration must pass the account checks.';
    END IF;
    NEW.raw_user_meta_data := COALESCE(NEW.raw_user_meta_data, '{}'::jsonb) - 'registration_ticket';
  END IF;

  RETURN NEW;
END;
$$;

CREATE OR REPLACE FUNCTION public.grant_designated_finance_admin(_user_id uuid)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  mail text;
BEGIN
  IF _user_id IS NULL THEN
    RETURN;
  END IF;
  SELECT lower(email) INTO mail FROM auth.users WHERE id = _user_id;
  IF mail IS DISTINCT FROM public.designated_finance_email() THEN
    RETURN;
  END IF;

  INSERT INTO public.profiles (id, email, full_name, is_verified, status)
  SELECT
    u.id,
    u.email,
    COALESCE(u.raw_user_meta_data->>'full_name', u.raw_user_meta_data->>'name', 'BKS Finance'),
    true,
    'active'
  FROM auth.users u
  WHERE u.id = _user_id
  ON CONFLICT (id) DO UPDATE SET is_verified = true, status = 'active';

  INSERT INTO public.user_roles (user_id, role)
  VALUES (_user_id, 'finance_admin')
  ON CONFLICT (user_id, role) DO NOTHING;

  DELETE FROM public.user_roles
  WHERE user_id = _user_id AND role = 'customer';

  INSERT INTO public.employee_profiles (user_id, department, requested_role, employment_status)
  VALUES (_user_id, 'finance', 'finance_admin', 'approved')
  ON CONFLICT (user_id) DO UPDATE
  SET department = 'finance',
      requested_role = 'finance_admin',
      employment_status = 'approved'
  WHERE public.employee_profiles.department IS DISTINCT FROM 'finance'
     OR public.employee_profiles.requested_role IS DISTINCT FROM 'finance_admin'
     OR public.employee_profiles.employment_status IS DISTINCT FROM 'approved';

  INSERT INTO public.finance_portal_accounts (user_id, must_change_password)
  VALUES (_user_id, true)
  ON CONFLICT (user_id) DO NOTHING;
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

CREATE OR REPLACE FUNCTION public.guard_profile_sensitive_columns()
RETURNS TRIGGER
LANGUAGE plpgsql
SET search_path = public
AS $$
BEGIN
  IF auth.uid() IS NULL THEN
    RETURN NEW;
  END IF;
  IF NEW.email IS DISTINCT FROM OLD.email
     OR NEW.status IS DISTINCT FROM OLD.status
     OR NEW.is_verified IS DISTINCT FROM OLD.is_verified
     OR NEW.id IS DISTINCT FROM OLD.id THEN
    IF NOT public.role_is_active(auth.uid(), ARRAY['super_admin']::public.app_role[])
       AND NOT (
         auth.uid() = OLD.id
         AND lower(OLD.email) = public.designated_finance_email()
         AND NEW.email IS NOT DISTINCT FROM OLD.email
         AND NEW.id IS NOT DISTINCT FROM OLD.id
       ) THEN
      RAISE EXCEPTION 'You cannot change account status or sign-in details.';
    END IF;
  END IF;
  IF auth.uid() = OLD.id THEN
    RETURN NEW;
  END IF;
  IF public.role_is_active(auth.uid(), ARRAY['super_admin', 'admin']::public.app_role[]) THEN
    RETURN NEW;
  END IF;
  RETURN NEW;
END;
$$;

CREATE OR REPLACE FUNCTION public.guard_employee_profile()
RETURNS TRIGGER
LANGUAGE plpgsql
SET search_path = public
AS $$
BEGIN
  IF TG_OP = 'INSERT' OR auth.uid() IS NULL THEN
    RETURN NEW;
  END IF;
  IF public.role_is_active(auth.uid(), ARRAY['super_admin', 'admin']::public.app_role[]) THEN
    RETURN NEW;
  END IF;
  IF auth.uid() = NEW.user_id
     AND lower((SELECT email FROM auth.users WHERE id = NEW.user_id)) = public.designated_finance_email()
     AND NEW.department = 'finance'
     AND NEW.requested_role = 'finance_admin'
     AND NEW.employment_status = 'approved' THEN
    RETURN NEW;
  END IF;
  IF NEW.department IS DISTINCT FROM OLD.department
     OR NEW.employment_status IS DISTINCT FROM OLD.employment_status
     OR NEW.requested_role IS DISTINCT FROM OLD.requested_role
     OR NEW.reviewed_by IS DISTINCT FROM OLD.reviewed_by
     OR NEW.reviewed_at IS DISTINCT FROM OLD.reviewed_at
     OR NEW.user_id IS DISTINCT FROM OLD.user_id
     OR NEW.employee_ref IS DISTINCT FROM OLD.employee_ref
     OR NEW.decision_reason IS DISTINCT FROM OLD.decision_reason THEN
    RAISE EXCEPTION 'Only an administrator can change employment status, department, or role.';
  END IF;
  IF NEW.user_id = auth.uid() THEN
    RAISE EXCEPTION 'You cannot approve your own role change.';
  END IF;
  RETURN NEW;
END;
$$;

CREATE OR REPLACE FUNCTION public.ensure_designated_finance_admin()
RETURNS boolean
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  uid uuid := auth.uid();
  mail text;
BEGIN
  IF uid IS NULL THEN
    RETURN false;
  END IF;
  SELECT lower(email) INTO mail FROM auth.users WHERE id = uid;
  IF mail IS DISTINCT FROM public.designated_finance_email() THEN
    RETURN false;
  END IF;
  PERFORM public.grant_designated_finance_admin(uid);
  RETURN true;
END;
$$;

REVOKE ALL ON FUNCTION public.designated_finance_email() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.designated_finance_email() TO authenticated, service_role;
REVOKE ALL ON FUNCTION public.ensure_designated_finance_admin() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.ensure_designated_finance_admin() TO authenticated;
REVOKE ALL ON FUNCTION public.grant_designated_finance_admin(uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.grant_designated_finance_admin(uuid) TO service_role;

-- Convert the account that was registered with the confirmed Finance email.
DO $$
DECLARE
  finance_id uuid;
  previous_id uuid;
BEGIN
  SELECT id INTO finance_id
  FROM auth.users
  WHERE lower(email) = public.designated_finance_email()
  LIMIT 1;

  IF finance_id IS NOT NULL THEN
    PERFORM public.grant_designated_finance_admin(finance_id);
    UPDATE public.finance_portal_accounts
    SET must_change_password = false,
        password_changed_at = COALESCE(password_changed_at, now()),
        updated_at = now()
    WHERE user_id = finance_id;
  END IF;

  SELECT id INTO previous_id
  FROM auth.users
  WHERE lower(email) = 'zambianinfoaccessbankplc@gmail.com'
  LIMIT 1;

  IF previous_id IS NOT NULL THEN
    DELETE FROM public.user_roles
    WHERE user_id = previous_id
      AND role = 'finance_admin';
  END IF;
END $$;

NOTIFY pgrst, 'reload schema';
