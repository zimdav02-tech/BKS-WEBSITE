\set ON_ERROR_STOP on

INSERT INTO auth.users (email, raw_user_meta_data) VALUES
  ('rls.customer@example.com', '{"full_name":"Listing Customer"}'),
  ('rls.ops@example.com', '{"full_name":"Ops Employee"}'),
  ('rls.finance.manager@example.com', '{"full_name":"Finance Manager"}'),
  ('rls.ops.manager@example.com', '{"full_name":"Ops Manager"}'),
  ('rls.super@example.com', '{"full_name":"Super Admin"}'),
  ('rls.house@example.com', '{"full_name":"Housekeeper"}');

CREATE TEMP TABLE people AS
SELECT email, id FROM auth.users WHERE email LIKE 'rls.%@example.com';

INSERT INTO public.user_roles (user_id, role)
SELECT id, 'operations'::public.app_role FROM people WHERE email = 'rls.ops@example.com'
UNION ALL SELECT id, 'manager'::public.app_role FROM people WHERE email = 'rls.finance.manager@example.com'
UNION ALL SELECT id, 'manager'::public.app_role FROM people WHERE email = 'rls.ops.manager@example.com'
UNION ALL SELECT id, 'super_admin'::public.app_role FROM people WHERE email = 'rls.super@example.com'
UNION ALL SELECT id, 'housekeeping'::public.app_role FROM people WHERE email = 'rls.house@example.com';

INSERT INTO public.employee_profiles (user_id, department, requested_role, employment_status)
SELECT id, 'operations'::public.staff_department, 'operations'::public.app_role, 'approved' FROM people WHERE email = 'rls.ops@example.com'
UNION ALL SELECT id, 'finance'::public.staff_department, 'manager'::public.app_role, 'approved' FROM people WHERE email = 'rls.finance.manager@example.com'
UNION ALL SELECT id, 'operations'::public.staff_department, 'manager'::public.app_role, 'approved' FROM people WHERE email = 'rls.ops.manager@example.com'
UNION ALL SELECT id, 'administration'::public.staff_department, 'super_admin'::public.app_role, 'approved' FROM people WHERE email = 'rls.super@example.com'
UNION ALL SELECT id, 'housekeeping'::public.staff_department, 'housekeeping'::public.app_role, 'approved' FROM people WHERE email = 'rls.house@example.com';

INSERT INTO public.apartments (name, city, nightly_rate, is_active, hold_reason)
VALUES
  ('Open Suite', 'Lusaka', 800, true, NULL),
  ('Held Suite', 'Lusaka', 900, false, 'maintenance');

INSERT INTO public.vehicles (name, registration, daily_rate, is_active, status, notes, insurance_info, mileage)
VALUES
  ('Hire Car', 'BKS 1', 400, true, 'available', 'Internal note', 'Policy 9', 12000),
  ('Workshop Car', 'BKS 2', 400, true, 'available', 'In workshop', 'Policy 8', 8000);

UPDATE public.vehicles SET status = 'maintenance', service_hold = 'maintenance' WHERE name = 'Workshop Car';

INSERT INTO public.apartment_blackouts (apartment_id, start_date, end_date, reason)
SELECT id, CURRENT_DATE + 10, CURRENT_DATE + 12, 'Private maintenance'
FROM public.apartments WHERE name = 'Open Suite';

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
  finance_manager uuid;
  ops_manager uuid;
  super_id uuid;
  house uuid;
  open_apartment uuid;
  hire_vehicle uuid;
  seen integer;
BEGIN
  SELECT id INTO customer FROM people WHERE email = 'rls.customer@example.com';
  SELECT id INTO ops FROM people WHERE email = 'rls.ops@example.com';
  SELECT id INTO finance_manager FROM people WHERE email = 'rls.finance.manager@example.com';
  SELECT id INTO ops_manager FROM people WHERE email = 'rls.ops.manager@example.com';
  SELECT id INTO super_id FROM people WHERE email = 'rls.super@example.com';
  SELECT id INTO house FROM people WHERE email = 'rls.house@example.com';
  SELECT id INTO open_apartment FROM public.apartments WHERE name = 'Open Suite';
  SELECT id INTO hire_vehicle FROM public.vehicles WHERE name = 'Hire Car';

  SET LOCAL ROLE anon;
  PERFORM public._expect_fail('SELECT hold_reason FROM public.apartments', 'permission denied');
  PERFORM public._expect_fail('SELECT reason FROM public.apartment_blackouts', 'permission denied');
  PERFORM public._expect_fail('SELECT notes FROM public.vehicles', 'permission denied');
  SELECT count(*) INTO seen FROM public.apartment_listings;
  IF seen <> 1 THEN RAISE EXCEPTION 'Anonymous visitors cannot browse the approved apartment listing'; END IF;
  SELECT count(*) INTO seen FROM public.vehicle_listings;
  IF seen <> 1 THEN RAISE EXCEPTION 'Anonymous visitors cannot browse the approved vehicle listing'; END IF;
  IF public.is_apartment_available(open_apartment, now() + interval '10 days', now() + interval '11 days', NULL) THEN
    RAISE EXCEPTION 'Blackout dates were still bookable';
  END IF;

  RESET ROLE;
  PERFORM set_config('request.jwt.claim.sub', customer::text, true);
  SET LOCAL ROLE authenticated;
  SELECT count(*) INTO seen FROM public.apartments;
  IF seen <> 0 THEN RAISE EXCEPTION 'A customer read apartment management records'; END IF;
  SELECT count(*) INTO seen FROM public.vehicles;
  IF seen <> 0 THEN RAISE EXCEPTION 'A customer read fleet management records'; END IF;
  SELECT count(*) INTO seen FROM public.apartment_blackouts;
  IF seen <> 0 THEN RAISE EXCEPTION 'A customer read blackout records'; END IF;
  SELECT count(*) INTO seen FROM public.apartment_listings;
  IF seen <> 1 THEN RAISE EXCEPTION 'A customer cannot browse approved apartments'; END IF;
  SELECT count(*) INTO seen FROM public.vehicle_listings WHERE registration = 'BKS 1';
  IF seen <> 1 THEN RAISE EXCEPTION 'A customer cannot browse the hire vehicle'; END IF;
  SELECT count(*) INTO seen FROM public.staff_vehicle_catalogue;
  IF seen <> 0 THEN RAISE EXCEPTION 'A customer read the staff vehicle catalogue'; END IF;
  PERFORM public._expect_fail(
    'UPDATE public.apartments SET nightly_rate = 1 WHERE id = ''' || open_apartment || '''',
    'row-level security'
  );
  PERFORM public._expect_fail(
    'INSERT INTO public.apartment_blackouts (apartment_id, start_date, end_date, reason) VALUES (''' || open_apartment || ''', CURRENT_DATE + 20, CURRENT_DATE + 21, ''no'')',
    'row-level security'
  );
  PERFORM public._expect_fail(
    'DELETE FROM public.vehicles WHERE id = ''' || hire_vehicle || '''',
    'row-level security'
  );

  RESET ROLE;
  PERFORM set_config('request.jwt.claim.sub', ops::text, true);
  SET LOCAL ROLE authenticated;
  SELECT count(*) INTO seen FROM public.apartments;
  IF seen <> 2 THEN RAISE EXCEPTION 'Operations cannot read apartment records'; END IF;
  SELECT count(*) INTO seen FROM public.apartment_blackouts;
  IF seen <> 1 THEN RAISE EXCEPTION 'Operations cannot read blackouts'; END IF;
  UPDATE public.vehicles SET notes = 'Checked' WHERE id = hire_vehicle;
  SELECT count(*) INTO seen FROM public.vehicles WHERE notes = 'Checked';
  IF seen <> 1 THEN RAISE EXCEPTION 'Operations could not update a vehicle'; END IF;

  RESET ROLE;
  PERFORM set_config('request.jwt.claim.sub', house::text, true);
  SET LOCAL ROLE authenticated;
  SELECT count(*) INTO seen FROM public.apartment_blackouts;
  IF seen <> 1 THEN RAISE EXCEPTION 'Housekeeping cannot read blackouts'; END IF;
  SELECT count(*) INTO seen FROM public.vehicles;
  IF seen <> 0 THEN RAISE EXCEPTION 'Housekeeping read fleet records'; END IF;
  PERFORM public._expect_fail(
    'UPDATE public.apartments SET nightly_rate = 10 WHERE id = ''' || open_apartment || '''',
    'row-level security'
  );

  RESET ROLE;
  PERFORM set_config('request.jwt.claim.sub', finance_manager::text, true);
  SET LOCAL ROLE authenticated;
  SELECT count(*) INTO seen FROM public.apartments;
  IF seen <> 0 THEN RAISE EXCEPTION 'A finance manager read apartment management records'; END IF;
  PERFORM public._expect_fail(
    'UPDATE public.vehicles SET daily_rate = 1 WHERE id = ''' || hire_vehicle || '''',
    'row-level security'
  );
  SELECT count(*) INTO seen FROM public.staff_vehicle_catalogue;
  IF seen <> 2 THEN RAISE EXCEPTION 'A finance manager cannot see staff vehicle labels'; END IF;

  RESET ROLE;
  PERFORM set_config('request.jwt.claim.sub', ops_manager::text, true);
  SET LOCAL ROLE authenticated;
  UPDATE public.apartments SET nightly_rate = 850 WHERE id = open_apartment;
  SELECT count(*) INTO seen FROM public.apartments WHERE nightly_rate = 850;
  IF seen <> 1 THEN RAISE EXCEPTION 'An operations manager could not update an apartment'; END IF;

  RESET ROLE;
  PERFORM set_config('request.jwt.claim.sub', super_id::text, true);
  SET LOCAL ROLE authenticated;
  SELECT count(*) INTO seen FROM public.apartments;
  IF seen <> 2 THEN RAISE EXCEPTION 'Super Admin cannot read apartments'; END IF;
  SELECT count(*) INTO seen FROM public.vehicles WHERE insurance_info IS NOT NULL;
  IF seen <> 2 THEN RAISE EXCEPTION 'Super Admin cannot read fleet records'; END IF;
  DELETE FROM public.apartment_blackouts WHERE apartment_id = open_apartment;
  SELECT count(*) INTO seen FROM public.apartment_blackouts;
  IF seen <> 0 THEN RAISE EXCEPTION 'Super Admin could not delete a blackout'; END IF;

  RESET ROLE;
  IF (SELECT nightly_rate FROM public.apartments WHERE id = open_apartment) <> 850 THEN
    RAISE EXCEPTION 'Apartment update did not persist';
  END IF;
  IF (SELECT count(*) FROM public.vehicles) <> 2 THEN
    RAISE EXCEPTION 'Vehicle records were deleted';
  END IF;
END $$;
