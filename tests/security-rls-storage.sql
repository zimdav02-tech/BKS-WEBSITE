\set ON_ERROR_STOP on

INSERT INTO auth.users (email, raw_user_meta_data) VALUES
  ('sec.customer.a@example.com', '{"full_name":"Customer A"}'),
  ('sec.customer.b@example.com', '{"full_name":"Customer B"}'),
  ('sec.admin@example.com', '{"full_name":"Security Admin"}'),
  ('sec.super@example.com', '{"full_name":"Security Super"}'),
  ('sec.finance@example.com', '{"full_name":"Security Finance"}'),
  ('sec.support@example.com', '{"full_name":"Security Support"}'),
  ('sec.manager@example.com', '{"full_name":"Security Manager"}'),
  ('sec.ops@example.com', '{"full_name":"Security Operations"}'),
  ('sec.pending@example.com', '{"full_name":"Pending Operations"}'),
  ('sec.driver@example.com', '{"full_name":"Security Driver"}'),
  ('sec.house@example.com', '{"full_name":"Security Housekeeping"}');

CREATE TEMP TABLE people AS
SELECT email, id FROM auth.users WHERE email LIKE 'sec.%@example.com';

INSERT INTO public.user_roles (user_id, role)
SELECT id, 'admin'::public.app_role FROM people WHERE email = 'sec.admin@example.com'
UNION ALL SELECT id, 'super_admin'::public.app_role FROM people WHERE email = 'sec.super@example.com'
UNION ALL SELECT id, 'finance'::public.app_role FROM people WHERE email = 'sec.finance@example.com'
UNION ALL SELECT id, 'support'::public.app_role FROM people WHERE email = 'sec.support@example.com'
UNION ALL SELECT id, 'manager'::public.app_role FROM people WHERE email = 'sec.manager@example.com'
UNION ALL SELECT id, 'operations'::public.app_role FROM people WHERE email = 'sec.ops@example.com'
UNION ALL SELECT id, 'operations'::public.app_role FROM people WHERE email = 'sec.pending@example.com'
UNION ALL SELECT id, 'driver'::public.app_role FROM people WHERE email = 'sec.driver@example.com'
UNION ALL SELECT id, 'housekeeping'::public.app_role FROM people WHERE email = 'sec.house@example.com';

INSERT INTO public.employee_profiles (user_id, department, requested_role, employment_status)
SELECT id, 'administration'::public.staff_department, 'admin'::public.app_role, 'approved' FROM people WHERE email = 'sec.admin@example.com'
UNION ALL SELECT id, 'administration'::public.staff_department, 'super_admin'::public.app_role, 'approved' FROM people WHERE email = 'sec.super@example.com'
UNION ALL SELECT id, 'finance'::public.staff_department, 'finance'::public.app_role, 'approved' FROM people WHERE email = 'sec.finance@example.com'
UNION ALL SELECT id, 'support'::public.staff_department, 'support'::public.app_role, 'approved' FROM people WHERE email = 'sec.support@example.com'
UNION ALL SELECT id, 'operations'::public.staff_department, 'manager'::public.app_role, 'approved' FROM people WHERE email = 'sec.manager@example.com'
UNION ALL SELECT id, 'operations'::public.staff_department, 'operations'::public.app_role, 'approved' FROM people WHERE email = 'sec.ops@example.com'
UNION ALL SELECT id, 'operations'::public.staff_department, 'operations'::public.app_role, 'pending' FROM people WHERE email = 'sec.pending@example.com'
UNION ALL SELECT id, 'operations'::public.staff_department, 'driver'::public.app_role, 'approved' FROM people WHERE email = 'sec.driver@example.com'
UNION ALL SELECT id, 'housekeeping'::public.staff_department, 'housekeeping'::public.app_role, 'approved' FROM people WHERE email = 'sec.house@example.com';

GRANT SELECT ON storage.objects TO anon;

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
  customer_a uuid;
  customer_b uuid;
  admin_id uuid;
  super_id uuid;
  finance_id uuid;
  support_id uuid;
  manager_id uuid;
  ops_id uuid;
  pending_id uuid;
  driver_id uuid;
  house_id uuid;
  apartment_id uuid;
  vehicle_id uuid;
  booking_b uuid;
  file_b uuid;
  image_id uuid;
  blackout_id uuid;
  seen integer;
BEGIN
  SELECT id INTO customer_a FROM people WHERE email = 'sec.customer.a@example.com';
  SELECT id INTO customer_b FROM people WHERE email = 'sec.customer.b@example.com';
  SELECT id INTO admin_id FROM people WHERE email = 'sec.admin@example.com';
  SELECT id INTO super_id FROM people WHERE email = 'sec.super@example.com';
  SELECT id INTO finance_id FROM people WHERE email = 'sec.finance@example.com';
  SELECT id INTO support_id FROM people WHERE email = 'sec.support@example.com';
  SELECT id INTO manager_id FROM people WHERE email = 'sec.manager@example.com';
  SELECT id INTO ops_id FROM people WHERE email = 'sec.ops@example.com';
  SELECT id INTO pending_id FROM people WHERE email = 'sec.pending@example.com';
  SELECT id INTO driver_id FROM people WHERE email = 'sec.driver@example.com';
  SELECT id INTO house_id FROM people WHERE email = 'sec.house@example.com';

  IF EXISTS (
    SELECT 1 FROM pg_policies
    WHERE schemaname = 'public' AND (qual = 'true' OR with_check = 'true')
  ) THEN
    RAISE EXCEPTION 'A public table still has an allow-all policy';
  END IF;

  IF EXISTS (
    SELECT 1 FROM pg_policies
    WHERE schemaname = 'storage'
      AND tablename = 'objects'
      AND cmd IN ('INSERT', 'UPDATE', 'DELETE', 'ALL')
      AND COALESCE(qual, '') !~* 'foldername|owner'
      AND COALESCE(with_check, '') !~* 'foldername|owner'
  ) THEN
    RAISE EXCEPTION 'A storage write policy does not tie the file to an owner or company record';
  END IF;

  INSERT INTO public.apartments (name, city) VALUES ('Security Apartment', 'Lusaka') RETURNING id INTO apartment_id;
  INSERT INTO public.vehicles (name, notes, insurance_info, mileage)
  VALUES ('Security Van', 'internal note', 'private cover', 12000)
  RETURNING id INTO vehicle_id;
  INSERT INTO public.apartment_blackouts (apartment_id, start_date, end_date, reason, created_by)
  VALUES (apartment_id, CURRENT_DATE, CURRENT_DATE + 2, 'Owner stay', ops_id)
  RETURNING id INTO blackout_id;
  INSERT INTO public.bookings (user_id, title, status) VALUES (customer_b, 'Private stay', 'pending') RETURNING id INTO booking_b;
  INSERT INTO public.payments (user_id, booking_id, amount, currency, status, reference)
  VALUES (customer_b, booking_b, 40, 'ZMW', 'pending', 'SEC-PAY');

  INSERT INTO storage.objects (bucket_id, name, owner, owner_id)
  VALUES ('customer-documents', customer_b::text || '/support/private.pdf', customer_b, customer_b::text)
  RETURNING id INTO file_b;
  INSERT INTO storage.objects (bucket_id, name, owner, owner_id)
  VALUES ('payment-proofs', customer_b::text || '/proof.pdf', customer_b, customer_b::text);
  INSERT INTO storage.objects (bucket_id, name, owner, owner_id)
  VALUES ('apartment-images', apartment_id::text || '/front.jpg', ops_id, ops_id::text)
  RETURNING id INTO image_id;

  PERFORM set_config('request.jwt.claim.sub', '', true);
  EXECUTE 'SET LOCAL ROLE anon';
  IF (SELECT count(*) FROM public.apartment_listings WHERE id = apartment_id) <> 1 THEN
    RAISE EXCEPTION 'The public catalogue no longer shows the apartment';
  END IF;
  IF (SELECT count(*) FROM public.vehicle_listings WHERE id = vehicle_id) <> 1 THEN
    RAISE EXCEPTION 'The public catalogue no longer shows the vehicle';
  END IF;
  PERFORM public._expect_fail(
    'SELECT count(*) FROM public.apartments',
    'permission denied'
  );
  PERFORM public._expect_fail(
    'SELECT notes FROM public.vehicles WHERE id = ''' || vehicle_id || '''',
    'permission denied'
  );
  PERFORM public._expect_fail(
    'SELECT count(*) FROM public.apartment_blackouts',
    'permission denied'
  );
  IF (SELECT count(*) FROM storage.objects WHERE id = image_id) <> 1 THEN
    RAISE EXCEPTION 'The public apartment image is no longer readable';
  END IF;
  IF (SELECT count(*) FROM storage.objects WHERE id = file_b) <> 0 THEN
    RAISE EXCEPTION 'An anonymous visitor can read a customer document';
  END IF;

  RESET ROLE;
  PERFORM set_config('request.jwt.claim.sub', customer_a::text, true);
  EXECUTE 'SET LOCAL ROLE authenticated';
  IF (SELECT count(*) FROM public.bookings WHERE id = booking_b) <> 0 THEN
    RAISE EXCEPTION 'Customer A can read Customer B booking';
  END IF;
  IF (SELECT count(*) FROM storage.objects WHERE id = file_b) <> 0 THEN
    RAISE EXCEPTION 'Customer A can read Customer B document';
  END IF;
  IF (SELECT count(*) FROM storage.objects WHERE bucket_id = 'payment-proofs' AND name LIKE customer_b::text || '%') <> 0 THEN
    RAISE EXCEPTION 'Customer A can read Customer B payment proof';
  END IF;
  UPDATE storage.objects SET name = customer_a::text || '/stolen.pdf' WHERE id = file_b;
  DELETE FROM storage.objects WHERE id = file_b;
  UPDATE public.apartments SET nightly_rate = 1 WHERE id = apartment_id;
  IF (SELECT count(*) FROM public.apartment_blackouts) <> 0 THEN
    RAISE EXCEPTION 'A customer can read apartment blackouts';
  END IF;
  PERFORM public._expect_fail(
    'INSERT INTO storage.objects (bucket_id, name, owner, owner_id) VALUES (''customer-documents'', ''' || customer_b || '/support/forged.pdf'', ''' || customer_a || ''', ''' || customer_a || ''')',
    'row-level security'
  );
  PERFORM public._expect_fail(
    'INSERT INTO storage.objects (bucket_id, name, owner, owner_id) VALUES (''apartment-images'', ''' || apartment_id || '/guest.jpg'', ''' || customer_a || ''', ''' || customer_a || ''')',
    'row-level security'
  );

  RESET ROLE;
  IF (SELECT name FROM storage.objects WHERE id = file_b) <> customer_b::text || '/support/private.pdf' THEN
    RAISE EXCEPTION 'Customer A changed Customer B file';
  END IF;
  IF (SELECT nightly_rate FROM public.apartments WHERE id = apartment_id) = 1 THEN
    RAISE EXCEPTION 'A customer changed an apartment rate';
  END IF;
  IF public.is_apartment_available(apartment_id, now(), now() + interval '1 day', NULL) IS NULL THEN
    RAISE EXCEPTION 'Apartment availability no longer answers';
  END IF;

  PERFORM set_config('request.jwt.claim.sub', pending_id::text, true);
  EXECUTE 'SET LOCAL ROLE authenticated';
  IF (SELECT count(*) FROM public.apartment_blackouts) <> 0 THEN
    RAISE EXCEPTION 'An unapproved employee can read blackouts';
  END IF;
  PERFORM public._expect_fail(
    'INSERT INTO storage.objects (bucket_id, name, owner, owner_id) VALUES (''apartment-images'', ''' || apartment_id || '/pending.jpg'', ''' || pending_id || ''', ''' || pending_id || ''')',
    'row-level security'
  );

  RESET ROLE;
  PERFORM set_config('request.jwt.claim.sub', finance_id::text, true);
  EXECUTE 'SET LOCAL ROLE authenticated';
  IF (SELECT count(*) FROM public.apartment_blackouts) <> 0 THEN
    RAISE EXCEPTION 'Finance can read apartment blackouts';
  END IF;
  IF (SELECT count(*) FROM public.payments) <> 1 THEN
    RAISE EXCEPTION 'Finance cannot read the payment record';
  END IF;
  PERFORM public._expect_fail(
    'INSERT INTO storage.objects (bucket_id, name, owner, owner_id) VALUES (''vehicle-images'', ''' || vehicle_id || '/finance.jpg'', ''' || finance_id || ''', ''' || finance_id || ''')',
    'row-level security'
  );

  RESET ROLE;
  PERFORM set_config('request.jwt.claim.sub', support_id::text, true);
  EXECUTE 'SET LOCAL ROLE authenticated';
  IF (SELECT count(*) FROM public.payments) <> 0 THEN
    RAISE EXCEPTION 'Support can read payments';
  END IF;
  IF (SELECT count(*) FROM public.apartment_blackouts) <> 0 THEN
    RAISE EXCEPTION 'Support can read apartment blackouts';
  END IF;

  RESET ROLE;
  PERFORM set_config('request.jwt.claim.sub', driver_id::text, true);
  EXECUTE 'SET LOCAL ROLE authenticated';
  IF (SELECT count(*) FROM public.apartment_blackouts) <> 0 THEN
    RAISE EXCEPTION 'A driver can read apartment blackouts';
  END IF;
  IF (SELECT count(*) FROM public.payments) <> 0 THEN
    RAISE EXCEPTION 'A driver can read payments';
  END IF;

  RESET ROLE;
  PERFORM set_config('request.jwt.claim.sub', house_id::text, true);
  EXECUTE 'SET LOCAL ROLE authenticated';
  IF (SELECT count(*) FROM public.apartment_blackouts) <> 1 THEN
    RAISE EXCEPTION 'Housekeeping cannot read apartment blackouts';
  END IF;

  RESET ROLE;
  PERFORM set_config('request.jwt.claim.sub', ops_id::text, true);
  EXECUTE 'SET LOCAL ROLE authenticated';
  IF (SELECT count(*) FROM public.apartment_blackouts WHERE id = blackout_id) <> 1 THEN
    RAISE EXCEPTION 'Operations cannot read the blackout it manages';
  END IF;
  IF (SELECT count(*) FROM public.apartments WHERE id = apartment_id) <> 1 THEN
    RAISE EXCEPTION 'Operations cannot read the apartment catalogue';
  END IF;
  INSERT INTO storage.objects (bucket_id, name, owner, owner_id)
  VALUES ('apartment-images', apartment_id::text || '/ops.jpg', ops_id, ops_id::text);
  INSERT INTO storage.objects (bucket_id, name, owner, owner_id)
  VALUES ('vehicle-images', vehicle_id::text || '/ops.jpg', ops_id, ops_id::text);
  PERFORM public._expect_fail(
    'INSERT INTO storage.objects (bucket_id, name, owner, owner_id) VALUES (''apartment-images'', ''not-a-record/ops.jpg'', ''' || ops_id || ''', ''' || ops_id || ''')',
    'row-level security'
  );
  DELETE FROM storage.objects WHERE id = image_id;
  UPDATE public.apartments SET nightly_rate = 250 WHERE id = apartment_id;

  RESET ROLE;
  IF EXISTS (SELECT 1 FROM storage.objects WHERE id = image_id) THEN
    RAISE EXCEPTION 'Operations could not remove a company apartment image';
  END IF;
  IF (SELECT nightly_rate FROM public.apartments WHERE id = apartment_id) <> 250 THEN
    RAISE EXCEPTION 'Operations could not update an apartment';
  END IF;

  PERFORM set_config('request.jwt.claim.sub', manager_id::text, true);
  EXECUTE 'SET LOCAL ROLE authenticated';
  IF (SELECT count(*) FROM public.apartment_blackouts WHERE id = blackout_id) <> 1 THEN
    RAISE EXCEPTION 'An operations manager cannot read blackouts';
  END IF;
  PERFORM set_config('request.jwt.claim.sub', finance_id::text, true);
  IF (SELECT count(*) FROM public.employee_profiles WHERE user_id = ops_id) <> 0 THEN
    RAISE EXCEPTION 'Finance can read an operations employee profile';
  END IF;

  RESET ROLE;
  PERFORM set_config('request.jwt.claim.sub', super_id::text, true);
  EXECUTE 'SET LOCAL ROLE authenticated';
  IF (SELECT count(*) FROM public.apartment_blackouts WHERE id = blackout_id) <> 1 THEN
    RAISE EXCEPTION 'Super Admin cannot read blackouts';
  END IF;
  IF (SELECT count(*) FROM public.apartments WHERE id = apartment_id) <> 1 THEN
    RAISE EXCEPTION 'Super Admin cannot read apartments';
  END IF;
  SELECT count(*) INTO seen FROM public.bookings WHERE id = booking_b;
  IF seen <> 1 THEN
    RAISE EXCEPTION 'Super Admin cannot read a customer booking';
  END IF;

  RESET ROLE;
  PERFORM set_config('request.jwt.claim.sub', admin_id::text, true);
  EXECUTE 'SET LOCAL ROLE authenticated';
  IF (SELECT count(*) FROM public.apartment_blackouts WHERE id = blackout_id) <> 1 THEN
    RAISE EXCEPTION 'Admin cannot read blackouts';
  END IF;
END $$;
