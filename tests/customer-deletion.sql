\set ON_ERROR_STOP on

DO $$
BEGIN
  IF pg_get_function_identity_arguments('public.prepare_customer_account_deletion(uuid)'::regprocedure)
     <> '_customer_id uuid' THEN
    RAISE EXCEPTION 'prepare_customer_account_deletion signature does not match _customer_id uuid';
  END IF;
  IF NOT has_function_privilege('authenticated', 'public.prepare_customer_account_deletion(uuid)', 'EXECUTE') THEN
    RAISE EXCEPTION 'authenticated cannot execute prepare_customer_account_deletion';
  END IF;
  IF has_function_privilege('anon', 'public.prepare_customer_account_deletion(uuid)', 'EXECUTE') THEN
    RAISE EXCEPTION 'anon can execute prepare_customer_account_deletion';
  END IF;
  IF has_function_privilege('authenticated', 'public.finalize_customer_account_deletion(uuid)', 'EXECUTE') THEN
    RAISE EXCEPTION 'authenticated can execute finalize_customer_account_deletion';
  END IF;
END $$;

INSERT INTO auth.users (email, raw_user_meta_data) VALUES
  ('delete.customer@example.com', '{"full_name":"Delete Customer"}'),
  ('delete.legacy@example.com', '{"full_name":"Legacy Customer"}'),
  ('delete.super@example.com', '{"full_name":"Delete Super"}'),
  ('delete.manager@example.com', '{"full_name":"Delete Manager"}'),
  ('delete.admin@example.com', '{"full_name":"Delete Admin"}');

DELETE FROM public.user_roles
WHERE user_id = (SELECT id FROM auth.users WHERE email = 'delete.legacy@example.com');

CREATE TEMP TABLE people AS
SELECT email, id FROM auth.users WHERE email LIKE 'delete.%@example.com';

INSERT INTO public.user_roles (user_id, role)
SELECT id, 'super_admin'::public.app_role FROM people WHERE email = 'delete.super@example.com'
UNION ALL SELECT id, 'manager'::public.app_role FROM people WHERE email = 'delete.manager@example.com'
UNION ALL SELECT id, 'admin'::public.app_role FROM people WHERE email = 'delete.admin@example.com'
ON CONFLICT DO NOTHING;

INSERT INTO public.employee_profiles (user_id, department, requested_role, employment_status)
SELECT id, 'administration'::public.staff_department, 'super_admin'::public.app_role, 'approved'
FROM people WHERE email = 'delete.super@example.com'
UNION ALL
SELECT id, 'operations'::public.staff_department, 'manager'::public.app_role, 'approved'
FROM people WHERE email = 'delete.manager@example.com'
UNION ALL
SELECT id, 'administration'::public.staff_department, 'admin'::public.app_role, 'approved'
FROM people WHERE email = 'delete.admin@example.com';

INSERT INTO public.bookings (user_id, title, status, total_amount)
SELECT id, 'Retained deletion trip', 'pending', 180
FROM people WHERE email = 'delete.customer@example.com';

INSERT INTO public.payments (user_id, booking_id, amount, status, reference)
SELECT people.id, bookings.id, 180, 'approved', 'PAY-DEL-1'
FROM people
JOIN public.bookings ON bookings.user_id = people.id
WHERE people.email = 'delete.customer@example.com';

DO $$
DECLARE
  customer uuid;
  legacy uuid;
  super_admin uuid;
  manager uuid;
  admin_id uuid;
  booking_count integer;
  payment_count integer;
BEGIN
  SELECT id INTO customer FROM people WHERE email = 'delete.customer@example.com';
  SELECT id INTO legacy FROM people WHERE email = 'delete.legacy@example.com';
  SELECT id INTO super_admin FROM people WHERE email = 'delete.super@example.com';
  SELECT id INTO manager FROM people WHERE email = 'delete.manager@example.com';
  SELECT id INTO admin_id FROM people WHERE email = 'delete.admin@example.com';

  PERFORM set_config('request.jwt.claim.sub', manager::text, true);
  BEGIN
    PERFORM public.prepare_customer_account_deletion(customer);
    RAISE EXCEPTION 'A manager deleted a customer';
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM NOT ILIKE '%Super Administrator%' THEN RAISE; END IF;
  END;

  PERFORM set_config('request.jwt.claim.sub', admin_id::text, true);
  BEGIN
    PERFORM public.prepare_customer_account_deletion(customer);
    RAISE EXCEPTION 'An administrator deleted a customer';
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM NOT ILIKE '%Super Administrator%' THEN RAISE; END IF;
  END;

  PERFORM set_config('request.jwt.claim.sub', customer::text, true);
  BEGIN
    PERFORM public.prepare_customer_account_deletion(customer);
    RAISE EXCEPTION 'A customer deleted an account';
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM NOT ILIKE '%Super Administrator%' THEN RAISE; END IF;
  END;

  PERFORM set_config('request.jwt.claim.sub', super_admin::text, true);
  PERFORM public.prepare_customer_account_deletion(legacy);
  PERFORM public.finalize_customer_account_deletion(legacy);
  IF EXISTS (SELECT 1 FROM public.profiles WHERE id = legacy) THEN
    RAISE EXCEPTION 'Legacy account without a customer role was not deleted';
  END IF;

  PERFORM public.prepare_customer_account_deletion(customer);

  SELECT count(*) INTO booking_count
  FROM public.bookings
  WHERE title = 'Retained deletion trip' AND user_id IS NULL;
  SELECT count(*) INTO payment_count
  FROM public.payments
  WHERE reference = 'PAY-DEL-1' AND user_id IS NULL;
  IF booking_count <> 1 OR payment_count <> 1 THEN
    RAISE EXCEPTION 'Deletion removed a booking or payment';
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM public.audit_logs
    WHERE action = 'customer.deleted'
      AND entity_id = customer::text
      AND actor_id = super_admin
  ) THEN
    RAISE EXCEPTION 'Deletion was not audited with the Super Admin actor';
  END IF;

  PERFORM public.finalize_customer_account_deletion(customer);
  IF EXISTS (SELECT 1 FROM public.profiles WHERE id = customer) THEN
    RAISE EXCEPTION 'Deleted customer profile remained';
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM public.audit_logs
    WHERE action = 'customer.deleted'
      AND entity_id = customer::text
      AND actor_id = super_admin
      AND details->>'outcome' = 'completed'
  ) THEN
    RAISE EXCEPTION 'Completed deletion was not audited with the Super Admin actor';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM public.bookings WHERE title = 'Retained deletion trip') THEN
    RAISE EXCEPTION 'Booking disappeared after profile removal';
  END IF;
END $$;
