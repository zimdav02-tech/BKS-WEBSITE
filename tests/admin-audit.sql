\set ON_ERROR_STOP on

INSERT INTO auth.users (email, raw_user_meta_data) VALUES
  ('audit.customer@example.com', '{"full_name":"Audit Customer"}'),
  ('audit.admin@example.com', '{"full_name":"Audit Admin"}'),
  ('audit.finance@example.com', '{"full_name":"Audit Finance"}'),
  ('audit.support@example.com', '{"full_name":"Audit Support"}'),
  ('audit.manager@example.com', '{"full_name":"Audit Manager"}'),
  ('audit.ops@example.com', '{"full_name":"Audit Operations"}');

CREATE TEMP TABLE people AS
SELECT email, id FROM auth.users WHERE email LIKE 'audit.%@example.com';

INSERT INTO public.user_roles (user_id, role)
SELECT id, 'admin'::public.app_role FROM people WHERE email = 'audit.admin@example.com'
UNION ALL SELECT id, 'finance'::public.app_role FROM people WHERE email = 'audit.finance@example.com'
UNION ALL SELECT id, 'support'::public.app_role FROM people WHERE email = 'audit.support@example.com'
UNION ALL SELECT id, 'manager'::public.app_role FROM people WHERE email = 'audit.manager@example.com'
UNION ALL SELECT id, 'operations'::public.app_role FROM people WHERE email = 'audit.ops@example.com';

INSERT INTO public.employee_profiles (user_id, department, requested_role, employment_status)
SELECT id, 'administration'::public.staff_department, 'admin'::public.app_role, 'approved' FROM people WHERE email = 'audit.admin@example.com'
UNION ALL SELECT id, 'finance'::public.staff_department, 'finance'::public.app_role, 'approved' FROM people WHERE email = 'audit.finance@example.com'
UNION ALL SELECT id, 'support'::public.staff_department, 'support'::public.app_role, 'approved' FROM people WHERE email = 'audit.support@example.com'
UNION ALL SELECT id, 'operations'::public.staff_department, 'manager'::public.app_role, 'approved' FROM people WHERE email = 'audit.manager@example.com'
UNION ALL SELECT id, 'operations'::public.staff_department, 'operations'::public.app_role, 'approved' FROM people WHERE email = 'audit.ops@example.com';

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
  admin uuid;
  finance uuid;
  support uuid;
  manager uuid;
  booking_id uuid;
  transfer_id uuid;
  order_id uuid;
  payment_id uuid;
  ticket uuid;
  note_id uuid;
  payload jsonb;
  notice uuid;
  removed uuid;
BEGIN
  SELECT id INTO customer FROM people WHERE email = 'audit.customer@example.com';
  SELECT id INTO admin FROM people WHERE email = 'audit.admin@example.com';
  SELECT id INTO finance FROM people WHERE email = 'audit.finance@example.com';
  SELECT id INTO support FROM people WHERE email = 'audit.support@example.com';
  SELECT id INTO manager FROM people WHERE email = 'audit.manager@example.com';

  INSERT INTO public.bookings (user_id, title, status)
  VALUES (customer, 'Audit stay', 'pending')
  RETURNING id INTO booking_id;
  IF NOT EXISTS (
    SELECT 1 FROM public.audit_logs
    WHERE entity_type = 'bookings' AND entity_id = booking_id::text AND action = 'bookings.created'
  ) THEN
    RAISE EXCEPTION 'Creating a booking did not write an audit event';
  END IF;
  UPDATE public.bookings SET status = 'approved' WHERE id = booking_id;
  IF NOT EXISTS (
    SELECT 1 FROM public.audit_logs
    WHERE entity_id = booking_id::text
      AND action = 'bookings.status_changed'
      AND details->'before'->>'status' = 'pending'
      AND details->'after'->>'status' = 'approved'
  ) THEN
    RAISE EXCEPTION 'The booking update did not keep the previous and new status';
  END IF;
  INSERT INTO public.bookings (user_id, title, status)
  VALUES (customer, 'Audit delete', 'cancelled')
  RETURNING id INTO removed;
  DELETE FROM public.bookings WHERE id = removed;
  IF NOT EXISTS (
    SELECT 1 FROM public.audit_logs
    WHERE entity_id = removed::text AND action = 'bookings.deleted'
      AND details->'before'->>'title' = 'Audit delete'
  ) THEN
    RAISE EXCEPTION 'Deleting a booking did not write an audit event';
  END IF;

  INSERT INTO public.airport_transfers (booking_id, user_id, airport, ops_status)
  VALUES (booking_id, customer, 'Lusaka', 'pending')
  RETURNING id INTO transfer_id;
  UPDATE public.airport_transfers SET ops_status = 'confirmed' WHERE id = transfer_id;
  IF NOT EXISTS (
    SELECT 1 FROM public.audit_logs
    WHERE entity_id = transfer_id::text AND action = 'airport_transfers.status_changed'
  ) THEN
    RAISE EXCEPTION 'The transfer status change was not recorded';
  END IF;

  INSERT INTO public.cargo_orders (
    user_id, description, category, packages, collection_address, delivery_address
  ) VALUES (
    customer, 'Files', 'parcel', 1, 'Lusaka', 'Kitwe'
  ) RETURNING id INTO order_id;
  IF NOT EXISTS (
    SELECT 1 FROM public.audit_logs
    WHERE entity_id = order_id::text AND action = 'cargo_orders.created'
  ) THEN
    RAISE EXCEPTION 'The cargo order was not recorded';
  END IF;

  UPDATE public.profiles SET phone = '260111' WHERE id = customer;
  IF NOT EXISTS (
    SELECT 1 FROM public.audit_logs
    WHERE entity_id = customer::text AND action = 'profiles.updated'
  ) THEN
    RAISE EXCEPTION 'The customer profile change was not recorded';
  END IF;
  UPDATE public.profiles SET status = 'suspended' WHERE id = customer;
  IF NOT EXISTS (
    SELECT 1 FROM public.audit_logs
    WHERE entity_id = customer::text AND action = 'profiles.suspended'
      AND details->'after'->>'status' = 'suspended'
  ) THEN
    RAISE EXCEPTION 'The customer suspension was not recorded';
  END IF;
  UPDATE public.employee_profiles
  SET department = 'finance'::public.staff_department
  WHERE user_id = (SELECT id FROM people WHERE email = 'audit.ops@example.com');
  IF NOT EXISTS (
    SELECT 1 FROM public.audit_logs
    WHERE action = 'employee.department_changed'
      AND details->'before'->>'department' = 'operations'
      AND details->'after'->>'department' = 'finance'
  ) THEN
    RAISE EXCEPTION 'The department change did not keep the previous and new department';
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM public.audit_logs
    WHERE entity_type = 'user_roles' AND entity_id = admin::text AND action = 'user_roles.granted'
      AND details->>'role' = 'admin'
  ) THEN
    RAISE EXCEPTION 'The administrator role grant was not recorded';
  END IF;

  INSERT INTO public.payments (user_id, booking_id, amount, currency, status, reference)
  VALUES (customer, booking_id, 80, 'ZMW', 'pending', 'AUDITPAY')
  RETURNING id INTO payment_id;
  IF EXISTS (
    SELECT 1 FROM public.audit_logs
    WHERE entity_id = payment_id::text AND action ILIKE '%approved%'
  ) THEN
    RAISE EXCEPTION 'A pending payment was audited as approved';
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM public.audit_logs
    WHERE entity_id = payment_id::text AND action = 'payments.created'
  ) THEN
    RAISE EXCEPTION 'The payment submission was not recorded';
  END IF;
  UPDATE public.payments SET status = 'approved' WHERE id = payment_id;
  IF NOT EXISTS (
    SELECT 1 FROM public.audit_logs
    WHERE entity_id = payment_id::text
      AND action = 'payments.status_changed'
      AND details->'after'->>'status' = 'approved'
  ) THEN
    RAISE EXCEPTION 'The approved payment was not recorded';
  END IF;
  IF EXISTS (
    SELECT 1 FROM public.audit_logs
    WHERE entity_id = payment_id::text AND details::text LIKE '%proof_path%' AND details::text LIKE '%secret-file%'
  ) THEN
    RAISE EXCEPTION 'A payment credential was stored';
  END IF;

  INSERT INTO public.conversations (user_id, subject) VALUES (customer, 'Audit ticket') RETURNING id INTO ticket;
  PERFORM set_config('request.jwt.claim.sub', support::text, true);
  INSERT INTO public.messages (conversation_id, sender_id, body, is_internal)
  VALUES (ticket, support, 'Keep this note private', true)
  RETURNING id INTO note_id;
  PERFORM set_config('request.jwt.claim.sub', '', true);
  IF NOT EXISTS (
    SELECT 1 FROM public.audit_logs
    WHERE entity_id = note_id::text AND action = 'messages.internal_note'
  ) THEN
    RAISE EXCEPTION 'The internal note was not recorded';
  END IF;
  IF EXISTS (
    SELECT 1 FROM public.audit_logs
    WHERE entity_id = note_id::text AND details::text ILIKE '%private%'
  ) THEN
    RAISE EXCEPTION 'The internal note body was copied into the audit log';
  END IF;

  PERFORM set_config('request.jwt.claim.sub', admin::text, true);
  PERFORM public.record_report_export('executive', 'csv', NULL, NULL, NULL, NULL, NULL);
  IF NOT EXISTS (
    SELECT 1 FROM public.audit_logs WHERE action = 'report.export' AND entity_type = 'reports'
  ) THEN
    RAISE EXCEPTION 'The report export was not recorded';
  END IF;
  notice := public.publish_announcement(
    'Audit notice',
    'The operations desk opens at 08:00.',
    'normal',
    'operations'::public.staff_department,
    NULL::public.app_role[],
    false,
    NULL::timestamptz
  );
  IF NOT EXISTS (
    SELECT 1 FROM public.audit_logs WHERE action = 'announcement.published' AND entity_id = notice::text
  ) THEN
    RAISE EXCEPTION 'The announcement was not recorded';
  END IF;

  EXECUTE 'SET LOCAL ROLE authenticated';
  PERFORM set_config('request.jwt.claim.sub', finance::text, true);
  payload := public.search_audit_logs(NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, false, NULL, 'desc', 100, 0);
  IF EXISTS (
    SELECT 1 FROM jsonb_array_elements(payload->'rows') row
    WHERE row->>'entityType' = 'employee_profiles'
  ) THEN
    RAISE EXCEPTION 'Finance could read an employee audit event';
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM jsonb_array_elements(payload->'rows') row
    WHERE row->>'entityType' = 'payments'
  ) THEN
    RAISE EXCEPTION 'Finance could not read the payment audit event';
  END IF;
  PERFORM public._expect_fail(
    'SELECT public.export_audit_logs(''csv'')',
    'administrator'
  );

  PERFORM set_config('request.jwt.claim.sub', support::text, true);
  payload := public.search_audit_logs(NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, false, NULL, 'desc', 100, 0);
  IF EXISTS (
    SELECT 1 FROM jsonb_array_elements(payload->'rows') row
    WHERE row->>'entityType' IN ('payments', 'employee_profiles')
  ) THEN
    RAISE EXCEPTION 'Support could read a financial or employee audit event';
  END IF;

  PERFORM set_config('request.jwt.claim.sub', manager::text, true);
  PERFORM public._expect_fail(
    'SELECT public.search_audit_logs(NULL, NULL, NULL, NULL, ''finance'', NULL, NULL, NULL, NULL, false, NULL, ''desc'', 12, 0)',
    'own department'
  );

  PERFORM set_config('request.jwt.claim.sub', customer::text, true);
  PERFORM public._expect_fail(
    'SELECT public.search_audit_logs()',
    'cannot view'
  );
  PERFORM public._expect_fail(
    'INSERT INTO public.audit_logs (action, entity_type, entity_id) VALUES (''forged'', ''bookings'', ''x'')',
    'permission denied'
  );

  RESET ROLE;
  PERFORM public._expect_fail(
    'UPDATE public.audit_logs SET action = ''tampered'' WHERE entity_id = ''' || booking_id || '''',
    'immutable'
  );
  PERFORM public._expect_fail(
    'DELETE FROM public.audit_logs WHERE entity_id = ''' || booking_id || '''',
    'immutable'
  );

  PERFORM set_config('request.jwt.claim.sub', admin::text, true);
  payload := public.export_audit_logs('csv', NULL, NULL, NULL, NULL, NULL, NULL, 'bookings', NULL, NULL, false, NULL);
  IF jsonb_array_length(payload->'rows') < 1 THEN
    RAISE EXCEPTION 'The audit export returned no booking rows';
  END IF;
  IF (SELECT count(*) FROM public.audit_logs WHERE action = 'audit.export' AND entity_id = 'csv') <> 1 THEN
    RAISE EXCEPTION 'The audit export was not recorded once';
  END IF;
END $$;
