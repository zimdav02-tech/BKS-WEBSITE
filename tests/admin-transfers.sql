\set ON_ERROR_STOP on

GRANT USAGE ON SCHEMA public TO authenticated;
GRANT USAGE, SELECT ON ALL SEQUENCES IN SCHEMA public TO authenticated;

INSERT INTO auth.users (email, raw_user_meta_data) VALUES
  ('transfer.customer@example.com', '{"full_name":"Transfer Customer"}'),
  ('transfer.ops@example.com', '{"full_name":"Transfer Ops"}'),
  ('transfer.finance@example.com', '{"full_name":"Transfer Finance"}'),
  ('transfer.support@example.com', '{"full_name":"Transfer Support"}'),
  ('transfer.admin@example.com', '{"full_name":"Transfer Admin"}'),
  ('transfer.driver@example.com', '{"full_name":"Transfer Driver"}'),
  ('transfer.driver2@example.com', '{"full_name":"Second Driver"}');

CREATE TEMP TABLE people AS
SELECT email, id FROM auth.users
WHERE email LIKE 'transfer.%@example.com';

INSERT INTO public.user_roles (user_id, role)
SELECT id, 'operations'::public.app_role FROM people WHERE email = 'transfer.ops@example.com'
UNION ALL SELECT id, 'finance'::public.app_role FROM people WHERE email = 'transfer.finance@example.com'
UNION ALL SELECT id, 'support'::public.app_role FROM people WHERE email = 'transfer.support@example.com'
UNION ALL SELECT id, 'admin'::public.app_role FROM people WHERE email = 'transfer.admin@example.com'
UNION ALL SELECT id, 'driver'::public.app_role FROM people WHERE email = 'transfer.driver@example.com'
UNION ALL SELECT id, 'driver'::public.app_role FROM people WHERE email = 'transfer.driver2@example.com';

INSERT INTO public.employee_profiles (user_id, department, requested_role, employment_status)
SELECT id, 'operations'::public.staff_department, 'operations'::public.app_role, 'approved' FROM people WHERE email = 'transfer.ops@example.com'
UNION ALL SELECT id, 'finance'::public.staff_department, 'finance'::public.app_role, 'approved' FROM people WHERE email = 'transfer.finance@example.com'
UNION ALL SELECT id, 'support'::public.staff_department, 'support'::public.app_role, 'approved' FROM people WHERE email = 'transfer.support@example.com'
UNION ALL SELECT id, 'administration'::public.staff_department, 'admin'::public.app_role, 'approved' FROM people WHERE email = 'transfer.admin@example.com'
UNION ALL SELECT id, 'operations'::public.staff_department, 'driver'::public.app_role, 'approved' FROM people WHERE email = 'transfer.driver@example.com'
UNION ALL SELECT id, 'operations'::public.staff_department, 'driver'::public.app_role, 'approved' FROM people WHERE email = 'transfer.driver2@example.com';

INSERT INTO public.vehicles (name, registration, daily_rate, is_active)
VALUES ('Transfer Prado', 'TRF 100', 200, true);

INSERT INTO public.bookings (user_id, title, status, total_amount)
SELECT id, 'Airport run', 'pending', 0 FROM people WHERE email = 'transfer.customer@example.com';

INSERT INTO public.bookings (user_id, title, status, total_amount)
SELECT id, 'Second run', 'pending', 0 FROM people WHERE email = 'transfer.customer@example.com';

INSERT INTO public.airport_transfers (booking_id, user_id, flight_number, airport, pickup_location, arrival_at, stage)
SELECT b.id, b.user_id, 'ET100', 'Kenneth Kaunda', 'Airport', timestamptz '2027-09-01 08:00+02', 'flight_scheduled'
FROM public.bookings b
JOIN people p ON p.id = b.user_id
WHERE b.title = 'Airport run';

INSERT INTO public.airport_transfers (booking_id, user_id, flight_number, airport, pickup_location, arrival_at, stage)
SELECT b.id, b.user_id, 'ET200', 'Kenneth Kaunda', 'Airport', timestamptz '2027-09-01 10:00+02', 'flight_scheduled'
FROM public.bookings b
WHERE b.title = 'Second run';

INSERT INTO public.booking_services (booking_id, kind, label, amount, details)
SELECT id, 'airport_transfer', 'Airport transfer', 450, '{"destination":"Lusaka"}'::jsonb
FROM public.bookings WHERE title = 'Airport run';

CREATE OR REPLACE FUNCTION public._expect_fail(sql text, hint text)
RETURNS void
LANGUAGE plpgsql
AS $$
BEGIN
  EXECUTE sql;
  RAISE EXCEPTION 'Expected failure containing "%", but the statement succeeded', hint;
EXCEPTION
  WHEN OTHERS THEN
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
  ops uuid;
  finance uuid;
  support uuid;
  admin uuid;
  driver uuid;
  driver2 uuid;
  customer uuid;
  vehicle uuid;
  first_transfer uuid;
  second_transfer uuid;
  status text;
  seen integer;
BEGIN
  SELECT id INTO ops FROM people WHERE email = 'transfer.ops@example.com';
  SELECT id INTO finance FROM people WHERE email = 'transfer.finance@example.com';
  SELECT id INTO support FROM people WHERE email = 'transfer.support@example.com';
  SELECT id INTO admin FROM people WHERE email = 'transfer.admin@example.com';
  SELECT id INTO driver FROM people WHERE email = 'transfer.driver@example.com';
  SELECT id INTO driver2 FROM people WHERE email = 'transfer.driver2@example.com';
  SELECT id INTO customer FROM people WHERE email = 'transfer.customer@example.com';
  SELECT id INTO vehicle FROM public.vehicles WHERE registration = 'TRF 100';
  SELECT id INTO first_transfer FROM public.airport_transfers WHERE flight_number = 'ET100';
  SELECT id INTO second_transfer FROM public.airport_transfers WHERE flight_number = 'ET200';

  EXECUTE 'SET LOCAL ROLE authenticated';
  PERFORM set_config('request.jwt.claim.sub', ops::text, true);

  PERFORM public.update_airport_transfer(
    first_transfer, 'Airport arrivals', 'Kenneth Kaunda', 'ET100',
    timestamp '2027-09-01 08:00', '0970000000', 'Kabulonga', 3
  );
  IF (SELECT amount FROM public.booking_services WHERE booking_id = (SELECT booking_id FROM public.airport_transfers WHERE id = first_transfer) AND kind = 'airport_transfer') <> 450 THEN
    RAISE EXCEPTION 'The catalogue price was overwritten';
  END IF;

  PERFORM public.set_airport_transfer_status(first_transfer, 'confirmed');
  SELECT ops_status INTO status FROM public.airport_transfers WHERE id = first_transfer;
  IF status <> 'confirmed' THEN
    RAISE EXCEPTION 'Operations could not confirm the transfer';
  END IF;
  PERFORM public._expect_fail(
    format('SELECT public.set_airport_transfer_status(%L, ''completed'')', first_transfer),
    'not allowed'
  );

  PERFORM public.assign_airport_transfer(first_transfer, driver, vehicle);
  SELECT ops_status INTO status FROM public.airport_transfers WHERE id = first_transfer;
  IF status <> 'assigned' THEN
    RAISE EXCEPTION 'Assignment did not mark the transfer assigned: %', status;
  END IF;
  SELECT count(*) INTO seen FROM public.work_assignments WHERE transfer_id = first_transfer AND assignee_id = driver;
  IF seen <> 1 THEN
    RAISE EXCEPTION 'The driver assignment was not stored';
  END IF;
  PERFORM public._expect_fail(
    format('SELECT public.assign_airport_transfer(%L, %L, %L)', second_transfer, driver, NULL),
    'already'
  );
  PERFORM public.set_airport_transfer_status(second_transfer, 'confirmed');
  PERFORM public._expect_fail(
    format('SELECT public.assign_airport_transfer(%L, %L, %L)', second_transfer, driver2, vehicle),
    'booked'
  );

  PERFORM set_config('request.jwt.claim.sub', driver::text, true);
  UPDATE public.airport_transfers SET stage = 'picked_up' WHERE id = first_transfer;
  SELECT ops_status INTO status FROM public.airport_transfers WHERE id = first_transfer;
  IF status <> 'in_progress' THEN
    RAISE EXCEPTION 'A driver stage update did not move the transfer to in progress: %', status;
  END IF;

  PERFORM set_config('request.jwt.claim.sub', finance::text, true);
  PERFORM public._expect_fail(
    format('SELECT public.set_airport_transfer_status(%L, ''cancelled'')', first_transfer),
    'cannot'
  );

  PERFORM set_config('request.jwt.claim.sub', support::text, true);
  PERFORM public._expect_fail(
    format('SELECT public.assign_airport_transfer(%L, %L, NULL)', first_transfer, driver),
    'cannot'
  );

  PERFORM set_config('request.jwt.claim.sub', customer::text, true);
  PERFORM public._expect_fail(
    format('UPDATE public.airport_transfers SET ops_status = ''completed'' WHERE id = %L', first_transfer),
    'stage'
  );

  PERFORM set_config('request.jwt.claim.sub', ops::text, true);
  PERFORM public._expect_fail(
    format('DELETE FROM public.airport_transfers WHERE id = %L', second_transfer),
    'administrator'
  );

  PERFORM set_config('request.jwt.claim.sub', admin::text, true);
  DELETE FROM public.airport_transfers WHERE id = second_transfer;
  SELECT count(*) INTO seen FROM public.audit_logs
  WHERE entity_id = second_transfer::text AND action = 'airport_transfers.deleted';
  IF seen <> 1 THEN
    RAISE EXCEPTION 'Deleting a transfer did not write an audit row';
  END IF;

  SELECT count(*) INTO seen FROM public.audit_logs
  WHERE entity_id = first_transfer::text AND action LIKE 'airport_transfers.%';
  IF seen < 1 THEN
    RAISE EXCEPTION 'Transfer changes were not audited';
  END IF;

  IF pg_get_functiondef('public.protect_super_admin_role()'::regprocedure) NOT LIKE '%permanent%' THEN
    RAISE EXCEPTION 'Super Admin protection was removed';
  END IF;

  RAISE NOTICE 'Admin transfer checks passed';
END $$;
