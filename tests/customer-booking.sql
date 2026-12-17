\set ON_ERROR_STOP on

GRANT USAGE ON SCHEMA public TO anon, authenticated;
GRANT USAGE, SELECT ON ALL SEQUENCES IN SCHEMA public TO anon, authenticated;

INSERT INTO auth.users (email, raw_user_meta_data)
VALUES
  ('guest.one@example.com', '{"full_name":"Guest One"}'),
  ('guest.two@example.com', '{"full_name":"Guest Two"}'),
  ('ops.bookings@example.com', '{"full_name":"Operations"}'),
  ('finance.bookings@example.com', '{"full_name":"Finance"}');

CREATE TEMP TABLE people AS
SELECT email, id FROM auth.users
WHERE email IN (
  'guest.one@example.com',
  'guest.two@example.com',
  'ops.bookings@example.com',
  'finance.bookings@example.com'
);

INSERT INTO public.user_roles (user_id, role)
SELECT id, 'operations'::public.app_role FROM people WHERE email = 'ops.bookings@example.com'
UNION ALL SELECT id, 'finance'::public.app_role FROM people WHERE email = 'finance.bookings@example.com';

INSERT INTO public.employee_profiles (user_id, department, requested_role, employment_status)
SELECT id, 'operations'::public.staff_department, 'operations'::public.app_role, 'approved'
FROM people WHERE email = 'ops.bookings@example.com'
UNION ALL
SELECT id, 'finance'::public.staff_department, 'finance'::public.app_role, 'approved'
FROM people WHERE email = 'finance.bookings@example.com';

INSERT INTO public.apartments (name, city, nightly_rate, is_active)
VALUES ('Kabulonga Residence', 'Lusaka', 250, true);

INSERT INTO public.vehicles (name, registration, daily_rate, is_active)
VALUES ('Executive Prado', 'BKS 100', 180, true);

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
  guest uuid;
  other uuid;
  ops uuid;
  finance uuid;
  apartment uuid;
  vehicle uuid;
  receipt jsonb;
  replay jsonb;
  booking_id uuid;
  seen integer;
  stored_amount numeric;
  stored_status public.booking_status;
  stored_stage public.booking_stage;
  stored_currency text;
  flight text;
  passengers integer;
BEGIN
  SELECT id INTO guest FROM people WHERE email = 'guest.one@example.com';
  SELECT id INTO other FROM people WHERE email = 'guest.two@example.com';
  SELECT id INTO ops FROM people WHERE email = 'ops.bookings@example.com';
  SELECT id INTO finance FROM people WHERE email = 'finance.bookings@example.com';
  SELECT id INTO apartment FROM public.apartments WHERE name = 'Kabulonga Residence';
  SELECT id INTO vehicle FROM public.vehicles WHERE registration = 'BKS 100';

  IF guest IS NULL OR other IS NULL OR apartment IS NULL OR vehicle IS NULL THEN
    RAISE EXCEPTION 'Booking fixtures were not created';
  END IF;

  EXECUTE 'SET LOCAL ROLE authenticated';
  PERFORM set_config('request.jwt.claim.sub', guest::text, true);

  receipt := public.submit_customer_booking(
    _kind => 'apartment',
    _apartment_id => apartment,
    _start => '2027-06-10'::timestamp,
    _end => '2027-06-12'::timestamp,
    _guests => 2,
    _notes => 'Late arrival',
    _request_id => '11111111-1111-4111-8111-111111111111'::uuid
  );
  IF receipt->>'status' <> 'pending' OR receipt->>'stage' <> 'submitted' THEN
    RAISE EXCEPTION 'Apartment booking was not left pending and submitted: %', receipt;
  END IF;
  IF (receipt->>'total_amount')::numeric <> 500 OR receipt->>'currency' <> 'ZMW' THEN
    RAISE EXCEPTION 'Apartment price was not the catalogue total: %', receipt;
  END IF;
  IF receipt->>'reference' NOT LIKE 'BKS-%' THEN
    RAISE EXCEPTION 'Apartment booking has no reference: %', receipt;
  END IF;
  booking_id := (receipt->>'id')::uuid;

  replay := public.submit_customer_booking(
    _kind => 'apartment',
    _apartment_id => apartment,
    _start => '2027-06-10'::timestamp,
    _end => '2027-06-12'::timestamp,
    _guests => 2,
    _request_id => '11111111-1111-4111-8111-111111111111'::uuid
  );
  IF replay->>'id' <> receipt->>'id' OR replay->>'reference' <> receipt->>'reference' THEN
    RAISE EXCEPTION 'A repeated submit created another booking';
  END IF;
  SELECT count(*) INTO seen FROM public.bookings WHERE user_id = guest AND client_request_id = '11111111-1111-4111-8111-111111111111'::uuid;
  IF seen <> 1 THEN
    RAISE EXCEPTION 'Duplicate apartment submit stored % rows', seen;
  END IF;

  PERFORM public._expect_fail(
    format(
      'SELECT public.submit_customer_booking(_kind => ''apartment'', _apartment_id => %L, _start => ''2027-06-11''::timestamp, _end => ''2027-06-13''::timestamp, _guests => 1, _request_id => ''22222222-2222-4222-8222-222222222222''::uuid)',
      apartment
    ),
    'available'
  );

  receipt := public.submit_customer_booking(
    _kind => 'vehicle',
    _vehicle_id => vehicle,
    _start => '2027-07-01 09:00'::timestamp,
    _end => '2027-07-03 09:00'::timestamp,
    _pickup => 'Kenneth Kaunda Airport',
    _request_id => '33333333-3333-4333-8333-333333333333'::uuid
  );
  IF (receipt->>'total_amount')::numeric <> 360 OR receipt->>'status' <> 'pending' THEN
    RAISE EXCEPTION 'Vehicle hire was not priced from the daily rate: %', receipt;
  END IF;
  PERFORM public._expect_fail(
    format(
      'SELECT public.submit_customer_booking(_kind => ''vehicle'', _vehicle_id => %L, _start => ''2027-07-02 09:00''::timestamp, _end => ''2027-07-04 09:00''::timestamp, _pickup => ''Arcades'', _request_id => ''44444444-4444-4444-8444-444444444444''::uuid)',
      vehicle
    ),
    'booked'
  );

  receipt := public.submit_customer_booking(
    _kind => 'airport_transfer',
    _start => '2027-08-01 14:30'::timestamp,
    _airport => 'Kenneth Kaunda',
    _pickup => 'Kenneth Kaunda Airport',
    _destination => 'Kabulonga',
    _flight_number => 'ET815',
    _airline => 'Ethiopian',
    _passengers => 3,
    _request_id => '55555555-5555-4555-8555-555555555555'::uuid
  );
  IF receipt->>'status' <> 'pending' OR (receipt->>'total_amount')::numeric <> 0 THEN
    RAISE EXCEPTION 'Transfer was approved or priced without a vehicle: %', receipt;
  END IF;
  PERFORM public.submit_customer_booking(
    _kind => 'airport_transfer',
    _start => '2027-08-01 14:30'::timestamp,
    _airport => 'Kenneth Kaunda',
    _pickup => 'Kenneth Kaunda Airport',
    _destination => 'Kabulonga',
    _passengers => 3,
    _request_id => '55555555-5555-4555-8555-555555555555'::uuid
  );
  SELECT count(*) INTO seen
  FROM public.airport_transfers
  WHERE user_id = guest AND flight_number = 'ET815';
  IF seen <> 1 THEN
    RAISE EXCEPTION 'Duplicate transfer submit stored % flights', seen;
  END IF;
  SELECT t.flight_number, (s.details->>'passengers')::integer
    INTO flight, passengers
  FROM public.airport_transfers t
  JOIN public.booking_services s ON s.booking_id = t.booking_id
  WHERE t.user_id = guest AND t.flight_number = 'ET815';
  IF flight <> 'ET815' OR passengers <> 3 THEN
    RAISE EXCEPTION 'Transfer details were not stored';
  END IF;

  INSERT INTO public.bookings (user_id, title, status, stage, total_amount, currency)
  VALUES (guest, 'Forged stay', 'approved', 'approved', 9000, 'USD');
  SELECT b.status, b.stage, b.total_amount, b.currency
    INTO stored_status, stored_stage, stored_amount, stored_currency
  FROM public.bookings b
  WHERE b.user_id = guest AND b.title = 'Forged stay';
  IF stored_status <> 'pending' OR stored_stage <> 'submitted' OR stored_amount <> 0 OR stored_currency <> 'ZMW' THEN
    RAISE EXCEPTION 'A direct customer insert kept a trusted status or price';
  END IF;

  PERFORM public._expect_fail(
    format('UPDATE public.bookings SET status = ''approved'' WHERE id = %L', booking_id),
    'row-level security'
  );
  PERFORM public._expect_fail(
    format(
      'INSERT INTO public.payments (user_id, booking_id, amount, status) VALUES (%L, %L, 500, ''approved'')',
      guest,
      booking_id
    ),
    'pending'
  );

  PERFORM set_config('request.jwt.claim.sub', other::text, true);
  SELECT count(*) INTO seen FROM public.bookings WHERE id = booking_id;
  IF seen <> 0 THEN
    RAISE EXCEPTION 'Another customer could read the booking';
  END IF;

  PERFORM set_config('request.jwt.claim.sub', ops::text, true);
  UPDATE public.bookings
  SET status = 'approved', stage = 'approved'
  WHERE id = booking_id;
  SELECT b.status INTO stored_status FROM public.bookings b WHERE b.id = booking_id;
  IF stored_status <> 'approved' THEN
    RAISE EXCEPTION 'Operations could not review the booking';
  END IF;

  PERFORM set_config('request.jwt.claim.sub', finance::text, true);
  PERFORM public._expect_fail(
    format('DELETE FROM public.bookings WHERE id = %L', booking_id),
    'row-level security'
  );
  SELECT count(*) INTO seen FROM public.bookings WHERE id = booking_id;
  IF seen <> 1 THEN
    RAISE EXCEPTION 'Finance deleted a booking';
  END IF;

  EXECUTE 'RESET ROLE';
  PERFORM set_config('request.jwt.claim.sub', guest::text, true);
  PERFORM public._expect_fail(
    format('UPDATE public.bookings SET total_amount = 1 WHERE id = %L', booking_id),
    'amount'
  );

  IF pg_get_functiondef('public.protect_super_admin_role()'::regprocedure) NOT LIKE '%permanent%' THEN
    RAISE EXCEPTION 'Super Admin protection was removed';
  END IF;
  IF pg_get_functiondef('public.is_staff(uuid)'::regprocedure) LIKE '%''driver''%' THEN
    RAISE EXCEPTION 'is_staff() was widened';
  END IF;

  RAISE NOTICE 'Customer booking checks passed';
END $$;
