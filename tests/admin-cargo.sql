\set ON_ERROR_STOP on

INSERT INTO auth.users (email, raw_user_meta_data) VALUES
  ('cargo.customer@example.com', '{"full_name":"Cargo Customer"}'),
  ('cargo.ops@example.com', '{"full_name":"Cargo Ops"}'),
  ('cargo.finance@example.com', '{"full_name":"Cargo Finance"}'),
  ('cargo.support@example.com', '{"full_name":"Cargo Support"}'),
  ('cargo.admin@example.com', '{"full_name":"Cargo Admin"}'),
  ('cargo.driver@example.com', '{"full_name":"Cargo Driver"}'),
  ('cargo.driver2@example.com', '{"full_name":"Cargo Driver Two"}'),
  ('cargo.house@example.com', '{"full_name":"Cargo House"}');

CREATE TEMP TABLE people AS
SELECT email, id FROM auth.users WHERE email LIKE 'cargo.%@example.com';

INSERT INTO public.user_roles (user_id, role)
SELECT id, 'operations'::public.app_role FROM people WHERE email = 'cargo.ops@example.com'
UNION ALL SELECT id, 'finance'::public.app_role FROM people WHERE email = 'cargo.finance@example.com'
UNION ALL SELECT id, 'support'::public.app_role FROM people WHERE email = 'cargo.support@example.com'
UNION ALL SELECT id, 'admin'::public.app_role FROM people WHERE email = 'cargo.admin@example.com'
UNION ALL SELECT id, 'driver'::public.app_role FROM people WHERE email = 'cargo.driver@example.com'
UNION ALL SELECT id, 'driver'::public.app_role FROM people WHERE email = 'cargo.driver2@example.com'
UNION ALL SELECT id, 'housekeeping'::public.app_role FROM people WHERE email = 'cargo.house@example.com';

INSERT INTO public.employee_profiles (user_id, department, requested_role, employment_status)
SELECT id, 'operations'::public.staff_department, 'operations'::public.app_role, 'approved' FROM people WHERE email = 'cargo.ops@example.com'
UNION ALL SELECT id, 'finance'::public.staff_department, 'finance'::public.app_role, 'approved' FROM people WHERE email = 'cargo.finance@example.com'
UNION ALL SELECT id, 'support'::public.staff_department, 'support'::public.app_role, 'approved' FROM people WHERE email = 'cargo.support@example.com'
UNION ALL SELECT id, 'administration'::public.staff_department, 'admin'::public.app_role, 'approved' FROM people WHERE email = 'cargo.admin@example.com'
UNION ALL SELECT id, 'operations'::public.staff_department, 'driver'::public.app_role, 'approved' FROM people WHERE email = 'cargo.driver@example.com'
UNION ALL SELECT id, 'operations'::public.staff_department, 'driver'::public.app_role, 'approved' FROM people WHERE email = 'cargo.driver2@example.com'
UNION ALL SELECT id, 'housekeeping'::public.staff_department, 'housekeeping'::public.app_role, 'approved' FROM people WHERE email = 'cargo.house@example.com';

INSERT INTO public.vehicles (name, registration, daily_rate, is_active)
VALUES ('Cargo Truck', 'CGO 100', 300, true);

INSERT INTO public.bookings (user_id, title, status, total_amount)
SELECT id, 'Cargo booking', 'pending', 800 FROM people WHERE email = 'cargo.customer@example.com';

INSERT INTO public.booking_services (booking_id, kind, label, amount)
SELECT id, 'cargo', 'Cargo movement', 800 FROM public.bookings WHERE title = 'Cargo booking';

INSERT INTO public.payments (user_id, booking_id, amount, currency, status, reference)
SELECT b.user_id, b.id, 800, 'ZMW', 'approved', 'PAY-CGO-1'
FROM public.bookings b WHERE b.title = 'Cargo booking';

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
  ops uuid;
  finance uuid;
  support uuid;
  admin uuid;
  driver uuid;
  driver2 uuid;
  house uuid;
  customer uuid;
  vehicle uuid;
  booking uuid;
  result jsonb;
  again jsonb;
  first_order uuid;
  second_order uuid;
  first_shipment uuid;
  second_shipment uuid;
  seen integer;
  amount numeric;
  reference_a text;
  reference_b text;
BEGIN
  SELECT id INTO ops FROM people WHERE email = 'cargo.ops@example.com';
  SELECT id INTO finance FROM people WHERE email = 'cargo.finance@example.com';
  SELECT id INTO support FROM people WHERE email = 'cargo.support@example.com';
  SELECT id INTO admin FROM people WHERE email = 'cargo.admin@example.com';
  SELECT id INTO driver FROM people WHERE email = 'cargo.driver@example.com';
  SELECT id INTO driver2 FROM people WHERE email = 'cargo.driver2@example.com';
  SELECT id INTO house FROM people WHERE email = 'cargo.house@example.com';
  SELECT id INTO customer FROM people WHERE email = 'cargo.customer@example.com';
  SELECT id INTO vehicle FROM public.vehicles WHERE registration = 'CGO 100';
  SELECT id INTO booking FROM public.bookings WHERE title = 'Cargo booking';

  EXECUTE 'SET LOCAL ROLE authenticated';
  PERFORM set_config('request.jwt.claim.sub', ops::text, true);

  result := public.create_cargo_order(
    customer, 'Boxes of documents', 'General', 2, 12, 40, 30, 20,
    'Lusaka depot', 'Kitwe depot', 'Anna', '0970000001', 'Ben', '0960000002',
    timestamp '2027-09-01 08:00', timestamp '2027-09-02 08:00', 'Keep dry', 5,
    NULL, booking, '11111111-1111-4111-8111-111111111111'
  );
  again := public.create_cargo_order(
    customer, 'Boxes of documents', 'General', 2, 12, 40, 30, 20,
    'Lusaka depot', 'Kitwe depot', 'Anna', '0970000001', 'Ben', '0960000002',
    timestamp '2027-09-01 08:00', timestamp '2027-09-02 08:00', 'Keep dry', 5,
    NULL, booking, '11111111-1111-4111-8111-111111111111'
  );
  IF (result->>'id') IS DISTINCT FROM (again->>'id') THEN
    RAISE EXCEPTION 'Repeating the same cargo request created a second order';
  END IF;
  first_order := (result->>'id')::uuid;
  SELECT estimated_amount, reference INTO amount, reference_a FROM public.cargo_orders WHERE id = first_order;
  IF amount <> 800 THEN
    RAISE EXCEPTION 'The catalogue charge was overwritten: %', amount;
  END IF;

  PERFORM public._expect_fail(
    format('SELECT public.create_cargo_order(%L, '''', ''General'', 1, NULL, NULL, NULL, NULL, ''A'', ''B'', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL)', customer),
    'required'
  );

  PERFORM public.set_cargo_order_status(first_order, 'confirmed');
  PERFORM public.update_cargo_order(
    first_order, 'Boxes of documents', 'General', 3, 12, 40, 30, 20,
    'Lusaka depot', 'Ndola depot', 'Anna', '0970000001', 'Ben', '0960000002',
    timestamp '2027-09-01 08:00', timestamp '2027-09-02 08:00', 'Keep dry', 1
  );
  SELECT estimated_amount INTO amount FROM public.cargo_orders WHERE id = first_order;
  IF amount <> 800 THEN
    RAISE EXCEPTION 'An edit overwrote the catalogue charge';
  END IF;

  result := public.create_cargo_shipment(first_order);
  first_shipment := (result->>'id')::uuid;
  PERFORM public._expect_fail(format('SELECT public.create_cargo_shipment(%L)', first_order), 'already');

  result := public.create_cargo_order(
    customer, 'Spare parts', 'Parts', 1, NULL, NULL, NULL, NULL,
    'Lusaka depot', 'Kabwe', NULL, NULL, NULL, NULL,
    timestamp '2027-09-01 10:00', timestamp '2027-09-02 10:00', NULL, 40,
    NULL, NULL, NULL
  );
  second_order := (result->>'id')::uuid;
  PERFORM public.set_cargo_order_status(second_order, 'confirmed');
  result := public.create_cargo_shipment(second_order);
  second_shipment := (result->>'id')::uuid;
  SELECT reference INTO reference_b FROM public.cargo_shipments WHERE id = second_shipment;
  IF reference_a IS NULL OR reference_b IS NULL OR (SELECT reference FROM public.cargo_shipments WHERE id = first_shipment) = reference_b THEN
    RAISE EXCEPTION 'Shipment references were not unique';
  END IF;

  PERFORM public.assign_cargo_shipment(first_shipment, driver, vehicle);
  PERFORM public._expect_fail(
    format('SELECT public.assign_cargo_shipment(%L, %L, %L)', second_shipment, driver2, vehicle),
    'booked'
  );
  PERFORM public._expect_fail(
    format('SELECT public.set_cargo_shipment_status(%L, ''delivered'', NULL)', first_shipment),
    'not allowed'
  );

  PERFORM public.set_cargo_shipment_status(first_shipment, 'collected', NULL);
  IF (SELECT collected_at FROM public.cargo_shipments WHERE id = first_shipment) IS NULL THEN
    RAISE EXCEPTION 'Collection was not recorded';
  END IF;
  PERFORM public.update_cargo_movement(first_shipment, timestamp '2027-09-01 09:00', NULL, 'Collected at the gate', NULL);
  SELECT count(*) INTO seen FROM public.cargo_tracking_events WHERE shipment_id = first_shipment;
  IF seen < 2 THEN
    RAISE EXCEPTION 'Tracking events were not stored';
  END IF;

  PERFORM set_config('request.jwt.claim.sub', finance::text, true);
  PERFORM public._expect_fail(format('SELECT public.set_cargo_order_status(%L, ''cancelled'')', second_order), 'cannot');
  SELECT count(*) INTO seen FROM public.payments WHERE booking_id = booking AND status = 'approved';
  IF seen <> 1 THEN
    RAISE EXCEPTION 'Finance could not see the verified cargo payment';
  END IF;

  PERFORM set_config('request.jwt.claim.sub', support::text, true);
  PERFORM public._expect_fail(format('SELECT public.assign_cargo_shipment(%L, %L, NULL)', first_shipment, driver), 'cannot');

  PERFORM set_config('request.jwt.claim.sub', ops::text, true);
  SELECT count(*) INTO seen FROM public.payments WHERE booking_id = booking;
  IF seen <> 0 THEN
    RAISE EXCEPTION 'Operations can see cargo payments';
  END IF;

  PERFORM set_config('request.jwt.claim.sub', customer::text, true);
  PERFORM public._expect_fail(format('UPDATE public.cargo_orders SET description = ''changed'' WHERE id = %L', first_order), 'cannot');

  PERFORM set_config('request.jwt.claim.sub', house::text, true);
  SELECT count(*) INTO seen FROM public.cargo_orders;
  IF seen <> 0 THEN
    RAISE EXCEPTION 'Housekeeping can read cargo orders';
  END IF;

  PERFORM set_config('request.jwt.claim.sub', ops::text, true);
  PERFORM public._expect_fail(format('DELETE FROM public.cargo_orders WHERE id = %L', second_order), 'administrator');

  PERFORM set_config('request.jwt.claim.sub', admin::text, true);
  DELETE FROM public.cargo_orders WHERE id = second_order;
  SELECT count(*) INTO seen FROM public.audit_logs WHERE entity_id = second_order::text AND action = 'cargo_orders.deleted';
  IF seen <> 1 THEN
    RAISE EXCEPTION 'Deleting a cargo order did not write an audit row';
  END IF;
  SELECT count(*) INTO seen FROM public.audit_logs WHERE entity_id = first_order::text AND action LIKE 'cargo_orders.%';
  IF seen < 1 THEN
    RAISE EXCEPTION 'Cargo changes were not audited';
  END IF;

  RAISE NOTICE 'Admin cargo checks passed';
END $$;
