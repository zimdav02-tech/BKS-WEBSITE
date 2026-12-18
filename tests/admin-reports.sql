\set ON_ERROR_STOP on

INSERT INTO auth.users (email, raw_user_meta_data) VALUES
  ('rep.customer@example.com', '{"full_name":"Report Customer"}'),
  ('rep.admin@example.com', '{"full_name":"Report Admin"}'),
  ('rep.finance@example.com', '{"full_name":"Report Finance"}'),
  ('rep.ops@example.com', '{"full_name":"Report Operations"}'),
  ('rep.manager@example.com', '{"full_name":"Report Ops Manager"}'),
  ('rep.house@example.com', '{"full_name":"Report House Manager"}'),
  ('rep.support@example.com', '{"full_name":"Report Support"}'),
  ('rep.driver@example.com', '{"full_name":"Report Driver"}');

CREATE TEMP TABLE people AS
SELECT email, id FROM auth.users WHERE email LIKE 'rep.%@example.com';

INSERT INTO public.user_roles (user_id, role)
SELECT id, 'admin'::public.app_role FROM people WHERE email = 'rep.admin@example.com'
UNION ALL SELECT id, 'finance'::public.app_role FROM people WHERE email = 'rep.finance@example.com'
UNION ALL SELECT id, 'operations'::public.app_role FROM people WHERE email = 'rep.ops@example.com'
UNION ALL SELECT id, 'manager'::public.app_role FROM people WHERE email = 'rep.manager@example.com'
UNION ALL SELECT id, 'manager'::public.app_role FROM people WHERE email = 'rep.house@example.com'
UNION ALL SELECT id, 'support'::public.app_role FROM people WHERE email = 'rep.support@example.com'
UNION ALL SELECT id, 'driver'::public.app_role FROM people WHERE email = 'rep.driver@example.com';

INSERT INTO public.employee_profiles (user_id, department, requested_role, employment_status, created_at)
SELECT id, 'administration'::public.staff_department, 'admin'::public.app_role, 'approved', '2026-12-02 09:00+02'::timestamptz::timestamptz FROM people WHERE email = 'rep.admin@example.com'
UNION ALL SELECT id, 'finance'::public.staff_department, 'finance'::public.app_role, 'approved', '2026-12-02 09:00+02'::timestamptz FROM people WHERE email = 'rep.finance@example.com'
UNION ALL SELECT id, 'operations'::public.staff_department, 'operations'::public.app_role, 'approved', '2026-12-02 09:00+02'::timestamptz FROM people WHERE email = 'rep.ops@example.com'
UNION ALL SELECT id, 'operations'::public.staff_department, 'manager'::public.app_role, 'approved', '2026-12-02 09:00+02'::timestamptz FROM people WHERE email = 'rep.manager@example.com'
UNION ALL SELECT id, 'housekeeping'::public.staff_department, 'manager'::public.app_role, 'approved', '2026-12-02 09:00+02'::timestamptz FROM people WHERE email = 'rep.house@example.com'
UNION ALL SELECT id, 'support'::public.staff_department, 'support'::public.app_role, 'approved', '2026-12-02 09:00+02'::timestamptz FROM people WHERE email = 'rep.support@example.com';

UPDATE public.profiles
SET created_at = '2026-12-05 09:00+02'
WHERE id = (SELECT id FROM people WHERE email = 'rep.customer@example.com');

INSERT INTO public.vehicles (name, seats) VALUES ('Report Van', 4);

INSERT INTO public.bookings (user_id, title, status, total_amount, currency, created_at)
SELECT id, 'Vehicle hire', 'approved'::public.booking_status, 1000, 'ZMW', '2026-12-10 10:00+02'::timestamptz FROM people WHERE email = 'rep.customer@example.com'
UNION ALL SELECT id, 'Apartment stay', 'pending'::public.booking_status, 200, 'ZMW', '2026-12-10 11:00+02'::timestamptz FROM people WHERE email = 'rep.customer@example.com'
UNION ALL SELECT id, 'Cancelled hire', 'cancelled'::public.booking_status, 500, 'ZMW', '2026-12-10 12:00+02'::timestamptz FROM people WHERE email = 'rep.customer@example.com'
UNION ALL SELECT id, 'Tour and car', 'completed'::public.booking_status, 300, 'ZMW', '2026-12-11 10:00+02'::timestamptz FROM people WHERE email = 'rep.customer@example.com'
UNION ALL SELECT id, 'Earlier hire', 'pending'::public.booking_status, 80, 'ZMW', '2026-11-15 10:00+02'::timestamptz FROM people WHERE email = 'rep.customer@example.com';

INSERT INTO public.booking_services (booking_id, kind, label, amount)
SELECT id, 'vehicle'::public.service_kind, 'Car', 1000 FROM public.bookings WHERE title = 'Vehicle hire'
UNION ALL SELECT id, 'apartment'::public.service_kind, 'Stay', 200 FROM public.bookings WHERE title = 'Apartment stay'
UNION ALL SELECT id, 'vehicle'::public.service_kind, 'Car', 500 FROM public.bookings WHERE title = 'Cancelled hire'
UNION ALL SELECT id, 'vehicle'::public.service_kind, 'Car', 150 FROM public.bookings WHERE title = 'Tour and car'
UNION ALL SELECT id, 'tour'::public.service_kind, 'Tour', 150 FROM public.bookings WHERE title = 'Tour and car'
UNION ALL SELECT id, 'vehicle'::public.service_kind, 'Car', 80 FROM public.bookings WHERE title = 'Earlier hire';

INSERT INTO public.payments (user_id, booking_id, amount, currency, status, reference, created_at, reviewed_at)
SELECT people.id, booking.id, 400, 'ZMW', 'approved'::public.payment_status, 'PAY-OK', '2026-12-10 10:00+02'::timestamptz, '2026-12-10 15:00+02'::timestamptz
FROM people, public.bookings booking
WHERE people.email = 'rep.customer@example.com' AND booking.title = 'Vehicle hire'
UNION ALL
SELECT people.id, booking.id, 100, 'ZMW', 'pending'::public.payment_status, 'PAY-WAIT', '2026-12-10 16:00+02'::timestamptz, NULL::timestamptz
FROM people, public.bookings booking
WHERE people.email = 'rep.customer@example.com' AND booking.title = 'Vehicle hire'
UNION ALL
SELECT people.id, booking.id, 25, 'ZMW', 'refunded'::public.payment_status, 'PAY-BACK', '2026-12-10 17:00+02'::timestamptz, '2026-12-10 18:00+02'::timestamptz
FROM people, public.bookings booking
WHERE people.email = 'rep.customer@example.com' AND booking.title = 'Vehicle hire'
UNION ALL
SELECT people.id, booking.id, 20, 'ZMW', 'rejected'::public.payment_status, 'PAY-NO', '2026-12-10 19:00+02'::timestamptz, '2026-12-10 19:30+02'::timestamptz
FROM people, public.bookings booking
WHERE people.email = 'rep.customer@example.com' AND booking.title = 'Vehicle hire'
UNION ALL
SELECT id, NULL, 10, 'USD', 'approved'::public.payment_status, 'PAY-USD', '2026-12-12 10:00+02'::timestamptz, '2026-12-12 10:00+02'::timestamptz
FROM people WHERE email = 'rep.customer@example.com';

INSERT INTO public.airport_transfers (
  booking_id, user_id, flight_number, airport, pickup_location, driver_name, vehicle_id, ops_status, created_at
)
SELECT booking.id, booking.user_id, 'BA123', 'Lusaka', 'Airport', 'Assigned Driver', vehicle.id, 'completed', '2026-12-10 10:00+02'::timestamptz
FROM public.bookings booking, public.vehicles vehicle
WHERE booking.title = 'Vehicle hire' AND vehicle.name = 'Report Van';

INSERT INTO public.cargo_orders (
  user_id, description, category, packages, collection_address, delivery_address, created_at
)
SELECT id, 'Boxes', 'General', 2, 'Lusaka depot', 'Ndola', '2026-12-10 10:00+02'
FROM people WHERE email = 'rep.customer@example.com';

UPDATE public.cargo_orders SET status = 'confirmed' WHERE description = 'Boxes';

INSERT INTO public.cargo_shipments (cargo_order_id, created_at)
SELECT id, '2026-12-10 10:30+02' FROM public.cargo_orders WHERE description = 'Boxes';

UPDATE public.cargo_shipments
SET status = 'collected', driver_id = people.id, vehicle_id = vehicle.id, collected_at = '2026-12-10 12:00+02'
FROM public.cargo_orders cargo, people, public.vehicles vehicle
WHERE cargo.description = 'Boxes'
  AND cargo_shipments.cargo_order_id = cargo.id
  AND people.email = 'rep.ops@example.com'
  AND vehicle.name = 'Report Van';

UPDATE public.cargo_shipments SET status = 'awaiting_dispatch' WHERE cargo_order_id IN (SELECT id FROM public.cargo_orders WHERE description = 'Boxes');
UPDATE public.cargo_shipments SET status = 'dispatched' WHERE cargo_order_id IN (SELECT id FROM public.cargo_orders WHERE description = 'Boxes');
UPDATE public.cargo_shipments SET status = 'in_transit' WHERE cargo_order_id IN (SELECT id FROM public.cargo_orders WHERE description = 'Boxes');
UPDATE public.cargo_shipments SET status = 'out_for_delivery' WHERE cargo_order_id IN (SELECT id FROM public.cargo_orders WHERE description = 'Boxes');
UPDATE public.cargo_shipments SET status = 'delivered', delivered_at = '2026-12-11 10:00+02' WHERE cargo_order_id IN (SELECT id FROM public.cargo_orders WHERE description = 'Boxes');

INSERT INTO public.conversations (user_id, subject, category, support_status, department, created_at, updated_at)
SELECT id, 'Need a receipt', 'Payment Enquiry', 'resolved', 'support'::public.staff_department, '2026-12-10 08:00+02'::timestamptz, '2026-12-12 08:00+02'::timestamptz
FROM people WHERE email = 'rep.customer@example.com'
UNION ALL
SELECT id, 'Still open', 'General Enquiry', 'open', 'support'::public.staff_department, '2026-12-11 08:00+02'::timestamptz, '2026-12-11 08:00+02'::timestamptz
FROM people WHERE email = 'rep.customer@example.com';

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
  admin uuid;
  finance uuid;
  ops uuid;
  manager uuid;
  house uuid;
  support uuid;
  driver uuid;
  customer uuid;
  report jsonb;
  verified numeric;
  usd numeric;
BEGIN
  SELECT id INTO admin FROM people WHERE email = 'rep.admin@example.com';
  SELECT id INTO finance FROM people WHERE email = 'rep.finance@example.com';
  SELECT id INTO ops FROM people WHERE email = 'rep.ops@example.com';
  SELECT id INTO manager FROM people WHERE email = 'rep.manager@example.com';
  SELECT id INTO house FROM people WHERE email = 'rep.house@example.com';
  SELECT id INTO support FROM people WHERE email = 'rep.support@example.com';
  SELECT id INTO driver FROM people WHERE email = 'rep.driver@example.com';
  SELECT id INTO customer FROM people WHERE email = 'rep.customer@example.com';

  EXECUTE 'SET LOCAL ROLE authenticated';
  PERFORM set_config('request.jwt.claim.sub', admin::text, true);
  report := public.admin_report('2026-12-01', '2026-12-18', NULL, NULL, NULL, NULL, 80);

  IF (report->'bookings'->>'total')::int <> 4 THEN
    RAISE EXCEPTION 'Bookings were counted more than once or the period was wrong: %', report->'bookings'->>'total';
  END IF;
  IF (report->'bookings'->>'confirmed')::int <> 1
     OR (report->'bookings'->>'pending')::int <> 1
     OR (report->'bookings'->>'completed')::int <> 1
     OR (report->'bookings'->>'cancelled')::int <> 1 THEN
    RAISE EXCEPTION 'Booking statuses did not match the records: %', report->'bookings';
  END IF;
  IF (report->'bookings'->>'previousTotal')::int <> 1 THEN
    RAISE EXCEPTION 'The previous period did not contain the earlier booking';
  END IF;
  IF (report->'finance'->>'quoted')::numeric <> 1500 THEN
    RAISE EXCEPTION 'Quoted value included cancelled or received money: %', report->'finance'->>'quoted';
  END IF;
  IF (report->'finance'->>'outstanding')::numeric <> 1100 THEN
    RAISE EXCEPTION 'Outstanding balance was not the quote minus same-currency verified payments: %', report->'finance'->>'outstanding';
  END IF;

  SELECT (item->>'verified')::numeric INTO verified
  FROM jsonb_array_elements(report->'finance'->'byCurrency') item
  WHERE item->>'currency' = 'ZMW';
  SELECT (item->>'verified')::numeric INTO usd
  FROM jsonb_array_elements(report->'finance'->'byCurrency') item
  WHERE item->>'currency' = 'USD';
  IF verified <> 400 OR usd <> 10 THEN
    RAISE EXCEPTION 'Verified revenue mixed currencies or counted an unverified payment: ZMW %, USD %', verified, usd;
  END IF;
  IF (
    SELECT (item->>'pending')::numeric
    FROM jsonb_array_elements(report->'finance'->'byCurrency') item
    WHERE item->>'currency' = 'ZMW'
  ) <> 100 THEN
    RAISE EXCEPTION 'Pending payments were not kept separate';
  END IF;
  IF (
    SELECT (item->>'refunded')::numeric
    FROM jsonb_array_elements(report->'finance'->'byCurrency') item
    WHERE item->>'currency' = 'ZMW'
  ) <> 25 THEN
    RAISE EXCEPTION 'Refunded payments were not kept separate';
  END IF;
  IF (report->'transfers'->>'total')::int <> 1 OR (report->'transfers'->>'withDriver')::int <> 1 THEN
    RAISE EXCEPTION 'Transfer assignment figures were wrong: %', report->'transfers';
  END IF;
  IF (report->'cargo'->>'orders')::int <> 1 OR (report->'cargo'->>'delivered')::int <> 1 THEN
    RAISE EXCEPTION 'Cargo delivery figures were wrong: %', report->'cargo';
  END IF;
  IF (report->'customers'->>'registered')::int <> 1 OR (report->'customers'->>'newRegistrations')::int <> 1 THEN
    RAISE EXCEPTION 'Customer totals included staff or missed the registration: %', report->'customers';
  END IF;
  IF (report->'employees'->>'approved')::int <> 6 THEN
    RAISE EXCEPTION 'Approved employees were not counted once each: %', report->'employees'->>'approved';
  END IF;
  IF (report->'support'->>'total')::int <> 2
     OR (report->'support'->>'open')::int <> 1
     OR (report->'support'->>'resolved')::int <> 1
     OR (report->'support'->>'averageResolutionHours')::numeric <> 48 THEN
    RAISE EXCEPTION 'Support figures were wrong: %', report->'support';
  END IF;

  PERFORM set_config('request.jwt.claim.sub', finance::text, true);
  report := public.admin_report('2026-12-01', '2026-12-18', NULL, NULL, NULL, NULL, 80);
  IF report ? 'support' OR report ? 'employees' OR NOT (report ? 'finance') THEN
    RAISE EXCEPTION 'Finance can see a report outside the financial section';
  END IF;

  PERFORM set_config('request.jwt.claim.sub', ops::text, true);
  report := public.admin_report('2026-12-01', '2026-12-18', NULL, NULL, NULL, NULL, 80);
  IF report ? 'finance' OR (report->'bookings'->>'total')::int <> 4 THEN
    RAISE EXCEPTION 'Operations received financial figures or lost booking records';
  END IF;

  PERFORM set_config('request.jwt.claim.sub', manager::text, true);
  report := public.admin_report('2026-12-01', '2026-12-18', NULL, NULL, NULL, NULL, 80);
  IF report ? 'finance' OR (report->'bookings'->>'total')::int <> 3 OR report->>'appliedDepartment' <> 'operations' THEN
    RAISE EXCEPTION 'The operations manager saw another department or company payments: %', report->'bookings'->>'total';
  END IF;
  PERFORM public._expect_fail(
    format('SELECT public.admin_report(%L::date, %L::date, %L, NULL, NULL, NULL, 80)', '2026-12-01', '2026-12-18', 'finance'),
    'own department'
  );

  PERFORM set_config('request.jwt.claim.sub', house::text, true);
  report := public.admin_report('2026-12-01', '2026-12-18', NULL, NULL, NULL, NULL, 80);
  IF report ? 'finance' OR report ? 'transfers' OR (report->'bookings'->>'total')::int <> 1 THEN
    RAISE EXCEPTION 'The housekeeping manager saw records outside housekeeping';
  END IF;

  PERFORM set_config('request.jwt.claim.sub', support::text, true);
  report := public.admin_report('2026-12-01', '2026-12-18', NULL, NULL, NULL, NULL, 80);
  IF report ? 'finance' OR report ? 'bookings' OR (report->'support'->>'total')::int <> 2 THEN
    RAISE EXCEPTION 'Support received a report other than the support centre';
  END IF;
  PERFORM public._expect_fail(
    format('SELECT public.record_report_export(%L, %L, %L::date, %L::date, NULL, NULL, NULL)', 'finance', 'pdf', '2026-12-01', '2026-12-18'),
    'cannot export'
  );

  PERFORM set_config('request.jwt.claim.sub', finance::text, true);
  PERFORM public.record_report_export('finance', 'csv', '2026-12-01', '2026-12-18', NULL, NULL, NULL);
  RESET ROLE;
  IF (
    SELECT count(*) FROM public.audit_logs
    WHERE actor_id = finance AND action = 'report.export' AND entity_id = 'finance'
  ) <> 1 THEN
    RAISE EXCEPTION 'The export was not written to the audit log';
  END IF;

  EXECUTE 'SET LOCAL ROLE authenticated';
  PERFORM set_config('request.jwt.claim.sub', driver::text, true);
  PERFORM public._expect_fail('SELECT public.admin_report(NULL, NULL, NULL, NULL, NULL, NULL, 40)', 'cannot view management reports');
  PERFORM set_config('request.jwt.claim.sub', customer::text, true);
  PERFORM public._expect_fail('SELECT public.admin_report(NULL, NULL, NULL, NULL, NULL, NULL, 40)', 'cannot view management reports');
END;
$$;

SELECT 'Admin report checks passed' AS result;
