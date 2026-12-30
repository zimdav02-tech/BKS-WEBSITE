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
DROP TABLE IF EXISTS public.designated_finance_seed;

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
