-- Repair notification recipients before applying the original pending Finance sources.
CREATE OR REPLACE FUNCTION public.audit_employee_profile()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_action text;
  v_title text;
  v_body text;
BEGIN
  IF TG_OP = 'INSERT' AND NEW.employment_status = 'pending' THEN
    v_action := 'employee.applied';
    v_title := 'New employee application';
  ELSIF TG_OP = 'UPDATE' AND NEW.employment_status IS DISTINCT FROM OLD.employment_status AND OLD.employment_status = 'suspended' AND NEW.employment_status = 'approved' THEN
    v_action := 'employee.reactivated';
    v_title := 'Employee account reactivated';
  ELSIF TG_OP = 'UPDATE' AND NEW.employment_status IS DISTINCT FROM OLD.employment_status AND NEW.employment_status = 'approved' THEN
    v_action := 'employee.approved';
    v_title := 'Employee application approved';
  ELSIF TG_OP = 'INSERT' AND NEW.employment_status = 'approved' THEN
    v_action := 'employee.approved';
    v_title := 'Employee application approved';
  ELSIF TG_OP = 'UPDATE' AND NEW.employment_status IS DISTINCT FROM OLD.employment_status AND NEW.employment_status = 'rejected' THEN
    v_action := 'employee.rejected';
    v_title := 'Employee application rejected';
  ELSIF TG_OP = 'UPDATE' AND NEW.employment_status IS DISTINCT FROM OLD.employment_status AND NEW.employment_status = 'suspended' THEN
    v_action := 'employee.suspended';
    v_title := 'Employee account suspended';
  ELSIF TG_OP = 'UPDATE' AND NEW.requested_role IS DISTINCT FROM OLD.requested_role THEN
    v_action := 'employee.role_changed';
    v_title := 'Employee role updated';
  ELSIF TG_OP = 'UPDATE' AND NEW.department IS DISTINCT FROM OLD.department THEN
    v_action := 'employee.department_changed';
    v_title := 'Employee department updated';
  ELSIF TG_OP = 'UPDATE' AND (
    NEW.job_title IS DISTINCT FROM OLD.job_title
    OR NEW.staff_note IS DISTINCT FROM OLD.staff_note
    OR NEW.decision_reason IS DISTINCT FROM OLD.decision_reason
  ) THEN
    v_action := 'employee.updated';
    v_title := NULL;
  ELSE
    RETURN NEW;
  END IF;

  INSERT INTO public.audit_logs (actor_id, actor_email, action, entity_type, entity_id, details)
  VALUES (
    auth.uid(),
    (SELECT email FROM public.profiles WHERE id = auth.uid()),
    v_action,
    'employee_profiles',
    NEW.user_id::text,
    jsonb_build_object(
      'before', CASE WHEN TG_OP = 'INSERT' THEN NULL ELSE to_jsonb(OLD) END,
      'after', to_jsonb(NEW),
      'reason', NEW.decision_reason,
      'roles', (SELECT COALESCE(array_agg(role::text ORDER BY role::text), ARRAY[]::text[]) FROM public.user_roles WHERE user_id = NEW.user_id)
    )
  );

  IF v_title IS NOT NULL AND TG_OP = 'INSERT' AND NEW.employment_status = 'pending' THEN
    INSERT INTO public.notifications (user_id, title, description, category, action_url)
    SELECT DISTINCT ur.user_id, v_title, COALESCE(NEW.employee_ref, NEW.requested_role::text), 'employee', '/admin/employees'
    FROM public.user_roles ur
    JOIN auth.users recipient ON recipient.id = ur.user_id
    WHERE ur.role IN ('super_admin', 'admin')
      AND ur.user_id <> NEW.user_id
      AND NOT public.employment_blocks_staff(ur.user_id);
  ELSIF v_title IS NOT NULL AND NEW.employment_status IS DISTINCT FROM 'pending' THEN
    v_body := COALESCE(NEW.decision_reason, NEW.employee_ref, v_title);
    INSERT INTO public.notifications (user_id, title, description, category, action_url)
    VALUES (NEW.user_id, v_title, v_body, 'employee', '/portal/employment');
    INSERT INTO public.notifications (user_id, title, description, category, action_url)
    SELECT DISTINCT ur.user_id, v_title, COALESCE(NEW.employee_ref, v_body), 'employee', '/admin/employees'
    FROM public.user_roles ur
    JOIN auth.users recipient ON recipient.id = ur.user_id
    WHERE ur.role IN ('super_admin', 'admin')
      AND ur.user_id <> NEW.user_id
      AND NOT public.employment_blocks_staff(ur.user_id);
  END IF;
  RETURN NEW;
END;
$$;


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

-- 0035 reserved a profile UUID and role, even on installations without an
-- Auth user. Keep those rows: the administrative seed uses that exact UUID.
-- Supabase Auth owns credentials, verification, link expiry and replay checks.
DROP TRIGGER IF EXISTS sync_designated_finance_activation_trg ON auth.users;
DROP FUNCTION IF EXISTS public.sync_designated_finance_activation();
DROP FUNCTION IF EXISTS public.begin_finance_password_claim(text, text);
DROP FUNCTION IF EXISTS public.complete_finance_password_claim(uuid);
DROP FUNCTION IF EXISTS public.ensure_designated_finance_admin();
DROP FUNCTION IF EXISTS public.activate_designated_finance_account(uuid);
DROP FUNCTION IF EXISTS public.link_designated_finance_profile(uuid);
DROP FUNCTION IF EXISTS public.seed_designated_finance_profile();

-- Like grant_designated_super_admin, derive identity from auth.users, never
-- from signup metadata. Only the seed/trigger can provision this account.
CREATE OR REPLACE FUNCTION public.grant_designated_finance_admin(_user_id uuid)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE
  address text := public.designated_finance_email();
BEGIN
  IF NOT EXISTS (SELECT 1 FROM auth.users WHERE id = _user_id AND lower(email) = address)
     OR NOT EXISTS (SELECT 1 FROM public.profiles WHERE id = _user_id AND lower(email) = address) THEN
    RAISE EXCEPTION 'Finance identity does not match the reserved profile.';
  END IF;

  INSERT INTO public.user_roles (user_id, role) VALUES (_user_id, 'finance_admin')
  ON CONFLICT (user_id, role) DO NOTHING;
  DELETE FROM public.user_roles WHERE user_id = _user_id AND role = 'customer';

  INSERT INTO public.finance_portal_accounts (user_id, must_change_password)
  VALUES (_user_id, true) ON CONFLICT (user_id) DO NOTHING;
END;
$$;
REVOKE ALL ON FUNCTION public.grant_designated_finance_admin(uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.grant_designated_finance_admin(uuid) TO service_role;

-- Shared on_auth_user_created trigger. Only Admin.createUser can specify
-- the reserved UUID. GoTrue may write app_metadata *after* this trigger.
CREATE OR REPLACE FUNCTION public.handle_new_user()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
BEGIN
  IF lower(NEW.email) = public.designated_finance_email() THEN
    IF NOT public.has_role(NEW.id, 'finance_admin') THEN
      RAISE EXCEPTION 'Finance requires the administrative seed.';
    END IF;
    PERFORM public.grant_designated_finance_admin(NEW.id);
    RETURN NEW;
  END IF;

  INSERT INTO public.profiles (id, email, full_name, is_verified)
  VALUES (
    NEW.id, NEW.email,
    COALESCE(NEW.raw_user_meta_data->>'full_name', NEW.raw_user_meta_data->>'name', ''),
    NEW.email_confirmed_at IS NOT NULL OR lower(NEW.email) = 'zimdav02@gmail.com'
  ) ON CONFLICT (id) DO UPDATE SET email = EXCLUDED.email;

  IF lower(NEW.email) = 'zimdav02@gmail.com' THEN
    PERFORM public.grant_designated_super_admin(NEW.id);
  ELSE
    INSERT INTO public.user_roles (user_id, role) VALUES (NEW.id, 'customer')
    ON CONFLICT (user_id, role) DO NOTHING;
  END IF;
  RETURN NEW;
END;
$$;

-- Upgrade existing identities without changing their UUID, name, password,
-- suspension, or activation timestamp. A confirmed OAuth-only account still
-- needs a password. Never silently pick one of two conflicting identities.
DO $$
DECLARE
  address text := public.designated_finance_email();
  reserved_id uuid;
  needs_password boolean;
BEGIN
  SELECT id INTO STRICT reserved_id FROM public.profiles WHERE lower(email) = address;
  IF EXISTS (SELECT 1 FROM auth.users
             WHERE (lower(email) = address AND id <> reserved_id)
                OR (id = reserved_id AND lower(email) IS DISTINCT FROM address)) THEN
    RAISE EXCEPTION 'Finance profile and Auth IDs disagree; reconcile before seeding.';
  END IF;
  -- GoTrue can generate a random hash for a passwordless Admin creation.
  -- Reapplying after verification must not mistake that hash for user setup.
  SELECT u.email_confirmed_at IS NULL OR NULLIF(u.encrypted_password, '') IS NULL
         OR COALESCE(a.must_change_password, false)
    INTO needs_password FROM auth.users u
    LEFT JOIN public.finance_portal_accounts a ON a.user_id = u.id
    WHERE u.id = reserved_id;
  IF FOUND THEN
    PERFORM public.grant_designated_finance_admin(reserved_id);
    UPDATE public.finance_portal_accounts
    SET must_change_password = needs_password,
        password_changed_at = CASE WHEN NOT needs_password THEN COALESCE(password_changed_at, now()) END
    WHERE user_id = reserved_id;
  END IF;
  IF COALESCE(needs_password, true) THEN
    UPDATE public.profiles SET status = 'pending', is_verified = false
    WHERE id = reserved_id AND status IN ('pending', 'active');
  END IF;
END;
$$;
COMMENT ON TABLE public.designated_finance_seed IS 'DEPRECATED: Finance signup now uses registration tickets and finance_portal_accounts';

-- Only an actual Auth password change *after* email verification completes
-- setup. The existing portal account flag is the one-way activation gate.
CREATE OR REPLACE FUNCTION public.sync_finance_password_setup()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
BEGIN
  IF lower(NEW.email) IS DISTINCT FROM public.designated_finance_email()
     OR OLD.email_confirmed_at IS NULL OR NEW.email_confirmed_at IS NULL
     OR NULLIF(NEW.encrypted_password, '') IS NULL
     OR NEW.encrypted_password IS NOT DISTINCT FROM OLD.encrypted_password THEN
    RETURN NEW;
  END IF;
  UPDATE public.finance_portal_accounts
  SET must_change_password = false, password_changed_at = now()
  WHERE user_id = NEW.id AND must_change_password
    AND public.has_role(NEW.id, 'finance_admin')
    AND EXISTS (SELECT 1 FROM public.profiles
                WHERE id = NEW.id AND lower(email) = lower(NEW.email) AND status = 'pending');
  IF FOUND THEN
    UPDATE public.profiles SET is_verified = true, status = 'active' WHERE id = NEW.id;
  END IF;
  RETURN NEW;
END;
$$;
REVOKE ALL ON FUNCTION public.sync_finance_password_setup() FROM PUBLIC, anon, authenticated;
DROP TRIGGER IF EXISTS sync_finance_password_setup_trg ON auth.users;
CREATE TRIGGER sync_finance_password_setup_trg
AFTER UPDATE OF encrypted_password ON auth.users
FOR EACH ROW EXECUTE FUNCTION public.sync_finance_password_setup();

-- A login is a read, not a new role grant or an implicit reactivation.
-- Keep the Super Admin's existing oversight permission.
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
          AND p.status = 'active' AND p.is_verified
          AND (lower(p.email) <> public.designated_finance_email()
               OR (lower(u.email) = public.designated_finance_email() AND NOT a.must_change_password))
      )
    )
  );
$$;

-- A reserved role without an Auth row cannot receive notifications yet.
CREATE OR REPLACE FUNCTION public.finance_notify(
  _title text, _description text, _reference text, _priority text DEFAULT 'normal'
)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
BEGIN
  INSERT INTO public.notifications (
    user_id, title, description, category, action_url, priority, reference, kind
  )
  SELECT DISTINCT ur.user_id, _title, _description, 'payment', '/finance/notifications',
         COALESCE(_priority, 'normal'), _reference, 'event'
  FROM public.user_roles ur
  WHERE ur.role IN ('finance_admin', 'super_admin') AND public.finance_portal_allowed(ur.user_id);
END;
$$;

-- Restore normal protected-column rules; a designated email no longer
-- authorizes a client to verify, unsuspend or approve itself.
CREATE OR REPLACE FUNCTION public.guard_profile_sensitive_columns()
RETURNS trigger LANGUAGE plpgsql SET search_path = public AS $$
BEGIN
  IF auth.uid() IS NOT NULL
     AND (NEW.email, NEW.status, NEW.is_verified, NEW.id)
         IS DISTINCT FROM (OLD.email, OLD.status, OLD.is_verified, OLD.id)
     AND NOT public.role_is_active(auth.uid(), ARRAY['super_admin']::public.app_role[]) THEN
    RAISE EXCEPTION 'You cannot change account status or sign-in details.';
  END IF;
  RETURN NEW;
END;
$$;

CREATE OR REPLACE FUNCTION public.guard_employee_profile()
RETURNS trigger LANGUAGE plpgsql SET search_path = public AS $$
BEGIN
  IF TG_OP = 'INSERT' AND public.has_role(NEW.user_id, 'finance_admin')
     AND EXISTS (SELECT 1 FROM public.profiles
                 WHERE id = NEW.user_id AND lower(email) = public.designated_finance_email()) THEN
    RAISE EXCEPTION 'The designated Finance account cannot register as an employee.';
  END IF;
  IF TG_OP = 'INSERT' OR auth.uid() IS NULL
     OR public.role_is_active(auth.uid(), ARRAY['super_admin', 'admin']::public.app_role[]) THEN
    RETURN NEW;
  END IF;
  IF (NEW.department, NEW.employment_status, NEW.requested_role, NEW.reviewed_by,
      NEW.reviewed_at, NEW.user_id, NEW.employee_ref, NEW.decision_reason)
     IS DISTINCT FROM
     (OLD.department, OLD.employment_status, OLD.requested_role, OLD.reviewed_by,
      OLD.reviewed_at, OLD.user_id, OLD.employee_ref, OLD.decision_reason) THEN
    RAISE EXCEPTION 'Only an administrator can change employment status, department, or role.';
  END IF;
  IF NEW.user_id = auth.uid() THEN
    RAISE EXCEPTION 'You cannot approve your own role change.';
  END IF;
  RETURN NEW;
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
BEGIN
  target_id := COALESCE(NEW.user_id, OLD.user_id);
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

  IF TG_OP = 'UPDATE' AND OLD.role = 'finance_admin'
     AND auth.uid() IS NOT NULL AND NOT public.is_super_admin(auth.uid()) THEN
    RAISE EXCEPTION 'Only the Super Administrator can change the Finance Portal role.';
  END IF;

  IF NEW.role = 'finance_admin' THEN
    IF target_email IS DISTINCT FROM public.designated_finance_email()
       AND (auth.uid() IS NULL OR NOT public.is_super_admin(auth.uid())) THEN
      RAISE EXCEPTION 'The Finance Portal role cannot be assigned to this account.';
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

CREATE OR REPLACE FUNCTION public.issue_registration_ticket(
  _email text,
  _ip text
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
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

  -- Use the same registration buckets, but never issue a signup ticket
  -- for the reserved address. No credentials or role changes on this path.
  IF address = public.designated_finance_email() THEN
    IF NOT EXISTS (
      SELECT 1 FROM auth.users u
      JOIN public.profiles p ON p.id = u.id
      JOIN public.finance_portal_accounts a ON a.user_id = u.id
      WHERE lower(u.email) = address AND lower(p.email) = address
        AND p.status = 'pending' AND a.must_change_password
        AND public.role_is_active(u.id, ARRAY['finance_admin']::public.app_role[])
    ) THEN
      RETURN jsonb_build_object('password_setup', false);
    END IF;
    RETURN jsonb_build_object('password_setup', true);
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

NOTIFY pgrst, 'reload schema';

-- Finance starts with the profile and role reserved by 0035, not a second
-- password system. Supabase signup supplies the Auth UUID and password.
-- Never overwrite an existing Auth identity, even if still unconfirmed.
DROP FUNCTION IF EXISTS public.grant_designated_finance_admin(uuid);

-- Only an installation with an unfinished 0036 Admin-created Auth user can
-- still need the old password-change guard for ordinary account recovery.
-- Such an account has a generated password, not one chosen at signup.
DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM public.finance_portal_accounts a
    JOIN public.profiles p ON p.id = a.user_id
    WHERE lower(p.email) = public.designated_finance_email() AND a.must_change_password
  ) THEN
    DROP TRIGGER IF EXISTS sync_finance_password_setup_trg ON auth.users;
    DROP FUNCTION IF EXISTS public.sync_finance_password_setup();
  END IF;
END;
$$;

-- on_auth_user_created runs in the same transaction as the ticket check.
-- Lock and re-key only the unlinked reservation. Keep the original profile
-- fields and role row, ignoring any names, IDs or roles in signup metadata.
CREATE OR REPLACE FUNCTION public.handle_new_user()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE
  reserved_id uuid;
BEGIN
  IF lower(NEW.email) = public.designated_finance_email() THEN
    SELECT p.id INTO STRICT reserved_id
    FROM public.profiles p
    WHERE lower(p.email) = public.designated_finance_email()
      AND p.status = 'pending' AND NOT p.is_verified
    FOR UPDATE;

    IF EXISTS (SELECT 1 FROM auth.users WHERE id = reserved_id)
       OR EXISTS (SELECT 1 FROM public.user_roles
                  WHERE user_id = reserved_id AND role <> 'finance_admin') THEN
      RAISE EXCEPTION 'Finance registration requires an unlinked reservation.';
    END IF;

    UPDATE public.user_roles SET user_id = NEW.id
    WHERE user_id = reserved_id AND role = 'finance_admin';
    IF NOT FOUND THEN
      RAISE EXCEPTION 'The Finance role is not reserved.';
    END IF;
    UPDATE public.profiles SET id = NEW.id WHERE id = reserved_id;
    INSERT INTO public.finance_portal_accounts (user_id, must_change_password, password_changed_at)
    VALUES (NEW.id, false, now());
    RETURN NEW;
  END IF;

  INSERT INTO public.profiles (id, email, full_name, is_verified)
  VALUES (
    NEW.id, NEW.email,
    COALESCE(NEW.raw_user_meta_data->>'full_name', NEW.raw_user_meta_data->>'name', ''),
    NEW.email_confirmed_at IS NOT NULL OR lower(NEW.email) = 'zimdav02@gmail.com'
  ) ON CONFLICT (id) DO UPDATE SET email = EXCLUDED.email;

  IF lower(NEW.email) = 'zimdav02@gmail.com' THEN
    PERFORM public.grant_designated_super_admin(NEW.id);
  ELSE
    INSERT INTO public.user_roles (user_id, role) VALUES (NEW.id, 'customer')
    ON CONFLICT (user_id, role) DO NOTHING;
  END IF;
  RETURN NEW;
END;
$$;

-- Extend the existing email-confirmation trigger. Auto-confirm without a
-- verification message must never activate a privileged signup.
CREATE OR REPLACE FUNCTION public.sync_profile_email_verification()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
BEGIN
  IF NEW.email_confirmed_at IS NOT NULL THEN
    IF lower(NEW.email) = public.designated_finance_email() THEN
      IF TG_OP = 'UPDATE' AND OLD.email_confirmed_at IS NULL
         AND EXISTS (SELECT 1 FROM public.finance_portal_accounts
                     WHERE user_id = NEW.id AND NOT must_change_password) THEN
        IF NEW.confirmation_sent_at IS NULL THEN
          RAISE EXCEPTION 'Finance registration requires email confirmation to be enabled.';
        END IF;
        UPDATE public.profiles SET is_verified = true, status = 'active'
        WHERE id = NEW.id AND lower(email) = public.designated_finance_email()
          AND status = 'pending' AND NOT is_verified
          AND public.has_role(NEW.id, 'finance_admin');
      END IF;
    ELSE
      UPDATE public.profiles SET is_verified = true
      WHERE id = NEW.id AND is_verified IS DISTINCT FROM true;
    END IF;
  END IF;
  RETURN NEW;
END;
$$;

-- Reuse the normal signup ticket and rate limits, including for Finance.
CREATE OR REPLACE FUNCTION public.guard_auth_user_registration()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  settings public.security_settings;
  provider text;
  ticket text;
  matched uuid;
BEGIN
  provider := lower(COALESCE(NEW.raw_app_meta_data->>'provider', 'email'));
  IF lower(NEW.email) = public.designated_finance_email() THEN
    IF provider <> 'email' OR NULLIF(NEW.encrypted_password, '') IS NULL
       OR NEW.email_confirmed_at IS NOT NULL THEN
      RAISE EXCEPTION 'Use email and password registration and verify your email.';
    END IF;
  ELSIF session_user IN ('postgres', 'supabase_admin') THEN
    RETURN NEW;
  END IF;

  settings := public.current_security_settings();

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

CREATE OR REPLACE FUNCTION public.issue_registration_ticket(
  _email text,
  _ip text
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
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

  IF address = public.designated_finance_email() AND NOT EXISTS (
    SELECT 1 FROM public.profiles p
    JOIN public.user_roles r ON r.user_id = p.id AND r.role = 'finance_admin'
    WHERE lower(p.email) = address AND p.status = 'pending' AND NOT p.is_verified
      AND NOT EXISTS (SELECT 1 FROM auth.users WHERE id = p.id)
  ) THEN
    RAISE EXCEPTION 'The Finance account is not available for registration.';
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

NOTIFY pgrst, 'reload schema';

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
