\set ON_ERROR_STOP on

INSERT INTO auth.users (email, raw_user_meta_data) VALUES
  ('emp.customer@example.com', '{"full_name":"Ordinary Customer"}'),
  ('emp.pending@example.com', '{"full_name":"Pending Applicant"}'),
  ('emp.admin@example.com', '{"full_name":"Admin Person"}'),
  ('emp.super@example.com', '{"full_name":"Super Person"}'),
  ('emp.manager@example.com', '{"full_name":"Ops Manager"}'),
  ('emp.finance@example.com', '{"full_name":"Finance Person"}');

CREATE TEMP TABLE people AS
SELECT email, id FROM auth.users WHERE email LIKE 'emp.%@example.com';

INSERT INTO public.user_roles (user_id, role)
SELECT id, 'admin'::public.app_role FROM people WHERE email = 'emp.admin@example.com'
UNION ALL SELECT id, 'super_admin'::public.app_role FROM people WHERE email = 'emp.super@example.com'
UNION ALL SELECT id, 'manager'::public.app_role FROM people WHERE email = 'emp.manager@example.com'
UNION ALL SELECT id, 'finance'::public.app_role FROM people WHERE email = 'emp.finance@example.com';

INSERT INTO public.employee_profiles (user_id, department, requested_role, employment_status)
SELECT id, 'administration'::public.staff_department, 'admin'::public.app_role, 'approved' FROM people WHERE email = 'emp.admin@example.com'
UNION ALL SELECT id, 'administration'::public.staff_department, 'super_admin'::public.app_role, 'approved' FROM people WHERE email = 'emp.super@example.com'
UNION ALL SELECT id, 'operations'::public.staff_department, 'manager'::public.app_role, 'approved' FROM people WHERE email = 'emp.manager@example.com'
UNION ALL SELECT id, 'finance'::public.staff_department, 'finance'::public.app_role, 'approved' FROM people WHERE email = 'emp.finance@example.com';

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
  pending uuid;
  admin uuid;
  super_id uuid;
  manager uuid;
  finance uuid;
  refs integer;
BEGIN
  SELECT id INTO customer FROM people WHERE email = 'emp.customer@example.com';
  SELECT id INTO pending FROM people WHERE email = 'emp.pending@example.com';
  SELECT id INTO admin FROM people WHERE email = 'emp.admin@example.com';
  SELECT id INTO super_id FROM people WHERE email = 'emp.super@example.com';
  SELECT id INTO manager FROM people WHERE email = 'emp.manager@example.com';
  SELECT id INTO finance FROM people WHERE email = 'emp.finance@example.com';

  IF (SELECT count(*) FROM public.employee_profiles WHERE user_id = customer) <> 0 THEN
    RAISE EXCEPTION 'An ordinary customer was stored as an employee';
  END IF;
  IF (SELECT count(DISTINCT user_id) FROM public.employee_profiles) <> (SELECT count(*) FROM public.employee_profiles) THEN
    RAISE EXCEPTION 'An employee was counted more than once';
  END IF;

  EXECUTE 'SET LOCAL ROLE authenticated';
  PERFORM set_config('request.jwt.claim.sub', pending::text, true);
  PERFORM public.submit_employee_application('support', 'support', 'I can help customers');
  IF (SELECT employee_ref FROM public.employee_profiles WHERE user_id = pending) IS NULL THEN
    RAISE EXCEPTION 'A new employee did not receive a reference';
  END IF;
  IF (SELECT employment_status FROM public.employee_profiles WHERE user_id = pending) <> 'pending' THEN
    RAISE EXCEPTION 'A new application was not left pending';
  END IF;
  IF EXISTS (
    SELECT 1 FROM public.user_roles WHERE user_id = pending AND role <> 'customer'
  ) THEN
    RAISE EXCEPTION 'A pending application granted a staff role';
  END IF;
  IF (SELECT count(*) FROM public.employee_profiles) <> 1 THEN
    RAISE EXCEPTION 'A pending applicant can read other employee records';
  END IF;
  PERFORM public._expect_fail(
    format('SELECT public.manage_employee_account(%L, ''approved'', ''support'', ''support'', '''')', pending),
    'administrator'
  );

  PERFORM set_config('request.jwt.claim.sub', manager::text, true);
  PERFORM public._expect_fail(
    format('SELECT public.manage_employee_account(%L, ''approved'', ''support'', ''support'', '''')', pending),
    'administrator'
  );
  PERFORM public._expect_fail(
    format('SELECT public.update_department_summary(''operations'', ''Changed'')'),
    'administrator'
  );

  PERFORM set_config('request.jwt.claim.sub', admin::text, true);
  PERFORM public._expect_fail(
    format('SELECT public.manage_employee_account(%L, ''approved'', ''administration'', ''super_admin'', '''')', pending),
    'super_admin'
  );
  PERFORM public._expect_fail(
    format('SELECT public.manage_employee_account(%L, ''approved'', ''administration'', ''admin'', '''')', pending),
    'Super Administrator'
  );
  PERFORM public._expect_fail(
    format('SELECT public.manage_employee_account(%L, ''suspended'', ''administration'', ''super_admin'', ''no'')', super_id),
    'cannot be changed'
  );
  PERFORM public._expect_fail(
    format('SELECT public.manage_employee_account(%L, ''rejected'', ''support'', ''support'', '''')', pending),
    'reason'
  );
  PERFORM public._expect_fail(
    format('SELECT public.manage_employee_account(%L, ''approved'', ''support'', ''support'', '''')', admin),
    'own role'
  );
  PERFORM public.manage_employee_account(pending, 'approved', 'support', 'support', 'Suitable');
  IF (SELECT count(*) FROM public.user_roles WHERE user_id = pending AND role = 'support') <> 1 THEN
    RAISE EXCEPTION 'Approval did not assign the support role';
  END IF;
  IF (SELECT count(*) FROM public.user_roles WHERE user_id = pending AND role = 'customer') <> 1 THEN
    RAISE EXCEPTION 'Approval removed the customer role';
  END IF;
  IF (SELECT count(*) FROM public.employee_profiles WHERE user_id = pending) <> 1 THEN
    RAISE EXCEPTION 'Approval created a second employee record';
  END IF;
  IF (SELECT count(*) FROM public.audit_logs WHERE entity_id = pending::text AND action = 'employee.approved') <> 1 THEN
    RAISE EXCEPTION 'Approval did not write an audit record';
  END IF;

  PERFORM set_config('request.jwt.claim.sub', pending::text, true);
  IF (SELECT count(*) FROM public.notifications WHERE title = 'Employee application approved') <> 1 THEN
    RAISE EXCEPTION 'The applicant was not told the application was approved';
  END IF;

  PERFORM set_config('request.jwt.claim.sub', admin::text, true);
  PERFORM public.manage_employee_account(pending, 'approved', 'operations', 'operations', 'Moved to operations');
  IF EXISTS (SELECT 1 FROM public.user_roles WHERE user_id = pending AND role = 'support') THEN
    RAISE EXCEPTION 'The previous staff role was kept after a role change';
  END IF;
  IF (SELECT count(*) FROM public.user_roles WHERE user_id = pending AND role = 'operations') <> 1 THEN
    RAISE EXCEPTION 'The new role was not assigned';
  END IF;
  PERFORM public.manage_employee_account(pending, 'suspended', 'operations', 'operations', 'Leave of absence');
  IF EXISTS (
    SELECT 1 FROM public.user_roles WHERE user_id = pending AND role <> 'customer'
  ) THEN
    RAISE EXCEPTION 'Suspension left a staff role in place';
  END IF;
  IF (SELECT count(*) FROM public.employee_profiles WHERE user_id = pending AND employment_status = 'suspended') <> 1 THEN
    RAISE EXCEPTION 'Suspension removed the employee profile';
  END IF;
  PERFORM public.manage_employee_account(pending, 'reactivated', 'finance', 'finance', '');
  IF (SELECT department::text FROM public.employee_profiles WHERE user_id = pending) <> 'operations' THEN
    RAISE EXCEPTION 'Reactivation changed the department';
  END IF;
  IF (SELECT count(*) FROM public.user_roles WHERE user_id = pending AND role = 'operations') <> 1 THEN
    RAISE EXCEPTION 'Reactivation did not restore the previous role';
  END IF;
  IF EXISTS (SELECT 1 FROM public.user_roles WHERE user_id = pending AND role = 'finance') THEN
    RAISE EXCEPTION 'Reactivation granted an extra role';
  END IF;
  PERFORM public.update_department_summary('operations', 'Airport transfers and cargo stay in operations.');
  PERFORM public._expect_fail(
    'DELETE FROM public.department_details WHERE department = ''finance''',
    'permission denied'
  );
  SELECT count(DISTINCT employee_ref) INTO refs FROM public.employee_profiles;
  IF refs <> (SELECT count(*) FROM public.employee_profiles) THEN
    RAISE EXCEPTION 'Employee references are not unique';
  END IF;

  PERFORM set_config('request.jwt.claim.sub', manager::text, true);
  PERFORM public.update_employee_details(pending, 'Dispatcher', 'Covers the morning shift');
  PERFORM public._expect_fail(
    format('SELECT public.update_employee_details(%L, ''Lead'', ''No'')', finance),
    'own department'
  );
  IF (SELECT count(*) FROM public.employee_profiles WHERE user_id = finance) <> 0 THEN
    RAISE EXCEPTION 'A manager can read an employee in another department';
  END IF;
END;
$$;

RESET ROLE;
SELECT 'Admin employee checks passed' AS result;
