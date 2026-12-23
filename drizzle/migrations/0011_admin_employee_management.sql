-- Employee directory fields for the admin Employees page.
-- Departments stay the existing staff_department values. Roles stay in user_roles.

CREATE SEQUENCE IF NOT EXISTS public.employee_ref_seq START 1;

ALTER TABLE public.employee_profiles
  ADD COLUMN IF NOT EXISTS employee_ref TEXT,
  ADD COLUMN IF NOT EXISTS job_title TEXT,
  ADD COLUMN IF NOT EXISTS decision_reason TEXT;

UPDATE public.employee_profiles
SET employee_ref = 'BKS-EMP-' || lpad(nextval('public.employee_ref_seq')::text, 6, '0')
WHERE employee_ref IS NULL;

ALTER TABLE public.employee_profiles ALTER COLUMN employee_ref SET NOT NULL;
CREATE UNIQUE INDEX IF NOT EXISTS employee_profiles_ref_key ON public.employee_profiles (employee_ref);

CREATE OR REPLACE FUNCTION public.assign_employee_ref()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  IF NEW.employee_ref IS NULL THEN
    NEW.employee_ref := 'BKS-EMP-' || lpad(nextval('public.employee_ref_seq')::text, 6, '0');
  END IF;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS assign_employee_ref_trg ON public.employee_profiles;
CREATE TRIGGER assign_employee_ref_trg
  BEFORE INSERT ON public.employee_profiles
  FOR EACH ROW EXECUTE FUNCTION public.assign_employee_ref();

CREATE TABLE IF NOT EXISTS public.department_details (
  department public.staff_department PRIMARY KEY,
  label TEXT NOT NULL,
  summary TEXT,
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

INSERT INTO public.department_details (department, label, summary)
VALUES
  ('administration', 'Administration', 'Administrators and the Super Administrator.'),
  ('operations', 'Operations', 'Operations, drivers, airport transfers and cargo movement.'),
  ('finance', 'Finance', 'Finance staff and payment enquiries.'),
  ('support', 'Customer Support', 'Support staff and customer conversations.'),
  ('housekeeping', 'Housekeeping', 'Housekeeping for furnished apartments.')
ON CONFLICT (department) DO NOTHING;

GRANT SELECT ON public.department_details TO authenticated;
GRANT ALL ON public.department_details TO service_role;
ALTER TABLE public.department_details ENABLE ROW LEVEL SECURITY;

DROP TRIGGER IF EXISTS trg_department_details_updated ON public.department_details;
CREATE TRIGGER trg_department_details_updated
  BEFORE UPDATE ON public.department_details
  FOR EACH ROW EXECUTE FUNCTION public.update_updated_at_column();

CREATE OR REPLACE FUNCTION public.guard_employee_profile()
RETURNS TRIGGER
LANGUAGE plpgsql
SET search_path = public
AS $$
BEGIN
  IF TG_OP = 'INSERT' OR auth.uid() IS NULL THEN
    RETURN NEW;
  END IF;
  IF public.role_is_active(auth.uid(), ARRAY['super_admin', 'admin']::public.app_role[]) THEN
    RETURN NEW;
  END IF;
  IF NEW.department IS DISTINCT FROM OLD.department
     OR NEW.employment_status IS DISTINCT FROM OLD.employment_status
     OR NEW.requested_role IS DISTINCT FROM OLD.requested_role
     OR NEW.reviewed_by IS DISTINCT FROM OLD.reviewed_by
     OR NEW.reviewed_at IS DISTINCT FROM OLD.reviewed_at
     OR NEW.user_id IS DISTINCT FROM OLD.user_id
     OR NEW.employee_ref IS DISTINCT FROM OLD.employee_ref
     OR NEW.decision_reason IS DISTINCT FROM OLD.decision_reason THEN
    RAISE EXCEPTION 'Only an administrator can change employment status, department, or role.';
  END IF;
  IF NEW.user_id = auth.uid() THEN
    RAISE EXCEPTION 'You cannot approve your own role change.';
  END IF;
  RETURN NEW;
END;
$$;

CREATE OR REPLACE FUNCTION public.audit_employee_profile()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_action text;
  v_title text;
  v_body text;
BEGIN
  IF TG_OP = 'INSERT' AND NEW.employment_status = 'pending' THEN
    v_action := 'employee.applied';
    v_title := 'New employee application';
  ELSIF TG_OP = 'UPDATE' AND NEW.employment_status IS DISTINCT FROM OLD.employment_status AND OLD.employment_status = 'suspended' AND NEW.employment_status = 'approved' THEN
    v_action := 'employee.reactivated';
    v_title := 'Employee account reactivated';
  ELSIF TG_OP = 'UPDATE' AND NEW.employment_status IS DISTINCT FROM OLD.employment_status AND NEW.employment_status = 'approved' THEN
    v_action := 'employee.approved';
    v_title := 'Employee application approved';
  ELSIF TG_OP = 'INSERT' AND NEW.employment_status = 'approved' THEN
    v_action := 'employee.approved';
    v_title := 'Employee application approved';
  ELSIF TG_OP = 'UPDATE' AND NEW.employment_status IS DISTINCT FROM OLD.employment_status AND NEW.employment_status = 'rejected' THEN
    v_action := 'employee.rejected';
    v_title := 'Employee application rejected';
  ELSIF TG_OP = 'UPDATE' AND NEW.employment_status IS DISTINCT FROM OLD.employment_status AND NEW.employment_status = 'suspended' THEN
    v_action := 'employee.suspended';
    v_title := 'Employee account suspended';
  ELSIF TG_OP = 'UPDATE' AND NEW.requested_role IS DISTINCT FROM OLD.requested_role THEN
    v_action := 'employee.role_changed';
    v_title := 'Employee role updated';
  ELSIF TG_OP = 'UPDATE' AND NEW.department IS DISTINCT FROM OLD.department THEN
    v_action := 'employee.department_changed';
    v_title := 'Employee department updated';
  ELSIF TG_OP = 'UPDATE' AND (
    NEW.job_title IS DISTINCT FROM OLD.job_title
    OR NEW.staff_note IS DISTINCT FROM OLD.staff_note
    OR NEW.decision_reason IS DISTINCT FROM OLD.decision_reason
  ) THEN
    v_action := 'employee.updated';
    v_title := NULL;
  ELSE
    RETURN NEW;
  END IF;

  INSERT INTO public.audit_logs (actor_id, actor_email, action, entity_type, entity_id, details)
  VALUES (
    auth.uid(),
    (SELECT email FROM public.profiles WHERE id = auth.uid()),
    v_action,
    'employee_profiles',
    NEW.user_id::text,
    jsonb_build_object(
      'before', CASE WHEN TG_OP = 'INSERT' THEN NULL ELSE to_jsonb(OLD) END,
      'after', to_jsonb(NEW),
      'reason', NEW.decision_reason,
      'roles', (SELECT COALESCE(array_agg(role::text ORDER BY role::text), ARRAY[]::text[]) FROM public.user_roles WHERE user_id = NEW.user_id)
    )
  );

  IF v_title IS NOT NULL AND TG_OP = 'INSERT' AND NEW.employment_status = 'pending' THEN
    INSERT INTO public.notifications (user_id, title, description, category, action_url)
    SELECT DISTINCT ur.user_id, v_title, COALESCE(NEW.employee_ref, NEW.requested_role::text), 'employee', '/admin/employees'
    FROM public.user_roles ur
    WHERE ur.role IN ('super_admin', 'admin')
      AND ur.user_id <> NEW.user_id
      AND NOT public.employment_blocks_staff(ur.user_id);
  ELSIF v_title IS NOT NULL AND NEW.employment_status IS DISTINCT FROM 'pending' THEN
    v_body := COALESCE(NEW.decision_reason, NEW.employee_ref, v_title);
    INSERT INTO public.notifications (user_id, title, description, category, action_url)
    VALUES (NEW.user_id, v_title, v_body, 'employee', '/portal/employment');
    INSERT INTO public.notifications (user_id, title, description, category, action_url)
    SELECT DISTINCT ur.user_id, v_title, COALESCE(NEW.employee_ref, v_body), 'employee', '/admin/employees'
    FROM public.user_roles ur
    WHERE ur.role IN ('super_admin', 'admin')
      AND ur.user_id <> NEW.user_id
      AND NOT public.employment_blocks_staff(ur.user_id);
  END IF;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS audit_employee_profile_trg ON public.employee_profiles;
CREATE TRIGGER audit_employee_profile_trg
  AFTER INSERT OR UPDATE ON public.employee_profiles
  FOR EACH ROW EXECUTE FUNCTION public.audit_employee_profile();

CREATE OR REPLACE FUNCTION public.manage_employee_account(
  _user_id uuid,
  _decision text,
  _department public.staff_department,
  _role public.app_role,
  _reason text
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  target_email text;
  existing public.employee_profiles;
  result public.employee_profiles;
  reason text := NULLIF(btrim(COALESCE(_reason, '')), '');
BEGIN
  IF auth.uid() IS NULL OR NOT public.role_is_active(auth.uid(), ARRAY['super_admin', 'admin']::public.app_role[]) THEN
    RAISE EXCEPTION 'Only an administrator can review employee applications.';
  END IF;
  IF _user_id = auth.uid() THEN
    RAISE EXCEPTION 'You cannot approve your own role change.';
  END IF;
  IF _decision NOT IN ('approved', 'rejected', 'suspended', 'reactivated') THEN
    RAISE EXCEPTION 'Unknown decision.';
  END IF;

  SELECT lower(email) INTO target_email FROM auth.users WHERE id = _user_id;
  IF target_email = 'zimdav02@gmail.com' AND _decision <> 'approved' THEN
    RAISE EXCEPTION 'The Super Administrator account cannot be removed or suspended.';
  END IF;
  IF target_email = 'zimdav02@gmail.com' AND _role IS DISTINCT FROM 'super_admin' THEN
    RAISE EXCEPTION 'The Super Administrator role cannot be changed.';
  END IF;
  IF public.has_role(_user_id, 'super_admin') THEN
    RAISE EXCEPTION 'The Super Administrator role cannot be changed.';
  END IF;

  SELECT * INTO existing FROM public.employee_profiles WHERE user_id = _user_id;

  IF _decision = 'reactivated' THEN
    IF existing.user_id IS NULL OR existing.employment_status IS DISTINCT FROM 'suspended' THEN
      RAISE EXCEPTION 'Only a suspended employee can be reactivated.';
    END IF;
    _department := existing.department;
    _role := existing.requested_role;
  END IF;

  IF _decision IN ('rejected', 'suspended') AND reason IS NULL THEN
    RAISE EXCEPTION 'Record the reason for this decision.';
  END IF;

  IF _decision IN ('approved', 'reactivated') THEN
    IF existing.employment_status = 'suspended' AND _decision = 'approved' THEN
      RAISE EXCEPTION 'Only a suspended employee can be reactivated.';
    END IF;
    IF _role = 'super_admin' THEN
      RAISE EXCEPTION 'The super_admin role cannot be granted from an application.';
    END IF;
    IF _role = 'admin' AND NOT public.is_super_admin(auth.uid()) THEN
      RAISE EXCEPTION 'Only the Super Administrator can grant the admin role.';
    END IF;
    IF _role NOT IN ('admin', 'manager', 'finance', 'operations', 'support', 'driver', 'housekeeping') THEN
      RAISE EXCEPTION 'That role cannot be assigned.';
    END IF;
    IF _department IS NULL OR NOT public.role_matches_department(_role, _department) THEN
      RAISE EXCEPTION 'That role does not belong to the selected department.';
    END IF;
    IF _role = 'manager' AND _department = 'administration' THEN
      RAISE EXCEPTION 'A manager must belong to a department.';
    END IF;

    DELETE FROM public.user_roles
    WHERE user_id = _user_id
      AND role <> 'customer'
      AND role <> 'super_admin';
    INSERT INTO public.user_roles (user_id, role)
    VALUES (_user_id, _role)
    ON CONFLICT (user_id, role) DO NOTHING;

    UPDATE public.employee_profiles
    SET department = _department,
        requested_role = _role,
        employment_status = 'approved',
        decision_reason = reason,
        reviewed_by = auth.uid(),
        reviewed_at = now()
    WHERE user_id = _user_id
    RETURNING * INTO result;
    IF result.user_id IS NULL THEN
      INSERT INTO public.employee_profiles (
        user_id, department, requested_role, employment_status, decision_reason, reviewed_by, reviewed_at
      ) VALUES (
        _user_id, _department, _role, 'approved', reason, auth.uid(), now()
      ) RETURNING * INTO result;
    END IF;
    RETURN jsonb_build_object('id', result.user_id, 'reference', result.employee_ref, 'status', result.employment_status);
  END IF;

  DELETE FROM public.user_roles
  WHERE user_id = _user_id
    AND role <> 'customer'
    AND role <> 'super_admin';

  UPDATE public.employee_profiles
  SET employment_status = _decision,
      decision_reason = reason,
      reviewed_by = auth.uid(),
      reviewed_at = now()
  WHERE user_id = _user_id
  RETURNING * INTO result;
  IF result.user_id IS NULL THEN
    RAISE EXCEPTION 'No employee application exists for that account.';
  END IF;
  RETURN jsonb_build_object('id', result.user_id, 'reference', result.employee_ref, 'status', result.employment_status);
END;
$$;

CREATE OR REPLACE FUNCTION public.update_employee_details(
  _user_id uuid,
  _job_title text,
  _staff_note text
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  target_email text;
  result public.employee_profiles;
  manager_only boolean;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'Sign in required.';
  END IF;
  IF _user_id = auth.uid() THEN
    RAISE EXCEPTION 'You cannot approve your own role change.';
  END IF;
  SELECT lower(email) INTO target_email FROM auth.users WHERE id = _user_id;
  manager_only := public.has_role(auth.uid(), 'manager')
    AND NOT public.is_super_admin(auth.uid())
    AND NOT public.has_role(auth.uid(), 'admin');
  IF manager_only THEN
    IF NOT public.role_is_active(auth.uid(), ARRAY['manager']::public.app_role[])
       OR NOT public.same_department(auth.uid(), _user_id) THEN
      RAISE EXCEPTION 'Managers can manage employees only in their own department.';
    END IF;
  ELSIF NOT public.role_is_active(auth.uid(), ARRAY['super_admin', 'admin']::public.app_role[]) THEN
    RAISE EXCEPTION 'Only an administrator can review employee applications.';
  ELSIF target_email = 'zimdav02@gmail.com' AND NOT public.is_super_admin(auth.uid()) THEN
    RAISE EXCEPTION 'The Super Administrator account cannot be changed here.';
  END IF;

  UPDATE public.employee_profiles
  SET job_title = NULLIF(btrim(COALESCE(_job_title, '')), ''),
      staff_note = NULLIF(btrim(COALESCE(_staff_note, '')), '')
  WHERE user_id = _user_id
  RETURNING * INTO result;
  IF result.user_id IS NULL THEN
    RAISE EXCEPTION 'That employee record was not found.';
  END IF;
  RETURN jsonb_build_object('id', result.user_id, 'reference', result.employee_ref);
END;
$$;

CREATE OR REPLACE FUNCTION public.update_department_summary(
  _department public.staff_department,
  _summary text
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  result public.department_details;
BEGIN
  IF auth.uid() IS NULL OR NOT public.role_is_active(auth.uid(), ARRAY['super_admin', 'admin']::public.app_role[]) THEN
    RAISE EXCEPTION 'Only an administrator can update a department.';
  END IF;
  UPDATE public.department_details
  SET summary = NULLIF(btrim(COALESCE(_summary, '')), '')
  WHERE department = _department
  RETURNING * INTO result;
  IF result.department IS NULL THEN
    RAISE EXCEPTION 'That department was not found.';
  END IF;
  RETURN jsonb_build_object('department', result.department, 'label', result.label);
END;
$$;

REVOKE ALL ON FUNCTION public.assign_employee_ref() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.audit_employee_profile() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.manage_employee_account(uuid, text, public.staff_department, public.app_role, text) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.update_employee_details(uuid, text, text) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.update_department_summary(public.staff_department, text) FROM PUBLIC, anon;

GRANT EXECUTE ON FUNCTION public.manage_employee_account(uuid, text, public.staff_department, public.app_role, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.update_employee_details(uuid, text, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.update_department_summary(public.staff_department, text) TO authenticated;
GRANT USAGE, SELECT ON SEQUENCE public.employee_ref_seq TO authenticated, service_role;

DROP POLICY IF EXISTS "Staff read departments" ON public.department_details;
CREATE POLICY "Staff read departments" ON public.department_details
  FOR SELECT TO authenticated
  USING (public.role_is_active(auth.uid(), ARRAY['super_admin', 'admin', 'manager', 'operations']::public.app_role[]));

DROP POLICY IF EXISTS "Managers read employee audit" ON public.audit_logs;
CREATE POLICY "Managers read employee audit" ON public.audit_logs
  FOR SELECT TO authenticated
  USING (
    entity_type = 'employee_profiles'
    AND entity_id ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
    AND public.has_role(auth.uid(), 'manager')
    AND public.role_is_active(auth.uid(), ARRAY['manager']::public.app_role[])
    AND public.same_department(auth.uid(), entity_id::uuid)
  );
