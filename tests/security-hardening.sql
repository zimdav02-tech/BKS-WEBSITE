\set ON_ERROR_STOP on

INSERT INTO auth.users (email, raw_user_meta_data) VALUES
  ('sec.customer@example.com', '{"full_name":"Secure Customer"}'),
  ('sec.super@example.com', '{"full_name":"Secure Super"}'),
  ('sec.manager@example.com', '{"full_name":"Secure Manager"}'),
  ('sec.admin@example.com', '{"full_name":"Secure Admin"}');

CREATE TEMP TABLE people AS
SELECT email, id FROM auth.users WHERE email LIKE 'sec.%@example.com';

INSERT INTO public.user_roles (user_id, role)
SELECT id, 'super_admin'::public.app_role FROM people WHERE email = 'sec.super@example.com'
UNION ALL SELECT id, 'manager'::public.app_role FROM people WHERE email = 'sec.manager@example.com'
UNION ALL SELECT id, 'admin'::public.app_role FROM people WHERE email = 'sec.admin@example.com';

INSERT INTO public.employee_profiles (user_id, department, requested_role, employment_status)
SELECT id, 'administration'::public.staff_department, 'super_admin'::public.app_role, 'approved'
FROM people WHERE email = 'sec.super@example.com'
UNION ALL
SELECT id, 'operations'::public.staff_department, 'manager'::public.app_role, 'approved'
FROM people WHERE email = 'sec.manager@example.com'
UNION ALL
SELECT id, 'administration'::public.staff_department, 'admin'::public.app_role, 'approved'
FROM people WHERE email = 'sec.admin@example.com';

INSERT INTO public.bookings (user_id, title, status, total_amount)
SELECT id, 'Retained trip', 'pending', 250 FROM people WHERE email = 'sec.customer@example.com';

INSERT INTO public.payments (user_id, booking_id, amount, status, reference)
SELECT people.id, bookings.id, 250, 'approved', 'PAY-SEC-1'
FROM people
JOIN public.bookings ON bookings.user_id = people.id
WHERE people.email = 'sec.customer@example.com';

GRANT USAGE, SELECT ON SEQUENCE public.booking_ref_seq TO authenticated;

DO $$
DECLARE
  customer uuid;
  super_admin uuid;
  manager uuid;
  admin_id uuid;
  ticket jsonb;
  gate jsonb;
  booking_count integer;
  payment_count integer;
  attempt integer;
BEGIN
  SELECT id INTO customer FROM people WHERE email = 'sec.customer@example.com';
  SELECT id INTO super_admin FROM people WHERE email = 'sec.super@example.com';
  SELECT id INTO manager FROM people WHERE email = 'sec.manager@example.com';
  SELECT id INTO admin_id FROM people WHERE email = 'sec.admin@example.com';

  IF NOT public.is_disposable_email('bot@guerrillamailblock.com') THEN
    RAISE EXCEPTION 'guerrillamailblock.com must be rejected';
  END IF;
  IF public.is_disposable_email('person@gmail.com') THEN
    RAISE EXCEPTION 'A permanent email was treated as disposable';
  END IF;

  BEGIN
    PERFORM public.issue_registration_ticket('bot@guerrillamailblock.com', '203.0.113.10');
    RAISE EXCEPTION 'Disposable registration was accepted';
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM NOT ILIKE '%permanent email%' THEN RAISE; END IF;
  END;

  FOR attempt IN 1..3 LOOP
    ticket := public.issue_registration_ticket('fresh' || attempt || '@example.com', '203.0.113.20');
    IF ticket->>'ticket' IS NULL THEN
      RAISE EXCEPTION 'Registration ticket was not issued';
    END IF;
  END LOOP;
  BEGIN
    PERFORM public.issue_registration_ticket('fresh4@example.com', '203.0.113.20');
    RAISE EXCEPTION 'Fourth registration from one network was accepted';
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM NOT ILIKE '%Too many registration%' THEN RAISE; END IF;
  END;

  FOR attempt IN 1..5 LOOP
    gate := public.note_login_attempt('sec.customer@example.com', '203.0.113.30', false, false);
  END LOOP;
  gate := public.assert_login_allowed('sec.customer@example.com', '203.0.113.30');
  IF COALESCE((gate->>'allowed')::boolean, true) THEN
    RAISE EXCEPTION 'Login cooldown did not start after five failures';
  END IF;

  PERFORM set_config('request.jwt.claim.sub', manager::text, true);
  BEGIN
    PERFORM public.prepare_customer_account_deletion(customer);
    RAISE EXCEPTION 'A manager deleted a customer';
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM NOT ILIKE '%Super Administrator%' THEN RAISE; END IF;
  END;

  PERFORM set_config('request.jwt.claim.sub', admin_id::text, true);
  BEGIN
    PERFORM public.list_security_events();
  EXCEPTION WHEN OTHERS THEN
    RAISE EXCEPTION 'An administrator could not read security events: %', SQLERRM;
  END;
  BEGIN
    PERFORM public.update_security_settings('{"login_limit": 5}'::jsonb);
    RAISE EXCEPTION 'An administrator changed security settings';
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM NOT ILIKE '%Super Administrator%' THEN RAISE; END IF;
  END;

  PERFORM set_config('request.jwt.claim.sub', super_admin::text, true);
  BEGIN
    PERFORM public.prepare_customer_account_deletion(super_admin);
    RAISE EXCEPTION 'Super admin deleted their own account';
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM NOT ILIKE '%own account%' THEN RAISE; END IF;
  END;

  PERFORM public.prepare_customer_account_deletion(customer);
  SELECT count(*) INTO booking_count FROM public.bookings WHERE title = 'Retained trip' AND user_id IS NULL;
  SELECT count(*) INTO payment_count FROM public.payments WHERE reference = 'PAY-SEC-1' AND user_id IS NULL;
  IF booking_count <> 1 OR payment_count <> 1 THEN
    RAISE EXCEPTION 'Deletion removed a booking or payment';
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM public.audit_logs
    WHERE action = 'customer.deleted' AND entity_id = customer::text
  ) THEN
    RAISE EXCEPTION 'Deletion was not audited';
  END IF;
  PERFORM public.record_security_rejection(
    'disposable_email',
    'bot@guerrillamailblock.com',
    '203.0.113.10',
    'Use a permanent email address.'
  );
  IF NOT EXISTS (
    SELECT 1 FROM public.security_events WHERE event_type = 'disposable_email'
  ) THEN
    RAISE EXCEPTION 'Disposable registration was not flagged';
  END IF;

  PERFORM public.finalize_customer_account_deletion(customer);
  IF EXISTS (SELECT 1 FROM public.profiles WHERE id = customer) THEN
    RAISE EXCEPTION 'Deleted customer profile remained';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM public.bookings WHERE title = 'Retained trip') THEN
    RAISE EXCEPTION 'Booking disappeared after profile removal';
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM public.audit_logs WHERE action = 'customer.deleted' AND entity_id = customer::text
  ) THEN
    RAISE EXCEPTION 'Audit record disappeared after deletion';
  END IF;

END $$;

SET ROLE authenticated;
DO $$
BEGIN
  BEGIN
    UPDATE public.audit_logs SET action = 'tampered';
    RAISE EXCEPTION 'Audit log was updated';
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM NOT ILIKE '%cannot be changed%'
       AND SQLERRM NOT ILIKE '%permission denied%' THEN
      RAISE;
    END IF;
  END;
END $$;
RESET ROLE;
