-- Customer registration protection, login cooldowns, security monitoring,
-- and permanent customer deletion that keeps booking, payment and cargo records.
-- Does not delete existing accounts or replace authentication.

CREATE EXTENSION IF NOT EXISTS pgcrypto;

ALTER TABLE auth.users ADD COLUMN IF NOT EXISTS raw_app_meta_data JSONB NOT NULL DEFAULT '{}'::jsonb;
ALTER TABLE auth.users ADD COLUMN IF NOT EXISTS email_confirmed_at TIMESTAMPTZ;

CREATE TABLE IF NOT EXISTS public.security_settings (
  id boolean PRIMARY KEY DEFAULT true CHECK (id),
  captcha_enabled boolean NOT NULL DEFAULT true,
  disposable_email_block boolean NOT NULL DEFAULT true,
  registration_limit integer NOT NULL DEFAULT 3 CHECK (registration_limit BETWEEN 1 AND 20),
  registration_window_minutes integer NOT NULL DEFAULT 15 CHECK (registration_window_minutes BETWEEN 5 AND 1440),
  login_limit integer NOT NULL DEFAULT 5 CHECK (login_limit BETWEEN 3 AND 20),
  login_window_minutes integer NOT NULL DEFAULT 15 CHECK (login_window_minutes BETWEEN 5 AND 1440),
  login_cooldown_minutes integer NOT NULL DEFAULT 15 CHECK (login_cooldown_minutes BETWEEN 5 AND 1440),
  admin_login_limit integer NOT NULL DEFAULT 3 CHECK (admin_login_limit BETWEEN 2 AND 10),
  verification_request_limit integer NOT NULL DEFAULT 3 CHECK (verification_request_limit BETWEEN 1 AND 10),
  email_verification_required boolean NOT NULL DEFAULT true,
  admin_mfa_required boolean NOT NULL DEFAULT true,
  suspicious_detection boolean NOT NULL DEFAULT true,
  updated_at timestamptz NOT NULL DEFAULT now(),
  updated_by uuid
);

INSERT INTO public.security_settings (id) VALUES (true)
ON CONFLICT (id) DO NOTHING;

CREATE TABLE IF NOT EXISTS public.disposable_email_domains (
  domain text PRIMARY KEY,
  created_at timestamptz NOT NULL DEFAULT now()
);

INSERT INTO public.disposable_email_domains (domain) VALUES
  ('guerrillamailblock.com'),
  ('guerrillamail.com'),
  ('guerrillamail.net'),
  ('guerrillamail.org'),
  ('guerrillamail.biz'),
  ('guerrillamail.de'),
  ('sharklasers.com'),
  ('grr.la'),
  ('spam4.me'),
  ('mailinator.com'),
  ('mailinator.net'),
  ('mailinator2.com'),
  ('10minutemail.com'),
  ('10minutemail.net'),
  ('tempmail.com'),
  ('temp-mail.org'),
  ('temp-mail.io'),
  ('throwawaymail.com'),
  ('yopmail.com'),
  ('yopmail.fr'),
  ('trashmail.com'),
  ('trashmail.me'),
  ('getnada.com'),
  ('nada.email'),
  ('maildrop.cc'),
  ('discard.email'),
  ('fakeinbox.com'),
  ('mailnesia.com'),
  ('moakt.com'),
  ('dispostable.com'),
  ('mintemail.com'),
  ('mytemp.email'),
  ('emailondeck.com'),
  ('getairmail.com'),
  ('mailcatch.com'),
  ('tempr.email'),
  ('tmpmail.org'),
  ('tmpmail.net'),
  ('burnermail.io'),
  ('inboxkitten.com'),
  ('mailnull.com'),
  ('spamgourmet.com'),
  ('trash-mail.com'),
  ('wegwerfmail.de'),
  ('einrot.com'),
  ('cuvox.de'),
  ('dayrep.com'),
  ('fleckens.hu'),
  ('gustr.com'),
  ('jourrapide.com'),
  ('rhyta.com'),
  ('superrito.com'),
  ('teleworm.us'),
  ('armyspy.com')
ON CONFLICT (domain) DO NOTHING;

CREATE TABLE IF NOT EXISTS public.security_rate_buckets (
  bucket_key text PRIMARY KEY,
  window_started_at timestamptz NOT NULL DEFAULT now(),
  attempt_count integer NOT NULL DEFAULT 0,
  cooldown_until timestamptz
);

CREATE TABLE IF NOT EXISTS public.registration_tickets (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  email text NOT NULL,
  token_hash text NOT NULL UNIQUE,
  ip_address text,
  expires_at timestamptz NOT NULL,
  used_at timestamptz,
  created_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS public.security_events (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  event_type text NOT NULL,
  email text,
  account_id uuid,
  ip_address text,
  reason text NOT NULL,
  status text NOT NULL DEFAULT 'open' CHECK (status IN ('open', 'reviewing', 'closed')),
  details jsonb NOT NULL DEFAULT '{}'::jsonb,
  created_at timestamptz NOT NULL DEFAULT now(),
  reviewed_by uuid,
  reviewed_at timestamptz
);

CREATE INDEX IF NOT EXISTS security_events_created_idx ON public.security_events (created_at DESC);
CREATE INDEX IF NOT EXISTS registration_tickets_email_idx ON public.registration_tickets (email, created_at DESC);

ALTER TABLE public.security_settings ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.disposable_email_domains ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.security_rate_buckets ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.registration_tickets ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.security_events ENABLE ROW LEVEL SECURITY;

REVOKE ALL ON public.security_settings FROM PUBLIC, anon, authenticated;
REVOKE ALL ON public.disposable_email_domains FROM PUBLIC, anon, authenticated;
REVOKE ALL ON public.security_rate_buckets FROM PUBLIC, anon, authenticated;
REVOKE ALL ON public.registration_tickets FROM PUBLIC, anon, authenticated;
REVOKE ALL ON public.security_events FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.security_events TO authenticated;
GRANT SELECT ON public.security_settings TO authenticated;
GRANT SELECT ON public.disposable_email_domains TO authenticated;

DROP POLICY IF EXISTS "Security staff read events" ON public.security_events;
CREATE POLICY "Security staff read events" ON public.security_events
  FOR SELECT TO authenticated
  USING (public.role_is_active(auth.uid(), ARRAY['super_admin', 'admin']::public.app_role[]));

DROP POLICY IF EXISTS "Super admin reads security settings" ON public.security_settings;
CREATE POLICY "Super admin reads security settings" ON public.security_settings
  FOR SELECT TO authenticated
  USING (public.role_is_active(auth.uid(), ARRAY['super_admin']::public.app_role[]));

DROP POLICY IF EXISTS "Super admin reads disposable domains" ON public.disposable_email_domains;
CREATE POLICY "Super admin reads disposable domains" ON public.disposable_email_domains
  FOR SELECT TO authenticated
  USING (public.role_is_active(auth.uid(), ARRAY['super_admin']::public.app_role[]));

DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1
    FROM pg_proc p
    JOIN pg_namespace n ON n.oid = p.pronamespace
    WHERE n.nspname = 'auth' AND p.proname = 'role'
  ) THEN
    CREATE FUNCTION auth.role()
    RETURNS text
    LANGUAGE sql
    STABLE
    AS $fn$
      SELECT NULLIF(current_setting('request.jwt.claim.role', true), '');
    $fn$;
  END IF;
END $$;

CREATE OR REPLACE FUNCTION public.security_actor_is_privileged()
RETURNS boolean
LANGUAGE sql
STABLE
AS $$
  SELECT session_user IN ('postgres', 'supabase_admin')
    OR COALESCE(auth.role(), '') = 'service_role';
$$;

CREATE OR REPLACE FUNCTION public.current_security_settings()
RETURNS public.security_settings
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT * FROM public.security_settings WHERE id = true;
$$;

CREATE OR REPLACE FUNCTION public.email_domain(address text)
RETURNS text
LANGUAGE sql
IMMUTABLE
AS $$
  SELECT lower(split_part(btrim(COALESCE(address, '')), '@', 2));
$$;

CREATE OR REPLACE FUNCTION public.is_disposable_email(address text)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT EXISTS (
    SELECT 1
    FROM public.disposable_email_domains
    WHERE domain = public.email_domain(address)
       OR public.email_domain(address) LIKE '%.' || domain
  );
$$;

CREATE OR REPLACE FUNCTION public.write_security_audit(
  _actor_id uuid,
  _actor_email text,
  _action text,
  _entity_type text,
  _entity_id text,
  _details jsonb,
  _ip text
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  INSERT INTO public.audit_logs (actor_id, actor_email, action, entity_type, entity_id, details, ip_address)
  VALUES (_actor_id, _actor_email, _action, _entity_type, _entity_id, COALESCE(_details, '{}'::jsonb), _ip);
END;
$$;

CREATE OR REPLACE FUNCTION public.flag_security_event(
  _event_type text,
  _email text,
  _account_id uuid,
  _ip text,
  _reason text,
  _details jsonb DEFAULT '{}'::jsonb
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  new_id uuid;
  settings public.security_settings;
BEGIN
  settings := public.current_security_settings();
  IF NOT settings.suspicious_detection AND _event_type <> 'account_deleted' THEN
    RETURN NULL;
  END IF;
  INSERT INTO public.security_events (event_type, email, account_id, ip_address, reason, details)
  VALUES (_event_type, _email, _account_id, _ip, _reason, COALESCE(_details, '{}'::jsonb))
  RETURNING id INTO new_id;
  PERFORM public.write_security_audit(
    NULL,
    'system',
    'security.' || _event_type,
    'security_events',
    new_id::text,
    jsonb_build_object('email', _email, 'reason', _reason, 'outcome', 'flagged'),
    _ip
  );
  RETURN new_id;
END;
$$;

CREATE OR REPLACE FUNCTION public.touch_rate_bucket(
  _key text,
  _limit integer,
  _window_minutes integer,
  _cooldown_minutes integer
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  bucket public.security_rate_buckets;
BEGIN
  INSERT INTO public.security_rate_buckets (bucket_key, window_started_at, attempt_count)
  VALUES (_key, now(), 0)
  ON CONFLICT (bucket_key) DO NOTHING;

  SELECT * INTO bucket FROM public.security_rate_buckets WHERE bucket_key = _key FOR UPDATE;

  IF bucket.cooldown_until IS NOT NULL AND bucket.cooldown_until > now() THEN
    RETURN jsonb_build_object('allowed', false, 'retry_at', bucket.cooldown_until, 'count', bucket.attempt_count);
  END IF;

  IF bucket.cooldown_until IS NOT NULL AND bucket.cooldown_until <= now() THEN
    UPDATE public.security_rate_buckets
    SET window_started_at = now(), attempt_count = 0, cooldown_until = NULL
    WHERE bucket_key = _key
    RETURNING * INTO bucket;
  END IF;

  IF bucket.window_started_at <= now() - make_interval(mins => _window_minutes) THEN
    UPDATE public.security_rate_buckets
    SET window_started_at = now(), attempt_count = 0, cooldown_until = NULL
    WHERE bucket_key = _key
    RETURNING * INTO bucket;
  END IF;

  IF bucket.attempt_count >= _limit THEN
    UPDATE public.security_rate_buckets
    SET cooldown_until = now() + make_interval(mins => _cooldown_minutes)
    WHERE bucket_key = _key
    RETURNING * INTO bucket;
    RETURN jsonb_build_object('allowed', false, 'retry_at', bucket.cooldown_until, 'count', bucket.attempt_count);
  END IF;

  UPDATE public.security_rate_buckets
  SET
    attempt_count = attempt_count + 1,
    cooldown_until = CASE
      WHEN attempt_count + 1 >= _limit THEN now() + make_interval(mins => _cooldown_minutes)
      ELSE cooldown_until
    END
  WHERE bucket_key = _key
  RETURNING * INTO bucket;

  RETURN jsonb_build_object('allowed', true, 'count', bucket.attempt_count, 'retry_at', bucket.cooldown_until);
END;
$$;

CREATE OR REPLACE FUNCTION public.clear_rate_bucket(_key text)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  DELETE FROM public.security_rate_buckets WHERE bucket_key = _key;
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

DROP TRIGGER IF EXISTS guard_auth_user_registration_trg ON auth.users;
CREATE TRIGGER guard_auth_user_registration_trg
BEFORE INSERT ON auth.users
FOR EACH ROW
EXECUTE FUNCTION public.guard_auth_user_registration();

CREATE OR REPLACE FUNCTION public.audit_customer_registration()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  PERFORM public.write_security_audit(
    NEW.id,
    NEW.email,
    'customer.registered',
    'profiles',
    NEW.id::text,
    jsonb_build_object('outcome', 'created', 'provider', COALESCE(NEW.raw_app_meta_data->>'provider', 'email')),
    NULL
  );
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS audit_customer_registration_trg ON auth.users;
CREATE TRIGGER audit_customer_registration_trg
AFTER INSERT ON auth.users
FOR EACH ROW
EXECUTE FUNCTION public.audit_customer_registration();

CREATE OR REPLACE FUNCTION public.record_security_rejection(
  _event_type text,
  _email text,
  _ip text,
  _reason text
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  IF NOT public.security_actor_is_privileged() THEN
    RAISE EXCEPTION 'Security events are recorded on the server.';
  END IF;
  PERFORM public.flag_security_event(_event_type, _email, NULL, _ip, _reason, '{}'::jsonb);
END;
$$;

CREATE OR REPLACE FUNCTION public.note_login_attempt(
  _email text,
  _ip text,
  _success boolean,
  _staff boolean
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
  account_limit integer;
  ip_gate jsonb;
  account_gate jsonb;
BEGIN
  IF NOT public.security_actor_is_privileged() THEN
    RAISE EXCEPTION 'Login checks run on the server.';
  END IF;
  settings := public.current_security_settings();
  account_limit := CASE WHEN _staff THEN settings.admin_login_limit ELSE settings.login_limit END;

  IF _success THEN
    PERFORM public.clear_rate_bucket('login-email:' || address);
    PERFORM public.clear_rate_bucket('login-ip:' || COALESCE(ip, 'unknown'));
    IF _staff THEN
      PERFORM public.write_security_audit(
        NULL,
        address,
        'admin.login',
        'auth',
        address,
        jsonb_build_object('outcome', 'success'),
        ip
      );
    END IF;
    RETURN jsonb_build_object('allowed', true);
  END IF;

  ip_gate := public.touch_rate_bucket(
    'login-ip:' || COALESCE(ip, 'unknown'),
    settings.login_limit,
    settings.login_window_minutes,
    settings.login_cooldown_minutes
  );
  account_gate := public.touch_rate_bucket(
    'login-email:' || address,
    account_limit,
    settings.login_window_minutes,
    settings.login_cooldown_minutes
  );

  IF COALESCE((account_gate->>'count')::integer, 0) >= 3 OR COALESCE((ip_gate->>'allowed')::boolean, true) IS NOT TRUE THEN
    PERFORM public.flag_security_event(
      'failed_login',
      address,
      NULL,
      ip,
      'Repeated unsuccessful sign-in attempts.',
      jsonb_build_object('account', account_gate, 'network', ip_gate, 'staff', _staff)
    );
  END IF;

  IF _staff THEN
    PERFORM public.write_security_audit(
      NULL,
      address,
      'admin.login',
      'auth',
      address,
      jsonb_build_object('outcome', 'failed'),
      ip
    );
  END IF;

  IF COALESCE((ip_gate->>'allowed')::boolean, false) IS NOT TRUE
     OR COALESCE((account_gate->>'allowed')::boolean, false) IS NOT TRUE THEN
    RETURN jsonb_build_object('allowed', false, 'retry_at', COALESCE(account_gate->>'retry_at', ip_gate->>'retry_at'));
  END IF;
  RETURN jsonb_build_object('allowed', true);
END;
$$;

CREATE OR REPLACE FUNCTION public.assert_login_allowed(_email text, _ip text)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  address text := lower(btrim(COALESCE(_email, '')));
  ip text := NULLIF(btrim(COALESCE(_ip, '')), '');
  bucket public.security_rate_buckets;
BEGIN
  IF NOT public.security_actor_is_privileged() THEN
    RAISE EXCEPTION 'Login checks run on the server.';
  END IF;
  FOR bucket IN
    SELECT * FROM public.security_rate_buckets
    WHERE bucket_key IN ('login-email:' || address, 'login-ip:' || COALESCE(ip, 'unknown'))
  LOOP
    IF bucket.cooldown_until IS NOT NULL AND bucket.cooldown_until > now() THEN
      RETURN jsonb_build_object('allowed', false, 'retry_at', bucket.cooldown_until);
    END IF;
  END LOOP;
  RETURN jsonb_build_object('allowed', true);
END;
$$;

CREATE OR REPLACE FUNCTION public.note_auth_message_request(
  _kind text,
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
  gate jsonb;
BEGIN
  IF NOT public.security_actor_is_privileged() THEN
    RAISE EXCEPTION 'Message checks run on the server.';
  END IF;
  IF _kind NOT IN ('verification', 'recovery') THEN
    RAISE EXCEPTION 'Unknown message request.';
  END IF;
  settings := public.current_security_settings();
  gate := public.touch_rate_bucket(
    _kind || '-email:' || address,
    settings.verification_request_limit,
    settings.registration_window_minutes,
    settings.login_cooldown_minutes
  );
  IF COALESCE((gate->>'allowed')::boolean, false) IS NOT TRUE THEN
    PERFORM public.flag_security_event(
      CASE WHEN _kind = 'verification' THEN 'repeated_verification' ELSE 'repeated_recovery' END,
      address,
      NULL,
      ip,
      'Too many ' || _kind || ' emails were requested.',
      gate
    );
    RETURN jsonb_build_object('allowed', false);
  END IF;
  gate := public.touch_rate_bucket(
    _kind || '-ip:' || COALESCE(ip, 'unknown'),
    settings.verification_request_limit + 2,
    settings.registration_window_minutes,
    settings.login_cooldown_minutes
  );
  IF COALESCE((gate->>'allowed')::boolean, false) IS NOT TRUE THEN
    RETURN jsonb_build_object('allowed', false);
  END IF;
  RETURN jsonb_build_object('allowed', true);
END;
$$;

CREATE OR REPLACE FUNCTION public.lookup_staff_email(_email text)
RETURNS boolean
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  IF NOT public.security_actor_is_privileged() THEN
    RAISE EXCEPTION 'Staff lookup runs on the server.';
  END IF;
  RETURN EXISTS (
    SELECT 1
    FROM public.profiles p
    JOIN public.user_roles r ON r.user_id = p.id
    WHERE lower(p.email) = lower(btrim(_email))
      AND r.role <> 'customer'
  );
END;
$$;

CREATE OR REPLACE FUNCTION public.get_security_settings()
RETURNS public.security_settings
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  IF auth.uid() IS NULL
     OR NOT public.role_is_active(auth.uid(), ARRAY['super_admin']::public.app_role[]) THEN
    RAISE EXCEPTION 'Only the Super Administrator can read security settings.';
  END IF;
  RETURN public.current_security_settings();
END;
$$;

CREATE OR REPLACE FUNCTION public.update_security_settings(_settings jsonb)
RETURNS public.security_settings
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  row public.security_settings;
BEGIN
  IF auth.uid() IS NULL
     OR NOT public.role_is_active(auth.uid(), ARRAY['super_admin']::public.app_role[]) THEN
    RAISE EXCEPTION 'Only the Super Administrator can change security settings.';
  END IF;
  PERFORM public.require_privileged_mfa();
  UPDATE public.security_settings
  SET
    captcha_enabled = COALESCE((_settings->>'captcha_enabled')::boolean, captcha_enabled),
    disposable_email_block = COALESCE((_settings->>'disposable_email_block')::boolean, disposable_email_block),
    registration_limit = COALESCE((_settings->>'registration_limit')::integer, registration_limit),
    registration_window_minutes = COALESCE((_settings->>'registration_window_minutes')::integer, registration_window_minutes),
    login_limit = COALESCE((_settings->>'login_limit')::integer, login_limit),
    login_window_minutes = COALESCE((_settings->>'login_window_minutes')::integer, login_window_minutes),
    login_cooldown_minutes = COALESCE((_settings->>'login_cooldown_minutes')::integer, login_cooldown_minutes),
    admin_login_limit = COALESCE((_settings->>'admin_login_limit')::integer, admin_login_limit),
    verification_request_limit = COALESCE((_settings->>'verification_request_limit')::integer, verification_request_limit),
    email_verification_required = COALESCE((_settings->>'email_verification_required')::boolean, email_verification_required),
    admin_mfa_required = COALESCE((_settings->>'admin_mfa_required')::boolean, admin_mfa_required),
    suspicious_detection = COALESCE((_settings->>'suspicious_detection')::boolean, suspicious_detection),
    updated_at = now(),
    updated_by = auth.uid()
  WHERE id = true
  RETURNING * INTO row;
  PERFORM public.write_security_audit(
    auth.uid(),
    (SELECT email FROM public.profiles WHERE id = auth.uid()),
    'security.settings_updated',
    'security_settings',
    'default',
    jsonb_build_object('outcome', 'saved'),
    NULL
  );
  RETURN row;
END;
$$;

CREATE OR REPLACE FUNCTION public.require_privileged_mfa()
RETURNS void
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  claims text;
  settings public.security_settings;
BEGIN
  settings := public.current_security_settings();
  IF NOT settings.admin_mfa_required THEN
    RETURN;
  END IF;
  IF auth.uid() IS NULL OR NOT public.role_is_active(auth.uid(), ARRAY['super_admin']::public.app_role[]) THEN
    RETURN;
  END IF;
  claims := NULLIF(current_setting('request.jwt.claims', true), '');
  IF claims IS NULL THEN
    RETURN;
  END IF;
  IF COALESCE(claims::jsonb->>'aal', 'aal1') <> 'aal2' THEN
    RAISE EXCEPTION 'Confirm multi-factor authentication before this change.';
  END IF;
END;
$$;

CREATE OR REPLACE FUNCTION public.guard_privileged_role_change()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  IF NEW.role IN ('super_admin', 'admin') THEN
    PERFORM public.require_privileged_mfa();
    PERFORM public.write_security_audit(
      auth.uid(),
      (SELECT email FROM public.profiles WHERE id = auth.uid()),
      'role.changed',
      'user_roles',
      NEW.user_id::text,
      jsonb_build_object('role', NEW.role, 'outcome', 'granted'),
      NULL
    );
  END IF;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS guard_privileged_role_change_trg ON public.user_roles;
CREATE TRIGGER guard_privileged_role_change_trg
AFTER INSERT OR UPDATE OF role ON public.user_roles
FOR EACH ROW
EXECUTE FUNCTION public.guard_privileged_role_change();

CREATE OR REPLACE FUNCTION public.list_security_events()
RETURNS TABLE (
  id uuid,
  event_type text,
  email text,
  account_id uuid,
  ip_address text,
  reason text,
  status text,
  created_at timestamptz
)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  full_ip boolean;
BEGIN
  IF auth.uid() IS NULL
     OR NOT public.role_is_active(auth.uid(), ARRAY['super_admin', 'admin']::public.app_role[]) THEN
    RAISE EXCEPTION 'Security monitoring is limited to administrators.';
  END IF;
  full_ip := public.role_is_active(auth.uid(), ARRAY['super_admin']::public.app_role[]);
  RETURN QUERY
  SELECT
    event.id,
    event.event_type,
    event.email,
    event.account_id,
    CASE
      WHEN event.ip_address IS NULL THEN NULL
      WHEN full_ip THEN event.ip_address
      ELSE regexp_replace(event.ip_address, '[0-9a-f]+$', 'x')
    END,
    event.reason,
    event.status,
    event.created_at
  FROM public.security_events event
  ORDER BY event.created_at DESC
  LIMIT 200;
END;
$$;

CREATE OR REPLACE FUNCTION public.review_security_event(_event_id uuid, _status text)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  IF auth.uid() IS NULL
     OR NOT public.role_is_active(auth.uid(), ARRAY['super_admin', 'admin']::public.app_role[]) THEN
    RAISE EXCEPTION 'Security monitoring is limited to administrators.';
  END IF;
  IF _status NOT IN ('open', 'reviewing', 'closed') THEN
    RAISE EXCEPTION 'Unknown security status.';
  END IF;
  UPDATE public.security_events
  SET status = _status, reviewed_by = auth.uid(), reviewed_at = now()
  WHERE id = _event_id;
  PERFORM public.write_security_audit(
    auth.uid(),
    (SELECT email FROM public.profiles WHERE id = auth.uid()),
    'security.event_reviewed',
    'security_events',
    _event_id::text,
    jsonb_build_object('status', _status, 'outcome', 'updated'),
    NULL
  );
END;
$$;

CREATE OR REPLACE FUNCTION public.add_disposable_email_domain(_domain text)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  domain text := lower(btrim(COALESCE(_domain, '')));
BEGIN
  IF auth.uid() IS NULL
     OR NOT public.role_is_active(auth.uid(), ARRAY['super_admin']::public.app_role[]) THEN
    RAISE EXCEPTION 'Only the Super Administrator can change security settings.';
  END IF;
  IF domain !~ '^[a-z0-9.-]+\.[a-z]{2,}$' THEN
    RAISE EXCEPTION 'Enter a valid email domain.';
  END IF;
  INSERT INTO public.disposable_email_domains (domain) VALUES (domain)
  ON CONFLICT (domain) DO NOTHING;
  PERFORM public.write_security_audit(
    auth.uid(),
    (SELECT email FROM public.profiles WHERE id = auth.uid()),
    'security.domain_added',
    'disposable_email_domains',
    domain,
    jsonb_build_object('outcome', 'saved'),
    NULL
  );
END;
$$;

-- Keep operational records when the sign-in identity is removed.
ALTER TABLE public.bookings ALTER COLUMN user_id DROP NOT NULL;
ALTER TABLE public.payments ALTER COLUMN user_id DROP NOT NULL;
ALTER TABLE public.airport_transfers ALTER COLUMN user_id DROP NOT NULL;
ALTER TABLE public.cargo_orders ALTER COLUMN user_id DROP NOT NULL;
ALTER TABLE public.conversations ALTER COLUMN user_id DROP NOT NULL;
ALTER TABLE public.messages ALTER COLUMN sender_id DROP NOT NULL;
ALTER TABLE public.documents ALTER COLUMN user_id DROP NOT NULL;
ALTER TABLE public.reviews ALTER COLUMN user_id DROP NOT NULL;
ALTER TABLE public.notifications ALTER COLUMN user_id DROP NOT NULL;

ALTER TABLE public.bookings DROP CONSTRAINT IF EXISTS bookings_user_id_fkey;
ALTER TABLE public.bookings
  ADD CONSTRAINT bookings_user_id_fkey FOREIGN KEY (user_id) REFERENCES auth.users(id) ON DELETE SET NULL;
ALTER TABLE public.payments DROP CONSTRAINT IF EXISTS payments_user_id_fkey;
ALTER TABLE public.payments
  ADD CONSTRAINT payments_user_id_fkey FOREIGN KEY (user_id) REFERENCES auth.users(id) ON DELETE SET NULL;
ALTER TABLE public.airport_transfers DROP CONSTRAINT IF EXISTS airport_transfers_user_id_fkey;
ALTER TABLE public.airport_transfers
  ADD CONSTRAINT airport_transfers_user_id_fkey FOREIGN KEY (user_id) REFERENCES auth.users(id) ON DELETE SET NULL;
ALTER TABLE public.cargo_orders DROP CONSTRAINT IF EXISTS cargo_orders_user_id_fkey;
ALTER TABLE public.cargo_orders
  ADD CONSTRAINT cargo_orders_user_id_fkey FOREIGN KEY (user_id) REFERENCES auth.users(id) ON DELETE SET NULL;
ALTER TABLE public.conversations DROP CONSTRAINT IF EXISTS conversations_user_id_fkey;
ALTER TABLE public.conversations
  ADD CONSTRAINT conversations_user_id_fkey FOREIGN KEY (user_id) REFERENCES auth.users(id) ON DELETE SET NULL;
ALTER TABLE public.messages DROP CONSTRAINT IF EXISTS messages_sender_id_fkey;
ALTER TABLE public.messages
  ADD CONSTRAINT messages_sender_id_fkey FOREIGN KEY (sender_id) REFERENCES auth.users(id) ON DELETE SET NULL;
ALTER TABLE public.documents DROP CONSTRAINT IF EXISTS documents_user_id_fkey;
ALTER TABLE public.documents
  ADD CONSTRAINT documents_user_id_fkey FOREIGN KEY (user_id) REFERENCES auth.users(id) ON DELETE SET NULL;
ALTER TABLE public.reviews DROP CONSTRAINT IF EXISTS reviews_user_id_fkey;
ALTER TABLE public.reviews
  ADD CONSTRAINT reviews_user_id_fkey FOREIGN KEY (user_id) REFERENCES auth.users(id) ON DELETE SET NULL;
ALTER TABLE public.notifications DROP CONSTRAINT IF EXISTS notifications_user_id_fkey;
ALTER TABLE public.notifications
  ADD CONSTRAINT notifications_user_id_fkey FOREIGN KEY (user_id) REFERENCES auth.users(id) ON DELETE SET NULL;

CREATE OR REPLACE FUNCTION public.prepare_customer_account_deletion(_customer_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  row public.profiles;
  actor uuid := auth.uid();
BEGIN
  IF actor IS NULL OR NOT public.role_is_active(actor, ARRAY['super_admin']::public.app_role[]) THEN
    PERFORM public.write_security_audit(
      actor,
      (SELECT email FROM public.profiles WHERE id = actor),
      'customer.delete_failed',
      'profiles',
      _customer_id::text,
      jsonb_build_object('outcome', 'denied', 'reason', 'not_super_admin'),
      NULL
    );
    RAISE EXCEPTION 'Only the Super Administrator can permanently delete a customer.';
  END IF;
  PERFORM public.require_privileged_mfa();
  IF _customer_id = actor THEN
    RAISE EXCEPTION 'You cannot delete your own account from customer management.';
  END IF;
  SELECT * INTO row FROM public.profiles WHERE id = _customer_id;
  IF row.id IS NULL OR NOT public.is_customer_record(_customer_id) THEN
    RAISE EXCEPTION 'That customer account was not found.';
  END IF;
  IF EXISTS (
    SELECT 1 FROM public.user_roles
    WHERE user_id = _customer_id AND role = 'super_admin'
  ) OR lower(row.email) = 'zimdav02@gmail.com' THEN
    RAISE EXCEPTION 'A Super Administrator account cannot be deleted here.';
  END IF;

  UPDATE public.bookings SET user_id = NULL WHERE user_id = _customer_id;
  UPDATE public.payments SET user_id = NULL WHERE user_id = _customer_id;
  UPDATE public.airport_transfers
  SET user_id = NULL, emergency_contact = NULL
  WHERE user_id = _customer_id;
  UPDATE public.cargo_orders
  SET
    user_id = NULL,
    collection_contact = NULL,
    collection_phone = NULL,
    delivery_contact = NULL,
    delivery_phone = NULL
  WHERE user_id = _customer_id;
  UPDATE public.conversations SET user_id = NULL WHERE user_id = _customer_id;
  UPDATE public.messages SET sender_id = NULL WHERE sender_id = _customer_id;
  UPDATE public.documents SET user_id = NULL WHERE user_id = _customer_id;
  UPDATE public.reviews SET user_id = NULL WHERE user_id = _customer_id;
  UPDATE public.notifications SET user_id = NULL WHERE user_id = _customer_id;
  UPDATE public.service_requests SET user_id = NULL WHERE user_id = _customer_id;

  DELETE FROM public.saved_services WHERE user_id = _customer_id;
  DELETE FROM public.notification_preferences WHERE user_id = _customer_id;
  DELETE FROM public.activity_events WHERE user_id = _customer_id;

  UPDATE public.profiles
  SET
    status = 'anonymised',
    full_name = 'Deleted customer',
    phone = NULL,
    avatar_url = NULL,
    email = 'deleted+' || left(replace(row.id::text, '-', ''), 12) || '@invalid.bks'
  WHERE id = _customer_id;

  PERFORM public.write_security_audit(
    actor,
    (SELECT email FROM public.profiles WHERE id = actor),
    'customer.deleted',
    'profiles',
    _customer_id::text,
    jsonb_build_object(
      'outcome', 'prepared',
      'email', row.email,
      'name', row.full_name
    ),
    NULL
  );

  RETURN jsonb_build_object('id', row.id, 'email', row.email, 'full_name', row.full_name);
END;
$$;

CREATE OR REPLACE FUNCTION public.finalize_customer_account_deletion(_customer_id uuid)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  IF NOT public.security_actor_is_privileged() THEN
    RAISE EXCEPTION 'Only the Super Administrator can permanently delete a customer.';
  END IF;
  DELETE FROM public.user_roles WHERE user_id = _customer_id;
  DELETE FROM public.profiles WHERE id = _customer_id;
  PERFORM public.write_security_audit(
    auth.uid(),
    COALESCE((SELECT email FROM public.profiles WHERE id = auth.uid()), 'system'),
    'customer.deleted',
    'profiles',
    _customer_id::text,
    jsonb_build_object('outcome', 'completed'),
    NULL
  );
END;
$$;

CREATE OR REPLACE FUNCTION public.note_customer_deletion_failure(_customer_id uuid, _reason text)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  IF auth.uid() IS NULL OR NOT public.role_is_active(auth.uid(), ARRAY['super_admin']::public.app_role[]) THEN
    RAISE EXCEPTION 'Only the Super Administrator can permanently delete a customer.';
  END IF;
  PERFORM public.write_security_audit(
    auth.uid(),
    (SELECT email FROM public.profiles WHERE id = auth.uid()),
    'customer.delete_failed',
    'profiles',
    _customer_id::text,
    jsonb_build_object('outcome', 'failed', 'reason', left(COALESCE(_reason, ''), 180)),
    NULL
  );
END;
$$;

CREATE OR REPLACE FUNCTION public.protect_audit_logs()
RETURNS trigger
LANGUAGE plpgsql
AS $$
BEGIN
  IF session_user IN ('postgres', 'supabase_admin') OR COALESCE(auth.role(), '') = 'service_role' THEN
    RETURN COALESCE(NEW, OLD);
  END IF;
  RAISE EXCEPTION 'Audit records cannot be changed.';
END;
$$;

DROP TRIGGER IF EXISTS protect_audit_logs_trg ON public.audit_logs;
CREATE TRIGGER protect_audit_logs_trg
BEFORE UPDATE OR DELETE ON public.audit_logs
FOR EACH ROW
EXECUTE FUNCTION public.protect_audit_logs();

REVOKE ALL ON FUNCTION public.issue_registration_ticket(text, text) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.note_login_attempt(text, text, boolean, boolean) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.assert_login_allowed(text, text) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.note_auth_message_request(text, text, text) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.lookup_staff_email(text) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.finalize_customer_account_deletion(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.issue_registration_ticket(text, text) TO service_role;
GRANT EXECUTE ON FUNCTION public.note_login_attempt(text, text, boolean, boolean) TO service_role;
GRANT EXECUTE ON FUNCTION public.assert_login_allowed(text, text) TO service_role;
GRANT EXECUTE ON FUNCTION public.note_auth_message_request(text, text, text) TO service_role;
GRANT EXECUTE ON FUNCTION public.lookup_staff_email(text) TO service_role;
GRANT EXECUTE ON FUNCTION public.record_security_rejection(text, text, text, text) TO service_role;
REVOKE ALL ON FUNCTION public.record_security_rejection(text, text, text, text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.finalize_customer_account_deletion(uuid) TO service_role;

REVOKE ALL ON FUNCTION public.get_security_settings() FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.update_security_settings(jsonb) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.list_security_events() FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.review_security_event(uuid, text) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.add_disposable_email_domain(text) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.prepare_customer_account_deletion(uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.note_customer_deletion_failure(uuid, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_security_settings() TO authenticated;
GRANT EXECUTE ON FUNCTION public.update_security_settings(jsonb) TO authenticated;
GRANT EXECUTE ON FUNCTION public.list_security_events() TO authenticated;
GRANT EXECUTE ON FUNCTION public.review_security_event(uuid, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.add_disposable_email_domain(text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.prepare_customer_account_deletion(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.note_customer_deletion_failure(uuid, text) TO authenticated;

REVOKE ALL ON FUNCTION public.guard_auth_user_registration() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.audit_customer_registration() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.protect_audit_logs() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.require_privileged_mfa() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.guard_privileged_role_change() FROM PUBLIC, anon, authenticated;
