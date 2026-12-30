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
