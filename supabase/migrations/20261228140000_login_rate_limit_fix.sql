-- Correct sign-in rate limiting after the security hardening release.
-- Safe to run when the earlier security tables already exist.
-- Does not delete accounts, change passwords, or remove audit records.

DO $$
BEGIN
  IF to_regclass('public.security_settings') IS NULL
     OR to_regclass('public.security_rate_buckets') IS NULL THEN
    RAISE EXCEPTION 'Run supabase/migrations/20261228100000_security_hardening.sql before this login fix.';
  END IF;
END $$;

ALTER TABLE public.security_settings
  ADD COLUMN IF NOT EXISTS login_ip_limit integer NOT NULL DEFAULT 20;

ALTER TABLE public.security_settings
  DROP CONSTRAINT IF EXISTS security_settings_login_ip_limit_check;

ALTER TABLE public.security_settings
  ADD CONSTRAINT security_settings_login_ip_limit_check
  CHECK (login_ip_limit BETWEEN 10 AND 100);

ALTER TABLE public.security_settings
  ALTER COLUMN admin_login_limit SET DEFAULT 5;

UPDATE public.security_settings
SET
  login_limit = 5,
  admin_login_limit = 5,
  login_window_minutes = 15,
  login_cooldown_minutes = 15,
  login_ip_limit = COALESCE(login_ip_limit, 20)
WHERE id = true;

CREATE OR REPLACE FUNCTION public.security_actor_is_privileged()
RETURNS boolean
LANGUAGE sql
STABLE
AS $$
  SELECT session_user IN ('postgres', 'supabase_admin', 'service_role')
    OR current_user IN ('postgres', 'supabase_admin', 'service_role')
    OR COALESCE(auth.role(), '') = 'service_role'
    OR COALESCE(current_setting('request.jwt.claim.role', true), '') = 'service_role'
    OR COALESCE(current_setting('role', true), '') = 'service_role';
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

  -- Opening or refreshing the sign-in page never calls this function.
  -- Only an existing, unexpired cooldown can block a password check.
  FOR bucket IN
    SELECT * FROM public.security_rate_buckets
    WHERE bucket_key IN (
      'login-email:' || address,
      'login-ip:' || COALESCE(ip, 'unknown')
    )
  LOOP
    IF bucket.cooldown_until IS NOT NULL AND bucket.cooldown_until > now() THEN
      RETURN jsonb_build_object(
        'allowed', false,
        'retry_at', bucket.cooldown_until,
        'scope', CASE
          WHEN bucket.bucket_key LIKE 'login-email:%' THEN 'account'
          ELSE 'network'
        END
      );
    END IF;
  END LOOP;

  RETURN jsonb_build_object('allowed', true);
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
  account_limit := CASE
    WHEN _staff THEN GREATEST(settings.admin_login_limit, 5)
    ELSE settings.login_limit
  END;

  IF _success THEN
    -- A successful password check clears only this account's failed-login counter.
    -- The network counter stays in place so one successful sign-in cannot erase
    -- unrelated abuse from the same address.
    PERFORM public.clear_rate_bucket('login-email:' || address);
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

  account_gate := public.touch_rate_bucket(
    'login-email:' || address,
    account_limit,
    settings.login_window_minutes,
    settings.login_cooldown_minutes
  );
  ip_gate := public.touch_rate_bucket(
    'login-ip:' || COALESCE(ip, 'unknown'),
    GREATEST(settings.login_ip_limit, account_limit),
    settings.login_window_minutes,
    settings.login_cooldown_minutes
  );

  IF COALESCE((account_gate->>'count')::integer, 0) >= 3
     OR COALESCE((ip_gate->>'allowed')::boolean, true) IS NOT TRUE THEN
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

  IF COALESCE((account_gate->>'allowed')::boolean, false) IS NOT TRUE
     OR COALESCE((ip_gate->>'allowed')::boolean, false) IS NOT TRUE THEN
    RETURN jsonb_build_object(
      'allowed', false,
      'retry_at', COALESCE(account_gate->>'retry_at', ip_gate->>'retry_at')
    );
  END IF;

  RETURN jsonb_build_object('allowed', true);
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
    login_ip_limit = COALESCE((_settings->>'login_ip_limit')::integer, login_ip_limit),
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

-- The live lockout was caused by a missing login check, not by genuine failed
-- passwords. Clear only temporary sign-in counters. Keep security events and audit logs.
DELETE FROM public.security_rate_buckets
WHERE bucket_key LIKE 'login-email:%'
   OR bucket_key LIKE 'login-ip:%';

REVOKE ALL ON FUNCTION public.note_login_attempt(text, text, boolean, boolean) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.assert_login_allowed(text, text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.note_login_attempt(text, text, boolean, boolean) TO service_role;
GRANT EXECUTE ON FUNCTION public.assert_login_allowed(text, text) TO service_role;
GRANT EXECUTE ON FUNCTION public.update_security_settings(jsonb) TO authenticated;
