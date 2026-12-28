\set ON_ERROR_STOP on

INSERT INTO auth.users (email, raw_user_meta_data) VALUES
  ('limit.customer@example.com', '{"full_name":"Limit Customer"}'),
  ('limit.super@example.com', '{"full_name":"Limit Super"}');

INSERT INTO public.user_roles (user_id, role)
SELECT id, 'super_admin'::public.app_role
FROM auth.users
WHERE email = 'limit.super@example.com';

DO $$
DECLARE
  gate jsonb;
  attempt integer;
  settings public.security_settings;
BEGIN
  settings := public.current_security_settings();
  IF settings.login_limit <> 5 OR settings.admin_login_limit <> 5 THEN
    RAISE EXCEPTION 'Account lockout must allow five unsuccessful attempts';
  END IF;
  IF settings.login_window_minutes <> 15 OR settings.login_cooldown_minutes <> 15 THEN
    RAISE EXCEPTION 'Sign-in window and cooldown must be 15 minutes';
  END IF;
  IF settings.login_ip_limit < 10 THEN
    RAISE EXCEPTION 'Network protection must stay separate from the account limit';
  END IF;

  gate := public.assert_login_allowed('limit.super@example.com', '203.0.113.80');
  IF COALESCE((gate->>'allowed')::boolean, false) IS NOT TRUE THEN
    RAISE EXCEPTION 'The first administrator sign-in check was blocked';
  END IF;

  -- Customer failures on a shared address must not lock the administrator account.
  FOR attempt IN 1..5 LOOP
    PERFORM public.note_login_attempt('limit.customer@example.com', '198.51.100.40', false, false);
  END LOOP;
  gate := public.assert_login_allowed('limit.customer@example.com', '198.51.100.40');
  IF COALESCE((gate->>'allowed')::boolean, true) THEN
    RAISE EXCEPTION 'Five customer failures did not start the account cooldown';
  END IF;
  gate := public.assert_login_allowed('limit.super@example.com', '198.51.100.40');
  IF COALESCE((gate->>'allowed')::boolean, false) IS NOT TRUE THEN
    RAISE EXCEPTION 'Customer failures locked the administrator account on a shared address';
  END IF;

  -- Administrator account lockout starts only after five genuine failures.
  FOR attempt IN 1..4 LOOP
    PERFORM public.note_login_attempt('limit.super@example.com', '203.0.113.81', false, true);
    gate := public.assert_login_allowed('limit.super@example.com', '203.0.113.81');
    IF COALESCE((gate->>'allowed')::boolean, false) IS NOT TRUE THEN
      RAISE EXCEPTION 'Administrator was locked before five unsuccessful attempts';
    END IF;
  END LOOP;
  PERFORM public.note_login_attempt('limit.super@example.com', '203.0.113.81', false, true);
  gate := public.assert_login_allowed('limit.super@example.com', '203.0.113.81');
  IF COALESCE((gate->>'allowed')::boolean, true) THEN
    RAISE EXCEPTION 'Administrator cooldown did not start after five failures';
  END IF;

  -- A successful sign-in clears the account counter.
  PERFORM public.note_login_attempt('limit.super@example.com', '203.0.113.81', true, true);
  gate := public.assert_login_allowed('limit.super@example.com', '203.0.113.81');
  IF COALESCE((gate->>'allowed')::boolean, false) IS NOT TRUE THEN
    RAISE EXCEPTION 'Successful administrator sign-in did not clear the account counter';
  END IF;

  -- An expired cooldown must not keep blocking a legitimate attempt.
  PERFORM public.note_login_attempt('limit.customer@example.com', '198.51.100.41', false, false);
  UPDATE public.security_rate_buckets
  SET cooldown_until = now() - interval '1 minute',
      attempt_count = 5
  WHERE bucket_key = 'login-email:limit.customer@example.com';
  gate := public.assert_login_allowed('limit.customer@example.com', '198.51.100.41');
  IF COALESCE((gate->>'allowed')::boolean, false) IS NOT TRUE THEN
    RAISE EXCEPTION 'An expired cooldown still blocked sign-in';
  END IF;

  -- Network abuse protection remains active, separately from one account.
  FOR attempt IN 1..settings.login_ip_limit LOOP
    PERFORM public.note_login_attempt(
      'network' || attempt || '@example.com',
      '203.0.113.90',
      false,
      false
    );
  END LOOP;
  gate := public.assert_login_allowed('limit.super@example.com', '203.0.113.90');
  IF COALESCE((gate->>'allowed')::boolean, true) THEN
    RAISE EXCEPTION 'Network abuse protection did not start after the separate IP limit';
  END IF;
  gate := public.assert_login_allowed('limit.super@example.com', '203.0.113.91');
  IF COALESCE((gate->>'allowed')::boolean, false) IS NOT TRUE THEN
    RAISE EXCEPTION 'A different network was blocked by another address';
  END IF;
END $$;
