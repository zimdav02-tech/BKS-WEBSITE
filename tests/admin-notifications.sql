\set ON_ERROR_STOP on

INSERT INTO auth.users (email, raw_user_meta_data) VALUES
  ('note.customer@example.com', '{"full_name":"Note Customer"}'),
  ('note.finance@example.com', '{"full_name":"Note Finance"}'),
  ('note.ops@example.com', '{"full_name":"Note Operations"}'),
  ('note.manager@example.com', '{"full_name":"Ops Manager"}'),
  ('note.finance-manager@example.com', '{"full_name":"Finance Manager"}'),
  ('note.admin@example.com', '{"full_name":"Note Admin"}'),
  ('note.support@example.com', '{"full_name":"Note Support"}'),
  ('note.driver@example.com', '{"full_name":"Note Driver"}'),
  ('note.super@example.com', '{"full_name":"Note Super"}');

CREATE TEMP TABLE people AS
SELECT email, id FROM auth.users WHERE email LIKE 'note.%@example.com';

INSERT INTO public.user_roles (user_id, role)
SELECT id, 'finance'::public.app_role FROM people WHERE email = 'note.finance@example.com'
UNION ALL SELECT id, 'operations'::public.app_role FROM people WHERE email = 'note.ops@example.com'
UNION ALL SELECT id, 'manager'::public.app_role FROM people WHERE email = 'note.manager@example.com'
UNION ALL SELECT id, 'manager'::public.app_role FROM people WHERE email = 'note.finance-manager@example.com'
UNION ALL SELECT id, 'admin'::public.app_role FROM people WHERE email = 'note.admin@example.com'
UNION ALL SELECT id, 'support'::public.app_role FROM people WHERE email = 'note.support@example.com'
UNION ALL SELECT id, 'driver'::public.app_role FROM people WHERE email = 'note.driver@example.com'
UNION ALL SELECT id, 'super_admin'::public.app_role FROM people WHERE email = 'note.super@example.com';

INSERT INTO public.employee_profiles (user_id, department, requested_role, employment_status)
SELECT id, 'finance'::public.staff_department, 'finance'::public.app_role, 'approved' FROM people WHERE email = 'note.finance@example.com'
UNION ALL SELECT id, 'operations'::public.staff_department, 'operations'::public.app_role, 'approved' FROM people WHERE email = 'note.ops@example.com'
UNION ALL SELECT id, 'operations'::public.staff_department, 'manager'::public.app_role, 'approved' FROM people WHERE email = 'note.manager@example.com'
UNION ALL SELECT id, 'finance'::public.staff_department, 'manager'::public.app_role, 'approved' FROM people WHERE email = 'note.finance-manager@example.com'
UNION ALL SELECT id, 'administration'::public.staff_department, 'admin'::public.app_role, 'approved' FROM people WHERE email = 'note.admin@example.com'
UNION ALL SELECT id, 'support'::public.staff_department, 'support'::public.app_role, 'approved' FROM people WHERE email = 'note.support@example.com'
UNION ALL SELECT id, 'operations'::public.staff_department, 'driver'::public.app_role, 'approved' FROM people WHERE email = 'note.driver@example.com'
UNION ALL SELECT id, 'administration'::public.staff_department, 'super_admin'::public.app_role, 'approved' FROM people WHERE email = 'note.super@example.com';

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
  finance uuid;
  ops uuid;
  manager uuid;
  finance_manager uuid;
  admin uuid;
  support uuid;
  driver uuid;
  super_id uuid;
  booking_id uuid;
  transfer_id uuid;
  payment_id uuid;
  order_id uuid;
  shipment_id uuid;
  notice_id uuid;
  other_id uuid;
  announcement_id uuid;
BEGIN
  SELECT id INTO customer FROM people WHERE email = 'note.customer@example.com';
  SELECT id INTO finance FROM people WHERE email = 'note.finance@example.com';
  SELECT id INTO ops FROM people WHERE email = 'note.ops@example.com';
  SELECT id INTO manager FROM people WHERE email = 'note.manager@example.com';
  SELECT id INTO finance_manager FROM people WHERE email = 'note.finance-manager@example.com';
  SELECT id INTO admin FROM people WHERE email = 'note.admin@example.com';
  SELECT id INTO support FROM people WHERE email = 'note.support@example.com';
  SELECT id INTO driver FROM people WHERE email = 'note.driver@example.com';
  SELECT id INTO super_id FROM people WHERE email = 'note.super@example.com';

  EXECUTE 'SET LOCAL ROLE authenticated';
  PERFORM set_config('request.jwt.claim.sub', customer::text, true);
  PERFORM public._expect_fail(
    'INSERT INTO public.notifications (user_id, title) VALUES (''' || customer || ''', ''Forged'')',
    'permission denied'
  );
  PERFORM public._expect_fail(
    'SELECT public.publish_announcement(''Hello team'', ''This should not send'', ''normal'', NULL, NULL, true, NULL)',
    'cannot publish'
  );
  PERFORM public._expect_fail(
    'SELECT public.set_notification_preference(''payment'', false)',
    'cannot be turned off'
  );

  PERFORM set_config('request.jwt.claim.sub', support::text, true);
  PERFORM public._expect_fail(
    'SELECT public.publish_announcement(''Hello team'', ''Support cannot send this'', ''normal'', ''support'', NULL, false, NULL)',
    'cannot publish'
  );

  PERFORM set_config('request.jwt.claim.sub', ops::text, true);
  PERFORM public.set_notification_preference('cargo', false);

  PERFORM set_config('request.jwt.claim.sub', '', true);
  RESET ROLE;
  INSERT INTO public.bookings (user_id, title, status)
  VALUES (customer, 'City stay', 'pending')
  RETURNING id INTO booking_id;
  IF (SELECT count(*) FROM public.notifications WHERE user_id = customer AND title = 'New booking received') <> 1 THEN
    RAISE EXCEPTION 'The customer did not receive one booking notice';
  END IF;
  IF EXISTS (SELECT 1 FROM public.notifications WHERE user_id = finance AND category = 'booking' AND reference = (SELECT reference FROM public.bookings WHERE id = booking_id)) THEN
    RAISE EXCEPTION 'Finance was told about an operations booking';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM public.notifications WHERE user_id = ops AND title = 'New booking received') THEN
    RAISE EXCEPTION 'Operations was not told about a new booking';
  END IF;

  UPDATE public.bookings SET status = 'approved' WHERE id = booking_id;
  IF (SELECT count(*) FROM public.notifications WHERE user_id = customer AND title = 'Booking confirmed') <> 1 THEN
    RAISE EXCEPTION 'Booking confirmation was missing or duplicated';
  END IF;
  UPDATE public.bookings SET notes = 'same status' WHERE id = booking_id;
  IF (SELECT count(*) FROM public.notifications WHERE user_id = customer AND title = 'Booking confirmed') <> 1 THEN
    RAISE EXCEPTION 'A repeated booking update created a second confirmation';
  END IF;

  INSERT INTO public.payments (user_id, booking_id, amount, currency, status, reference)
  VALUES (customer, booking_id, 250, 'ZMW', 'pending', 'PAYREF')
  RETURNING id INTO payment_id;
  IF EXISTS (SELECT 1 FROM public.notifications WHERE title ILIKE '%approved%' AND reference = 'PAYREF') THEN
    RAISE EXCEPTION 'A pending payment was described as approved';
  END IF;
  IF EXISTS (SELECT 1 FROM public.notifications WHERE reference = 'PAYREF' AND description LIKE '%250%') THEN
    RAISE EXCEPTION 'A payment notice included the amount';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM public.notifications WHERE user_id = customer AND title = 'Payment submitted' AND reference = 'PAYREF') THEN
    RAISE EXCEPTION 'The customer was not told the payment was submitted';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM public.notifications WHERE user_id = finance AND title = 'Payment verification required') THEN
    RAISE EXCEPTION 'Finance was not asked to verify the payment';
  END IF;
  IF EXISTS (SELECT 1 FROM public.notifications WHERE user_id = ops AND category = 'payment') THEN
    RAISE EXCEPTION 'Operations received a payment notice';
  END IF;

  UPDATE public.payments SET status = 'approved' WHERE id = payment_id;
  IF NOT EXISTS (SELECT 1 FROM public.notifications WHERE user_id = customer AND title = 'Payment approved' AND reference = 'PAYREF') THEN
    RAISE EXCEPTION 'An approved payment did not notify the customer';
  END IF;
  IF EXISTS (SELECT 1 FROM public.notifications WHERE user_id = customer AND title = 'Payment approved' AND description LIKE '%250%') THEN
    RAISE EXCEPTION 'The approved notice included the amount';
  END IF;

  INSERT INTO public.airport_transfers (booking_id, user_id, airport, ops_status)
  VALUES (booking_id, customer, 'Lusaka', 'pending')
  RETURNING id INTO transfer_id;
  IF NOT EXISTS (SELECT 1 FROM public.notifications WHERE user_id = customer AND title = 'New airport transfer request') THEN
    RAISE EXCEPTION 'The customer was not told about the transfer request';
  END IF;
  UPDATE public.airport_transfers SET ops_status = 'confirmed' WHERE id = transfer_id;
  IF (SELECT count(*) FROM public.notifications WHERE user_id = ops AND title = 'Transfer confirmed') <> 1 THEN
    RAISE EXCEPTION 'Operations did not receive one transfer confirmation';
  END IF;

  INSERT INTO public.cargo_orders (
    user_id, description, category, packages, collection_address, delivery_address
  ) VALUES (
    customer, 'Documents', 'parcel', 1, 'Lusaka', 'Ndola'
  ) RETURNING id INTO order_id;
  IF EXISTS (SELECT 1 FROM public.notifications WHERE user_id = ops AND category = 'cargo') THEN
    RAISE EXCEPTION 'A muted operations officer still received a cargo notice';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM public.notifications WHERE user_id = customer AND title = 'New cargo order') THEN
    RAISE EXCEPTION 'The customer was not told about the cargo order';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM public.notifications WHERE user_id = manager AND title = 'New cargo order') THEN
    RAISE EXCEPTION 'The operations manager was not told about the cargo order';
  END IF;

  UPDATE public.cargo_orders SET status = 'confirmed' WHERE id = order_id;
  INSERT INTO public.cargo_shipments (cargo_order_id) VALUES (order_id) RETURNING id INTO shipment_id;
  IF NOT EXISTS (SELECT 1 FROM public.notifications WHERE user_id = customer AND title = 'Collection scheduled') THEN
    RAISE EXCEPTION 'Collection was not scheduled in the customer inbox';
  END IF;
  UPDATE public.cargo_shipments SET driver_id = driver WHERE id = shipment_id;
  IF NOT EXISTS (SELECT 1 FROM public.notifications WHERE user_id = driver AND title = 'Cargo delivery assigned') THEN
    RAISE EXCEPTION 'The assigned driver was not notified';
  END IF;
  IF EXISTS (SELECT 1 FROM public.notifications WHERE user_id = finance AND title = 'Cargo delivery assigned') THEN
    RAISE EXCEPTION 'Finance received a driver assignment';
  END IF;

  EXECUTE 'SET LOCAL ROLE authenticated';
  PERFORM set_config('request.jwt.claim.sub', manager::text, true);
  PERFORM public._expect_fail(
    'SELECT public.publish_announcement(''Ops note'', ''For operations only'', ''normal'', ''finance'', NULL, false, NULL)',
    'own department'
  );
  PERFORM public._expect_fail(
    'SELECT public.publish_announcement(''Ops note'', ''For everyone'', ''normal'', NULL, NULL, true, NULL)',
    'every employee'
  );
  PERFORM public._expect_fail(
    'SELECT public.publish_announcement(''Ops note'', ''For administrators'', ''high'', ''operations'', ARRAY[''admin'']::public.app_role[], false, NULL)',
    'administrators'
  );
  announcement_id := public.publish_announcement(
    'Ops note',
    'Standup moves to 09:00.',
    'normal',
    'operations'::public.staff_department,
    NULL::public.app_role[],
    false,
    NULL::timestamptz
  );
  RESET ROLE;
  IF NOT EXISTS (SELECT 1 FROM public.notifications WHERE user_id = ops AND kind = 'announcement' AND event_key = 'announcement:' || announcement_id::text) THEN
    RAISE EXCEPTION 'The operations team did not receive the announcement';
  END IF;
  IF EXISTS (SELECT 1 FROM public.notifications WHERE user_id = finance_manager AND event_key = 'announcement:' || announcement_id::text) THEN
    RAISE EXCEPTION 'A finance manager received an operations announcement';
  END IF;
  IF EXISTS (SELECT 1 FROM public.notifications WHERE user_id = super_id AND event_key = 'announcement:' || announcement_id::text) THEN
    RAISE EXCEPTION 'A manager announcement reached a super administrator';
  END IF;
  IF (SELECT count(*) FROM public.audit_logs WHERE action = 'announcement.published' AND entity_id = announcement_id::text) <> 1 THEN
    RAISE EXCEPTION 'Publishing an announcement did not write an audit record';
  END IF;

  SELECT id INTO notice_id FROM public.notifications WHERE user_id = customer AND title = 'Payment approved';
  SELECT id INTO other_id FROM public.notifications WHERE user_id = finance AND title = 'Payment approved';
  EXECUTE 'SET LOCAL ROLE authenticated';
  PERFORM set_config('request.jwt.claim.sub', customer::text, true);
  IF (SELECT count(*) FROM public.notifications WHERE id = other_id) <> 0 THEN
    RAISE EXCEPTION 'A customer could read another person''s notification';
  END IF;
  UPDATE public.notifications SET is_read = true WHERE id = other_id;
  PERFORM public._expect_fail(
    'UPDATE public.notifications SET title = ''Changed'' WHERE id = ''' || notice_id || '''',
    'mark your own'
  );
  UPDATE public.notifications SET is_read = true WHERE id = notice_id;
  RESET ROLE;
  IF (SELECT is_read FROM public.notifications WHERE id = other_id) THEN
    RAISE EXCEPTION 'A customer changed another person''s notification';
  END IF;
  IF NOT (SELECT is_read FROM public.notifications WHERE id = notice_id) THEN
    RAISE EXCEPTION 'The owner could not mark their own notification as read';
  END IF;

  EXECUTE 'SET LOCAL ROLE authenticated';
  PERFORM set_config('request.jwt.claim.sub', admin::text, true);
  IF (SELECT count(*) FROM public.notifications WHERE user_id = customer AND id = notice_id) <> 0 THEN
    RAISE EXCEPTION 'An administrator could read a private notification';
  END IF;
  RESET ROLE;
END $$;
