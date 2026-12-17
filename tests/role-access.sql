\set ON_ERROR_STOP on

GRANT USAGE ON SCHEMA public TO authenticated;
GRANT USAGE, SELECT ON ALL SEQUENCES IN SCHEMA public TO authenticated;

INSERT INTO auth.users (email, raw_user_meta_data)
VALUES
  ('customer@example.com', '{"full_name":"Customer"}'),
  ('finance.person@example.com', '{"full_name":"Finance"}'),
  ('support.person@example.com', '{"full_name":"Support"}'),
  ('operations.person@example.com', '{"full_name":"Operations"}'),
  ('manager.ops@example.com', '{"full_name":"Ops Manager"}'),
  ('driver.person@example.com', '{"full_name":"Driver"}'),
  ('house.person@example.com', '{"full_name":"Housekeeping"}'),
  ('admin.person@example.com', '{"full_name":"Admin"}'),
  ('pending.person@example.com', '{"full_name":"Pending"}'),
  ('zimdav02@gmail.com', '{"full_name":"Super"}');

CREATE TEMP TABLE ids AS
SELECT email, id FROM auth.users;

INSERT INTO public.user_roles (user_id, role)
SELECT id, 'finance'::public.app_role FROM ids WHERE email = 'finance.person@example.com'
UNION ALL SELECT id, 'support'::public.app_role FROM ids WHERE email = 'support.person@example.com'
UNION ALL SELECT id, 'operations'::public.app_role FROM ids WHERE email = 'operations.person@example.com'
UNION ALL SELECT id, 'manager'::public.app_role FROM ids WHERE email = 'manager.ops@example.com'
UNION ALL SELECT id, 'driver'::public.app_role FROM ids WHERE email = 'driver.person@example.com'
UNION ALL SELECT id, 'housekeeping'::public.app_role FROM ids WHERE email = 'house.person@example.com'
UNION ALL SELECT id, 'admin'::public.app_role FROM ids WHERE email = 'admin.person@example.com';

INSERT INTO public.employee_profiles (user_id, department, requested_role, employment_status)
SELECT id, 'finance'::public.staff_department, 'finance'::public.app_role, 'approved' FROM ids WHERE email = 'finance.person@example.com'
UNION ALL SELECT id, 'support'::public.staff_department, 'support'::public.app_role, 'approved' FROM ids WHERE email = 'support.person@example.com'
UNION ALL SELECT id, 'operations'::public.staff_department, 'operations'::public.app_role, 'approved' FROM ids WHERE email = 'operations.person@example.com'
UNION ALL SELECT id, 'operations'::public.staff_department, 'manager'::public.app_role, 'approved' FROM ids WHERE email = 'manager.ops@example.com'
UNION ALL SELECT id, 'operations'::public.staff_department, 'driver'::public.app_role, 'approved' FROM ids WHERE email = 'driver.person@example.com'
UNION ALL SELECT id, 'housekeeping'::public.staff_department, 'housekeeping'::public.app_role, 'approved' FROM ids WHERE email = 'house.person@example.com'
UNION ALL SELECT id, 'administration'::public.staff_department, 'admin'::public.app_role, 'approved' FROM ids WHERE email = 'admin.person@example.com'
UNION ALL SELECT id, 'administration'::public.staff_department, 'super_admin'::public.app_role, 'approved' FROM ids WHERE email = 'zimdav02@gmail.com';

INSERT INTO public.employee_profiles (user_id, department, requested_role, employment_status, application_note)
SELECT id, 'support'::public.staff_department, 'support'::public.app_role, 'pending', 'Waiting' FROM ids WHERE email = 'pending.person@example.com';

INSERT INTO public.bookings (user_id, title, status, total_amount)
SELECT id, 'Own stay', 'pending', 0 FROM ids WHERE email = 'customer@example.com';

INSERT INTO public.bookings (user_id, title, status, total_amount)
SELECT id, 'Other stay', 'approved', 100 FROM ids WHERE email = 'finance.person@example.com';

INSERT INTO public.booking_services (booking_id, kind, label, amount)
SELECT b.id, 'apartment', 'Stay', 0
FROM public.bookings b
JOIN ids ON ids.id = b.user_id AND ids.email = 'customer@example.com';

INSERT INTO public.airport_transfers (booking_id, user_id, flight_number, stage)
SELECT b.id, b.user_id, 'BA100', 'flight_scheduled'
FROM public.bookings b
JOIN ids ON ids.id = b.user_id AND ids.email = 'customer@example.com';

INSERT INTO public.airport_transfers (booking_id, user_id, flight_number, stage)
SELECT b.id, b.user_id, 'BA200', 'flight_scheduled'
FROM public.bookings b
JOIN ids ON ids.id = b.user_id AND ids.email = 'finance.person@example.com';

INSERT INTO public.work_assignments (booking_id, transfer_id, assignee_id, kind, created_by)
SELECT t.booking_id, t.id, driver.id, 'driver', ops.id
FROM public.airport_transfers t
JOIN ids customer_ids ON customer_ids.email = 'customer@example.com'
JOIN ids driver ON driver.email = 'driver.person@example.com'
JOIN ids ops ON ops.email = 'operations.person@example.com'
WHERE t.user_id = customer_ids.id;

INSERT INTO public.work_assignments (booking_id, booking_service_id, assignee_id, kind, created_by)
SELECT s.booking_id, s.id, house.id, 'housekeeping', ops.id
FROM public.booking_services s
JOIN public.bookings b ON b.id = s.booking_id
JOIN ids customer_ids ON customer_ids.id = b.user_id AND customer_ids.email = 'customer@example.com'
JOIN ids house ON house.email = 'house.person@example.com'
JOIN ids ops ON ops.email = 'operations.person@example.com';

INSERT INTO public.payments (user_id, booking_id, amount, status)
SELECT b.user_id, b.id, 25, 'pending'
FROM public.bookings b
JOIN ids ON ids.id = b.user_id AND ids.email = 'customer@example.com';

INSERT INTO public.conversations (user_id, subject)
SELECT id, 'Help' FROM ids WHERE email = 'customer@example.com';

INSERT INTO public.messages (conversation_id, sender_id, body)
SELECT c.id, c.user_id, 'Hello'
FROM public.conversations c
JOIN ids ON ids.id = c.user_id AND ids.email = 'customer@example.com';

CREATE OR REPLACE FUNCTION public._expect_fail(sql TEXT, hint TEXT)
RETURNS void
LANGUAGE plpgsql
AS $$
BEGIN
  EXECUTE sql;
  RAISE EXCEPTION 'Expected denial (%), but the statement succeeded', hint;
EXCEPTION WHEN OTHERS THEN
  IF SQLERRM ILIKE '%' || hint || '%' OR SQLERRM ILIKE '%row-level security%' OR SQLERRM ILIKE '%permission denied%' THEN
    RETURN;
  END IF;
  RAISE;
END;
$$;

DO $$
DECLARE
  customer_id UUID;
  finance_id UUID;
  support_id UUID;
  operations_id UUID;
  manager_id UUID;
  driver_id UUID;
  house_id UUID;
  admin_id UUID;
  pending_id UUID;
  super_id UUID;
  own_booking UUID;
  other_booking UUID;
  own_transfer UUID;
  other_transfer UUID;
  own_payment UUID;
  own_message UUID;
  staff_message UUID;
  assignment_id UUID;
  seen INT;
  staff_def TEXT;
BEGIN
  SELECT id INTO customer_id FROM auth.users WHERE email = 'customer@example.com';
  SELECT id INTO finance_id FROM auth.users WHERE email = 'finance.person@example.com';
  SELECT id INTO support_id FROM auth.users WHERE email = 'support.person@example.com';
  SELECT id INTO operations_id FROM auth.users WHERE email = 'operations.person@example.com';
  SELECT id INTO manager_id FROM auth.users WHERE email = 'manager.ops@example.com';
  SELECT id INTO driver_id FROM auth.users WHERE email = 'driver.person@example.com';
  SELECT id INTO house_id FROM auth.users WHERE email = 'house.person@example.com';
  SELECT id INTO admin_id FROM auth.users WHERE email = 'admin.person@example.com';
  SELECT id INTO pending_id FROM auth.users WHERE email = 'pending.person@example.com';
  SELECT id INTO super_id FROM auth.users WHERE email = 'zimdav02@gmail.com';
  SELECT id INTO own_booking FROM public.bookings WHERE user_id = customer_id;
  SELECT id INTO other_booking FROM public.bookings WHERE user_id = finance_id;
  SELECT id INTO own_transfer FROM public.airport_transfers WHERE flight_number = 'BA100';
  SELECT id INTO other_transfer FROM public.airport_transfers WHERE flight_number = 'BA200';
  SELECT id INTO own_payment FROM public.payments WHERE user_id = customer_id;
  SELECT id INTO own_message FROM public.messages WHERE sender_id = customer_id;
  SELECT id INTO assignment_id FROM public.work_assignments WHERE assignee_id = house_id;

  SELECT pg_get_functiondef('public.is_staff(uuid)'::regprocedure) INTO staff_def;
  IF staff_def NOT LIKE '%super_admin%'
     OR staff_def NOT LIKE '%admin%'
     OR staff_def NOT LIKE '%manager%'
     OR staff_def NOT LIKE '%support%'
     OR staff_def NOT LIKE '%finance%'
     OR staff_def NOT LIKE '%operations%' THEN
    RAISE EXCEPTION 'is_staff() no longer lists the original six staff roles';
  END IF;
  IF staff_def LIKE '%''driver''%' OR staff_def LIKE '%''housekeeping''%' THEN
    RAISE EXCEPTION 'is_staff() must stay unchanged and exclude driver and housekeeping';
  END IF;

  PERFORM set_config('request.jwt.claim.sub', customer_id::text, true);
  EXECUTE 'SET LOCAL ROLE authenticated';
  PERFORM public._expect_fail(
    format('INSERT INTO public.payments (user_id, amount, status) VALUES (%L, 50, ''approved'')', customer_id),
    'pending'
  );
  PERFORM public._expect_fail(
    format('UPDATE public.payments SET status = ''approved'' WHERE id = %L', own_payment),
    'proof'
  );
  PERFORM public._expect_fail(
    format('UPDATE public.payments SET amount = 999 WHERE id = %L', own_payment),
    'proof'
  );
  UPDATE public.payments SET proof_path = 'proofs/mine.pdf', reference = 'POP-1' WHERE id = own_payment;
  INSERT INTO public.bookings (user_id, title, status, stage, total_amount)
  VALUES (customer_id, 'Forced pending', 'approved', 'approved', 500);
  IF NOT EXISTS (
    SELECT 1 FROM public.bookings
    WHERE user_id = customer_id AND title = 'Forced pending' AND status = 'pending' AND stage = 'submitted'
  ) THEN
    RAISE EXCEPTION 'A customer insert was able to choose an approved booking status';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM public.payments WHERE id = own_payment AND proof_path = 'proofs/mine.pdf' AND status = 'pending') THEN
    RAISE EXCEPTION 'Customer could not save a pending payment proof';
  END IF;
  PERFORM public._expect_fail(
    format('INSERT INTO public.audit_logs (actor_id, action) VALUES (%L, ''forged'')', customer_id),
    'permission denied'
  );
  PERFORM public._expect_fail(
    format('SELECT public.record_staff_action(''booking.note'', ''bookings'', %L, ''{}''::jsonb)', own_booking),
    'audit'
  );
  PERFORM public._expect_fail(
    format('SELECT public.review_employee_application(%L, ''approved'', ''support'', ''support'')', pending_id),
    'administrator'
  );
  SELECT count(*) INTO seen FROM public.bookings WHERE id = other_booking;
  IF seen <> 0 THEN
    RAISE EXCEPTION 'Customer can read another customer booking';
  END IF;
  SELECT count(*) INTO seen FROM public.user_roles WHERE user_id = customer_id AND role = 'customer';
  IF seen <> 1 THEN
    RAISE EXCEPTION 'Customer cannot read their own role';
  END IF;

  PERFORM set_config('request.jwt.claim.sub', finance_id::text, true);
  UPDATE public.payments SET status = 'approved', reviewed_by = finance_id, reviewed_at = now() WHERE id = own_payment;
  IF NOT EXISTS (SELECT 1 FROM public.payments WHERE id = own_payment AND status = 'approved') THEN
    RAISE EXCEPTION 'Finance could not verify a payment';
  END IF;
  PERFORM public._expect_fail(
    format('DELETE FROM public.bookings WHERE id = %L', other_booking),
    'row-level security'
  );
  SELECT count(*) INTO seen FROM public.bookings WHERE user_id = customer_id;
  IF seen < 1 THEN
    RAISE EXCEPTION 'Finance with a customer role lost booking visibility';
  END IF;

  PERFORM set_config('request.jwt.claim.sub', support_id::text, true);
  PERFORM public._expect_fail(
    format('UPDATE public.payments SET status = ''rejected'' WHERE id = %L', own_payment),
    'row-level security'
  );
  PERFORM public._expect_fail(
    format('UPDATE public.bookings SET status = ''approved'' WHERE id = %L', own_booking),
    'row-level security'
  );
  INSERT INTO public.booking_notes (booking_id, author_id, body)
  VALUES (own_booking, support_id, 'Called the guest');
  INSERT INTO public.messages (conversation_id, sender_id, body)
  SELECT conversation_id, support_id, 'We can help'
  FROM public.messages WHERE id = own_message;
  SELECT id INTO staff_message FROM public.messages WHERE sender_id = support_id;
  PERFORM public._expect_fail(
    format('UPDATE public.messages SET body = ''changed'' WHERE id = %L', own_message),
    'read'
  );

  PERFORM set_config('request.jwt.claim.sub', operations_id::text, true);
  UPDATE public.bookings SET status = 'approved', stage = 'approved' WHERE id = own_booking;
  IF NOT EXISTS (SELECT 1 FROM public.bookings WHERE id = own_booking AND status = 'approved') THEN
    RAISE EXCEPTION 'Operations could not manage a booking';
  END IF;
  PERFORM public._expect_fail(
    format('UPDATE public.payments SET status = ''rejected'' WHERE id = %L', own_payment),
    'row-level security'
  );

  PERFORM set_config('request.jwt.claim.sub', driver_id::text, true);
  SELECT count(*) INTO seen FROM public.airport_transfers WHERE id = own_transfer;
  IF seen <> 1 THEN
    RAISE EXCEPTION 'Driver cannot see the assigned transfer';
  END IF;
  SELECT count(*) INTO seen FROM public.airport_transfers WHERE id = other_transfer;
  IF seen <> 0 THEN
    RAISE EXCEPTION 'Driver can see a transfer that is not assigned';
  END IF;
  UPDATE public.airport_transfers SET stage = 'picked_up' WHERE id = own_transfer;
  PERFORM public._expect_fail(
    format('UPDATE public.airport_transfers SET driver_name = ''Someone else'' WHERE id = %L', own_transfer),
    'stage'
  );
  SELECT count(*) INTO seen FROM public.payments;
  IF seen <> 0 THEN
    RAISE EXCEPTION 'Driver can read payments';
  END IF;

  PERFORM set_config('request.jwt.claim.sub', house_id::text, true);
  SELECT count(*) INTO seen FROM public.bookings WHERE id = own_booking;
  IF seen <> 1 THEN
    RAISE EXCEPTION 'Housekeeping cannot see the assigned stay';
  END IF;
  SELECT count(*) INTO seen FROM public.bookings WHERE id = other_booking;
  IF seen <> 0 THEN
    RAISE EXCEPTION 'Housekeeping can see an unassigned stay';
  END IF;
  UPDATE public.work_assignments SET readiness = 'ready' WHERE id = assignment_id;
  PERFORM public._expect_fail(
    format('UPDATE public.bookings SET status = ''completed'' WHERE id = %L', own_booking),
    'row-level security'
  );

  PERFORM set_config('request.jwt.claim.sub', manager_id::text, true);
  UPDATE public.employee_profiles SET staff_note = 'On shift' WHERE user_id = driver_id;
  PERFORM public._expect_fail(
    format('UPDATE public.employee_profiles SET staff_note = ''No'' WHERE user_id = %L', finance_id),
    'row-level security'
  );
  PERFORM public._expect_fail(
    format('SELECT public.review_employee_application(%L, ''approved'', ''finance'', ''finance'')', pending_id),
    'administrator'
  );
  PERFORM public._expect_fail(
    format('SELECT public.assign_work(''housekeeping'', %L, NULL, NULL, (SELECT id FROM public.booking_services LIMIT 1))', house_id),
    'department'
  );

  PERFORM set_config('request.jwt.claim.sub', pending_id::text, true);
  SELECT count(*) INTO seen FROM public.bookings WHERE user_id <> pending_id;
  IF seen <> 0 THEN
    RAISE EXCEPTION 'Pending employee can read staff booking data';
  END IF;
  PERFORM public._expect_fail(
    format('SELECT public.record_staff_action(''booking.update'', ''bookings'', %L, ''{}''::jsonb)', own_booking),
    'audit'
  );

  PERFORM set_config('request.jwt.claim.sub', admin_id::text, true);
  PERFORM public._expect_fail(
    format('SELECT public.review_employee_application(%L, ''approved'', ''administration'', ''super_admin'')', pending_id),
    'super_admin'
  );
  PERFORM public.review_employee_application(pending_id, 'approved', 'support', 'support');
  IF NOT EXISTS (
    SELECT 1 FROM public.user_roles WHERE user_id = pending_id AND role = 'support'
  ) THEN
    RAISE EXCEPTION 'Administrator approval did not assign the support role';
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM public.user_roles WHERE user_id = pending_id AND role = 'customer'
  ) THEN
    RAISE EXCEPTION 'Approval removed the customer role';
  END IF;

  PERFORM set_config('request.jwt.claim.sub', super_id::text, true);
  PERFORM public._expect_fail(
    format('DELETE FROM public.user_roles WHERE user_id = %L AND role = ''super_admin''', super_id),
    'own permissions'
  );
  EXECUTE 'RESET ROLE';
  PERFORM set_config('request.jwt.claim.sub', admin_id::text, true);
  PERFORM public._expect_fail(
    format('DELETE FROM public.user_roles WHERE user_id = %L AND role = ''super_admin''', super_id),
    'permanent'
  );
  PERFORM public._expect_fail(
    format('SELECT public.review_employee_application(%L, ''suspended'', ''administration'', ''super_admin'')', super_id),
    'cannot'
  );

  RESET ROLE;
  RAISE NOTICE 'Role access checks passed';
END $$;
