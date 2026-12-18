\set ON_ERROR_STOP on

INSERT INTO auth.users (email, raw_user_meta_data) VALUES
  ('cust.customer@example.com', '{"full_name":"Directory Customer"}'),
  ('cust.ops@example.com', '{"full_name":"Ops Person"}'),
  ('cust.admin@example.com', '{"full_name":"Admin Person"}'),
  ('cust.super@example.com', '{"full_name":"Super Person"}'),
  ('cust.support@example.com', '{"full_name":"Support Person"}'),
  ('cust.house@example.com', '{"full_name":"House Person"}');

CREATE TEMP TABLE people AS
SELECT email, id FROM auth.users WHERE email LIKE 'cust.%@example.com';

INSERT INTO public.user_roles (user_id, role)
SELECT id, 'operations'::public.app_role FROM people WHERE email = 'cust.ops@example.com'
UNION ALL SELECT id, 'admin'::public.app_role FROM people WHERE email = 'cust.admin@example.com'
UNION ALL SELECT id, 'super_admin'::public.app_role FROM people WHERE email = 'cust.super@example.com'
UNION ALL SELECT id, 'support'::public.app_role FROM people WHERE email = 'cust.support@example.com'
UNION ALL SELECT id, 'housekeeping'::public.app_role FROM people WHERE email = 'cust.house@example.com';

INSERT INTO public.employee_profiles (user_id, department, requested_role, employment_status)
SELECT id, 'operations'::public.staff_department, 'operations'::public.app_role, 'approved' FROM people WHERE email = 'cust.ops@example.com'
UNION ALL SELECT id, 'administration'::public.staff_department, 'admin'::public.app_role, 'approved' FROM people WHERE email = 'cust.admin@example.com'
UNION ALL SELECT id, 'administration'::public.staff_department, 'super_admin'::public.app_role, 'approved' FROM people WHERE email = 'cust.super@example.com'
UNION ALL SELECT id, 'support'::public.staff_department, 'support'::public.app_role, 'approved' FROM people WHERE email = 'cust.support@example.com'
UNION ALL SELECT id, 'housekeeping'::public.staff_department, 'housekeeping'::public.app_role, 'approved' FROM people WHERE email = 'cust.house@example.com';

INSERT INTO public.bookings (user_id, title, status, total_amount)
SELECT id, 'Customer trip', 'pending', 120 FROM people WHERE email = 'cust.customer@example.com';

GRANT USAGE, SELECT ON SEQUENCE public.booking_ref_seq TO authenticated;

CREATE OR REPLACE FUNCTION public._expect_fail(sql text, hint text)
RETURNS void LANGUAGE plpgsql AS $$
BEGIN
  EXECUTE sql;
  RAISE EXCEPTION 'Expected failure containing "%", but the statement succeeded', hint;
EXCEPTION WHEN OTHERS THEN
  IF SQLERRM ILIKE '%' || hint || '%'
     OR SQLERRM ILIKE '%row-level security%'
     OR SQLERRM ILIKE '%permission denied%' THEN
    RETURN;
  END IF;
  RAISE;
END;
$$;

DO $$
DECLARE
  customer uuid;
  ops uuid;
  admin uuid;
  super_id uuid;
  support uuid;
  house uuid;
  seen integer;
  booking uuid;
BEGIN
  SELECT id INTO customer FROM people WHERE email = 'cust.customer@example.com';
  SELECT id INTO ops FROM people WHERE email = 'cust.ops@example.com';
  SELECT id INTO admin FROM people WHERE email = 'cust.admin@example.com';
  SELECT id INTO super_id FROM people WHERE email = 'cust.super@example.com';
  SELECT id INTO support FROM people WHERE email = 'cust.support@example.com';
  SELECT id INTO house FROM people WHERE email = 'cust.house@example.com';
  SELECT id INTO booking FROM public.bookings WHERE title = 'Customer trip';

  EXECUTE 'SET LOCAL ROLE authenticated';
  PERFORM set_config('request.jwt.claim.sub', ops::text, true);
  IF (SELECT count(*) FROM public.list_customer_directory() WHERE id = customer) <> 1 THEN
    RAISE EXCEPTION 'The customer directory missed a customer account';
  END IF;
  IF (SELECT count(*) FROM public.list_customer_directory() WHERE id IN (ops, admin, super_id, support, house)) <> 0 THEN
    RAISE EXCEPTION 'A staff account was listed as a customer';
  END IF;
  PERFORM public._expect_fail(
    format('SELECT public.update_customer_profile(%L, ''Changed'', ''097'')', customer),
    'Super Administrator'
  );

  PERFORM set_config('request.jwt.claim.sub', admin::text, true);
  PERFORM public._expect_fail(
    format('SELECT public.set_customer_account_status(%L, ''suspended'', ''No'')', customer),
    'Super Administrator'
  );

  PERFORM set_config('request.jwt.claim.sub', house::text, true);
  PERFORM public._expect_fail('SELECT count(*) FROM public.list_customer_directory()', 'cannot');

  PERFORM set_config('request.jwt.claim.sub', super_id::text, true);
  PERFORM public.update_customer_profile(customer, 'Directory Customer', '0971111111');
  IF (SELECT phone FROM public.profiles WHERE id = customer) <> '0971111111' THEN
    RAISE EXCEPTION 'The customer phone was not saved';
  END IF;
  IF (SELECT email FROM public.profiles WHERE id = customer) <> 'cust.customer@example.com' THEN
    RAISE EXCEPTION 'The profile edit changed the sign-in email';
  END IF;
  PERFORM public.set_customer_account_status(customer, 'suspended', 'Unpaid invoices');

  PERFORM set_config('request.jwt.claim.sub', customer::text, true);
  PERFORM public._expect_fail(
    format('INSERT INTO public.bookings (user_id, title) VALUES (%L, ''Blocked trip'')', customer),
    'closed'
  );
  PERFORM public._expect_fail(
    format('UPDATE public.profiles SET status = ''active'' WHERE id = %L', customer),
    'cannot'
  );

  PERFORM set_config('request.jwt.claim.sub', super_id::text, true);
  PERFORM public.set_customer_account_status(customer, 'active', 'Invoices cleared');
  PERFORM set_config('request.jwt.claim.sub', customer::text, true);
  INSERT INTO public.bookings (user_id, title) VALUES (customer, 'Allowed trip');

  PERFORM set_config('request.jwt.claim.sub', support::text, true);
  PERFORM public.note_customer_profile_view(customer);

  PERFORM set_config('request.jwt.claim.sub', super_id::text, true);
  PERFORM public.anonymise_customer_account(customer, 'Customer asked for closure');
  IF (SELECT status FROM public.profiles WHERE id = customer) <> 'anonymised' THEN
    RAISE EXCEPTION 'The customer account was not closed';
  END IF;
  IF (SELECT phone FROM public.profiles WHERE id = customer) IS NOT NULL THEN
    RAISE EXCEPTION 'The closed profile still has a phone number';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM public.bookings WHERE id = booking AND user_id = customer) THEN
    RAISE EXCEPTION 'Closing the account removed a booking';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM auth.users WHERE id = customer) THEN
    RAISE EXCEPTION 'Closing the account deleted the sign-in record';
  END IF;

  PERFORM set_config('request.jwt.claim.sub', ops::text, true);
  PERFORM public._expect_fail(
    format('SELECT public.anonymise_customer_account(%L, ''No'')', customer),
    'Super Administrator'
  );

  SELECT count(*) INTO seen FROM public.audit_logs
  WHERE entity_id = customer::text AND action IN ('profiles.updated', 'profiles.suspended', 'profiles.reactivated', 'profiles.anonymised', 'profiles.viewed');
  IF seen < 5 THEN
    RAISE EXCEPTION 'Customer account actions were not audited: %', seen;
  END IF;

  RAISE NOTICE 'Admin customer checks passed';
END $$;
