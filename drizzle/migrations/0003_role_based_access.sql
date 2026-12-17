-- Stage 2.5.2 role-based access.
-- is_staff() is intentionally NOT replaced. New policies use role_is_active()
-- so an account that also holds customer keeps its staff access, and a pending
-- or suspended employment record cannot use a leftover staff role.

CREATE TYPE public.staff_department AS ENUM (
  'administration',
  'finance',
  'operations',
  'support',
  'housekeeping'
);

CREATE TABLE public.employee_profiles (
  user_id UUID PRIMARY KEY REFERENCES auth.users(id) ON DELETE CASCADE,
  department public.staff_department,
  requested_role public.app_role,
  employment_status TEXT NOT NULL DEFAULT 'pending'
    CHECK (employment_status IN ('pending', 'approved', 'rejected', 'suspended')),
  application_note TEXT,
  staff_note TEXT,
  reviewed_by UUID,
  reviewed_at TIMESTAMPTZ,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

GRANT SELECT, UPDATE ON public.employee_profiles TO authenticated;
GRANT ALL ON public.employee_profiles TO service_role;
ALTER TABLE public.employee_profiles ENABLE ROW LEVEL SECURITY;
CREATE INDEX employee_profiles_department_idx
  ON public.employee_profiles (department, employment_status);

CREATE TRIGGER trg_employee_profiles_updated
  BEFORE UPDATE ON public.employee_profiles
  FOR EACH ROW EXECUTE FUNCTION public.update_updated_at_column();

CREATE TABLE public.booking_notes (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  booking_id UUID NOT NULL REFERENCES public.bookings(id) ON DELETE CASCADE,
  author_id UUID NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  body TEXT NOT NULL CHECK (char_length(btrim(body)) > 0),
  created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

GRANT SELECT, INSERT ON public.booking_notes TO authenticated;
GRANT ALL ON public.booking_notes TO service_role;
ALTER TABLE public.booking_notes ENABLE ROW LEVEL SECURITY;
CREATE INDEX booking_notes_booking_idx ON public.booking_notes (booking_id, created_at DESC);

CREATE TABLE public.work_assignments (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  booking_id UUID NOT NULL REFERENCES public.bookings(id) ON DELETE CASCADE,
  booking_service_id UUID REFERENCES public.booking_services(id) ON DELETE CASCADE,
  transfer_id UUID REFERENCES public.airport_transfers(id) ON DELETE CASCADE,
  assignee_id UUID NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  kind TEXT NOT NULL CHECK (kind IN ('driver', 'housekeeping')),
  readiness TEXT NOT NULL DEFAULT 'pending'
    CHECK (readiness IN ('pending', 'in_progress', 'ready')),
  created_by UUID,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  CONSTRAINT work_assignments_target CHECK (
    (kind = 'driver' AND transfer_id IS NOT NULL AND booking_service_id IS NULL)
    OR (kind = 'housekeeping' AND booking_service_id IS NOT NULL AND transfer_id IS NULL)
  )
);

GRANT SELECT, UPDATE ON public.work_assignments TO authenticated;
GRANT ALL ON public.work_assignments TO service_role;
ALTER TABLE public.work_assignments ENABLE ROW LEVEL SECURITY;
CREATE UNIQUE INDEX work_assignments_one_driver
  ON public.work_assignments (transfer_id) WHERE kind = 'driver';
CREATE UNIQUE INDEX work_assignments_one_housekeeper
  ON public.work_assignments (booking_service_id) WHERE kind = 'housekeeping';
CREATE INDEX work_assignments_assignee_idx ON public.work_assignments (assignee_id, kind);

-- Existing staff keep working. A manager who has no other staff role waits
-- for an administrator to set a department before departmental staff tools open.
INSERT INTO public.employee_profiles (user_id, department, requested_role, employment_status)
SELECT DISTINCT ON (user_id)
  user_id,
  CASE role
    WHEN 'super_admin' THEN 'administration'::public.staff_department
    WHEN 'admin' THEN 'administration'::public.staff_department
    WHEN 'finance' THEN 'finance'::public.staff_department
    WHEN 'operations' THEN 'operations'::public.staff_department
    WHEN 'driver' THEN 'operations'::public.staff_department
    WHEN 'support' THEN 'support'::public.staff_department
    WHEN 'housekeeping' THEN 'housekeeping'::public.staff_department
    ELSE NULL
  END,
  role,
  'approved'
FROM public.user_roles
WHERE role <> 'customer'
  AND EXISTS (SELECT 1 FROM auth.users AS existing_user WHERE existing_user.id = public.user_roles.user_id)
ORDER BY user_id,
  CASE role
    WHEN 'super_admin' THEN 1
    WHEN 'admin' THEN 2
    WHEN 'finance' THEN 3
    WHEN 'operations' THEN 4
    WHEN 'support' THEN 5
    WHEN 'driver' THEN 6
    WHEN 'housekeeping' THEN 7
    WHEN 'manager' THEN 8
    ELSE 9
  END
ON CONFLICT (user_id) DO NOTHING;

CREATE OR REPLACE FUNCTION public.has_any_role(_user_id UUID, _roles public.app_role[])
RETURNS BOOLEAN
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT EXISTS (
    SELECT 1 FROM public.user_roles
    WHERE user_id = _user_id AND role = ANY (_roles)
  );
$$;

CREATE OR REPLACE FUNCTION public.employment_blocks_staff(_user_id UUID)
RETURNS BOOLEAN
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT EXISTS (
    SELECT 1 FROM public.employee_profiles
    WHERE user_id = _user_id
      AND employment_status IN ('pending', 'rejected', 'suspended')
  );
$$;

CREATE OR REPLACE FUNCTION public.role_is_active(_user_id UUID, _roles public.app_role[])
RETURNS BOOLEAN
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT public.has_any_role(_user_id, _roles)
    AND NOT public.employment_blocks_staff(_user_id);
$$;

CREATE OR REPLACE FUNCTION public.same_department(_actor UUID, _target UUID)
RETURNS BOOLEAN
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT EXISTS (
    SELECT 1
    FROM public.employee_profiles actor
    JOIN public.employee_profiles target
      ON target.department = actor.department
    WHERE actor.user_id = _actor
      AND target.user_id = _target
      AND actor.employment_status = 'approved'
      AND target.employment_status = 'approved'
      AND actor.department IS NOT NULL
  );
$$;

REVOKE ALL ON FUNCTION public.has_any_role(uuid, public.app_role[]) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.employment_blocks_staff(uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.role_is_active(uuid, public.app_role[]) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.same_department(uuid, uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.has_any_role(uuid, public.app_role[]) TO authenticated;
GRANT EXECUTE ON FUNCTION public.employment_blocks_staff(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.role_is_active(uuid, public.app_role[]) TO authenticated;
GRANT EXECUTE ON FUNCTION public.same_department(uuid, uuid) TO authenticated;

CREATE OR REPLACE FUNCTION public.role_matches_department(
  _role public.app_role,
  _department public.staff_department
)
RETURNS BOOLEAN
LANGUAGE sql
IMMUTABLE
AS $$
  SELECT CASE
    WHEN _role = 'admin' THEN _department = 'administration'
    WHEN _role = 'finance' THEN _department = 'finance'
    WHEN _role IN ('operations', 'driver', 'manager') AND _department = 'operations' THEN true
    WHEN _role = 'manager' AND _department IN ('finance', 'support', 'housekeeping') THEN true
    WHEN _role = 'support' THEN _department = 'support'
    WHEN _role = 'housekeeping' THEN _department = 'housekeeping'
    ELSE false
  END;
$$;

REVOKE ALL ON FUNCTION public.role_matches_department(public.app_role, public.staff_department) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.role_matches_department(public.app_role, public.staff_department) TO authenticated;

-- Customers and managers cannot grant themselves a role. Administrators grant
-- department roles. Only the existing designated-account path can create super_admin.
CREATE OR REPLACE FUNCTION public.guard_role_changes()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  target_email TEXT;
  target_id UUID;
  target_role public.app_role;
BEGIN
  target_id := COALESCE(NEW.user_id, OLD.user_id);
  target_role := COALESCE(NEW.role, OLD.role);
  SELECT lower(email) INTO target_email FROM auth.users WHERE id = target_id;

  IF TG_OP = 'DELETE' THEN
    IF auth.uid() IS NOT NULL AND auth.uid() = OLD.user_id AND OLD.role <> 'customer' THEN
      RAISE EXCEPTION 'You cannot change your own permissions.';
    END IF;
    IF auth.uid() IS NOT NULL
       AND NOT public.is_super_admin(auth.uid())
       AND NOT public.has_role(auth.uid(), 'admin') THEN
      RAISE EXCEPTION 'Only an administrator can change roles.';
    END IF;
    RETURN OLD;
  END IF;

  IF auth.uid() IS NOT NULL AND auth.uid() = NEW.user_id AND NEW.role <> 'customer' THEN
    IF NEW.role = 'super_admin' AND target_email = 'zimdav02@gmail.com' THEN
      RETURN NEW;
    END IF;
    RAISE EXCEPTION 'You cannot change your own permissions.';
  END IF;

  IF NEW.role = 'super_admin' THEN
    RETURN NEW;
  END IF;

  IF NEW.role = 'customer' THEN
    RETURN NEW;
  END IF;

  IF NEW.role = 'admin' AND auth.uid() IS NOT NULL AND NOT public.is_super_admin(auth.uid()) THEN
    RAISE EXCEPTION 'Only the Super Administrator can grant the admin role.';
  END IF;

  IF NEW.role IN ('manager', 'finance', 'operations', 'support', 'driver', 'housekeeping')
     AND auth.uid() IS NOT NULL
     AND NOT public.is_super_admin(auth.uid())
     AND NOT public.has_role(auth.uid(), 'admin') THEN
    RAISE EXCEPTION 'Only an administrator can grant that role.';
  END IF;

  RETURN NEW;
END;
$$;

REVOKE ALL ON FUNCTION public.guard_role_changes() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS guard_role_changes_trg ON public.user_roles;
CREATE TRIGGER guard_role_changes_trg
  BEFORE INSERT OR UPDATE OR DELETE ON public.user_roles
  FOR EACH ROW EXECUTE FUNCTION public.guard_role_changes();

GRANT INSERT, UPDATE, DELETE ON public.user_roles TO authenticated;

CREATE OR REPLACE FUNCTION public.guard_profile_sensitive_columns()
RETURNS TRIGGER
LANGUAGE plpgsql
SET search_path = public
AS $$
BEGIN
  IF auth.uid() IS NULL THEN
    RETURN NEW;
  END IF;
  IF auth.uid() = OLD.id THEN
    RETURN NEW;
  END IF;
  IF public.role_is_active(auth.uid(), ARRAY['super_admin', 'admin']::public.app_role[]) THEN
    RETURN NEW;
  END IF;
  IF NEW.email IS DISTINCT FROM OLD.email
     OR NEW.status IS DISTINCT FROM OLD.status
     OR NEW.is_verified IS DISTINCT FROM OLD.is_verified
     OR NEW.id IS DISTINCT FROM OLD.id THEN
    RAISE EXCEPTION 'You cannot change account status or sign-in details.';
  END IF;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS guard_profile_sensitive_columns_trg ON public.profiles;
CREATE TRIGGER guard_profile_sensitive_columns_trg
  BEFORE UPDATE ON public.profiles
  FOR EACH ROW EXECUTE FUNCTION public.guard_profile_sensitive_columns();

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
     OR NEW.user_id IS DISTINCT FROM OLD.user_id THEN
    RAISE EXCEPTION 'Only an administrator can change employment status, department, or role.';
  END IF;
  IF NEW.user_id = auth.uid() THEN
    RAISE EXCEPTION 'You cannot approve your own role change.';
  END IF;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS guard_employee_profile_trg ON public.employee_profiles;
CREATE TRIGGER guard_employee_profile_trg
  BEFORE INSERT OR UPDATE ON public.employee_profiles
  FOR EACH ROW EXECUTE FUNCTION public.guard_employee_profile();

CREATE OR REPLACE FUNCTION public.enforce_payment_write()
RETURNS TRIGGER
LANGUAGE plpgsql
SET search_path = public
AS $$
DECLARE
  privileged BOOLEAN;
BEGIN
  IF auth.uid() IS NULL THEN
    RETURN NEW;
  END IF;
  privileged := public.role_is_active(auth.uid(), ARRAY['super_admin', 'admin', 'finance']::public.app_role[]);
  IF TG_OP = 'INSERT' THEN
    IF NOT privileged THEN
      IF NEW.user_id IS DISTINCT FROM auth.uid() THEN
        RAISE EXCEPTION 'You can only create your own payment.';
      END IF;
      IF NEW.status IS DISTINCT FROM 'pending' THEN
        RAISE EXCEPTION 'A new payment must stay pending until Finance reviews it.';
      END IF;
      NEW.reviewed_by := NULL;
      NEW.reviewed_at := NULL;
    END IF;
    RETURN NEW;
  END IF;
  IF privileged THEN
    RETURN NEW;
  END IF;
  IF NEW.user_id IS DISTINCT FROM OLD.user_id
     OR NEW.booking_id IS DISTINCT FROM OLD.booking_id
     OR NEW.amount IS DISTINCT FROM OLD.amount
     OR NEW.currency IS DISTINCT FROM OLD.currency
     OR NEW.status IS DISTINCT FROM OLD.status
     OR NEW.reviewed_by IS DISTINCT FROM OLD.reviewed_by
     OR NEW.reviewed_at IS DISTINCT FROM OLD.reviewed_at
     OR NEW.invoice_url IS DISTINCT FROM OLD.invoice_url
     OR NEW.receipt_url IS DISTINCT FROM OLD.receipt_url THEN
    RAISE EXCEPTION 'You can only update your own payment proof.';
  END IF;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS enforce_payment_write_trg ON public.payments;
CREATE TRIGGER enforce_payment_write_trg
  BEFORE INSERT OR UPDATE ON public.payments
  FOR EACH ROW EXECUTE FUNCTION public.enforce_payment_write();

CREATE OR REPLACE FUNCTION public.guard_booking_delete()
RETURNS TRIGGER
LANGUAGE plpgsql
SET search_path = public
AS $$
BEGIN
  IF auth.uid() IS NOT NULL
     AND NOT public.role_is_active(auth.uid(), ARRAY['super_admin']::public.app_role[]) THEN
    RAISE EXCEPTION 'Only the Super Administrator can delete a booking.';
  END IF;
  RETURN OLD;
END;
$$;

DROP TRIGGER IF EXISTS guard_booking_delete_trg ON public.bookings;
CREATE TRIGGER guard_booking_delete_trg
  BEFORE DELETE ON public.bookings
  FOR EACH ROW EXECUTE FUNCTION public.guard_booking_delete();

CREATE OR REPLACE FUNCTION public.guard_booking_update()
RETURNS TRIGGER
LANGUAGE plpgsql
SET search_path = public
AS $$
BEGIN
  IF auth.uid() IS NULL THEN
    RETURN NEW;
  END IF;
  IF public.role_is_active(auth.uid(), ARRAY['super_admin', 'admin', 'manager', 'operations']::public.app_role[]) THEN
    RETURN NEW;
  END IF;
  IF NEW.status IS DISTINCT FROM OLD.status
     OR NEW.stage IS DISTINCT FROM OLD.stage
     OR NEW.user_id IS DISTINCT FROM OLD.user_id
     OR NEW.total_amount IS DISTINCT FROM OLD.total_amount
     OR NEW.currency IS DISTINCT FROM OLD.currency
     OR NEW.reference IS DISTINCT FROM OLD.reference THEN
    RAISE EXCEPTION 'You cannot change booking status, ownership, or amount.';
  END IF;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS guard_booking_update_trg ON public.bookings;
CREATE TRIGGER guard_booking_update_trg
  BEFORE UPDATE ON public.bookings
  FOR EACH ROW EXECUTE FUNCTION public.guard_booking_update();

-- Non-staff inserts cannot arrive already approved. This still holds if the
-- customer booking migration has not been applied on a database yet.
CREATE OR REPLACE FUNCTION public.guard_customer_booking_insert()
RETURNS TRIGGER
LANGUAGE plpgsql
SET search_path = public
AS $$
BEGIN
  IF auth.uid() IS NULL OR public.is_staff(auth.uid()) THEN
    RETURN NEW;
  END IF;
  NEW.user_id := auth.uid();
  NEW.status := 'pending';
  NEW.stage := 'submitted';
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS guard_customer_booking_insert_trg ON public.bookings;
CREATE TRIGGER guard_customer_booking_insert_trg
  BEFORE INSERT ON public.bookings
  FOR EACH ROW EXECUTE FUNCTION public.guard_customer_booking_insert();

CREATE OR REPLACE FUNCTION public.guard_transfer_update()
RETURNS TRIGGER
LANGUAGE plpgsql
SET search_path = public
AS $$
BEGIN
  IF auth.uid() IS NULL
     OR public.role_is_active(auth.uid(), ARRAY['super_admin', 'admin', 'manager', 'operations']::public.app_role[]) THEN
    RETURN NEW;
  END IF;
  IF NEW.booking_id IS DISTINCT FROM OLD.booking_id
     OR NEW.user_id IS DISTINCT FROM OLD.user_id
     OR NEW.flight_number IS DISTINCT FROM OLD.flight_number
     OR NEW.airport IS DISTINCT FROM OLD.airport
     OR NEW.arrival_at IS DISTINCT FROM OLD.arrival_at
     OR NEW.pickup_location IS DISTINCT FROM OLD.pickup_location
     OR NEW.driver_name IS DISTINCT FROM OLD.driver_name
     OR NEW.driver_phone IS DISTINCT FROM OLD.driver_phone
     OR NEW.vehicle_id IS DISTINCT FROM OLD.vehicle_id
     OR NEW.emergency_contact IS DISTINCT FROM OLD.emergency_contact THEN
    RAISE EXCEPTION 'You can only update the stage of an assigned transfer.';
  END IF;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS guard_transfer_update_trg ON public.airport_transfers;
CREATE TRIGGER guard_transfer_update_trg
  BEFORE UPDATE ON public.airport_transfers
  FOR EACH ROW EXECUTE FUNCTION public.guard_transfer_update();

CREATE OR REPLACE FUNCTION public.guard_assignment_update()
RETURNS TRIGGER
LANGUAGE plpgsql
SET search_path = public
AS $$
BEGIN
  IF auth.uid() IS NULL
     OR public.role_is_active(auth.uid(), ARRAY['super_admin', 'admin', 'manager', 'operations']::public.app_role[]) THEN
    RETURN NEW;
  END IF;
  IF NEW.booking_id IS DISTINCT FROM OLD.booking_id
     OR NEW.booking_service_id IS DISTINCT FROM OLD.booking_service_id
     OR NEW.transfer_id IS DISTINCT FROM OLD.transfer_id
     OR NEW.assignee_id IS DISTINCT FROM OLD.assignee_id
     OR NEW.kind IS DISTINCT FROM OLD.kind
     OR NEW.created_by IS DISTINCT FROM OLD.created_by THEN
    RAISE EXCEPTION 'You can only update readiness on your assigned stay.';
  END IF;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS guard_assignment_update_trg ON public.work_assignments;
CREATE TRIGGER guard_assignment_update_trg
  BEFORE UPDATE ON public.work_assignments
  FOR EACH ROW EXECUTE FUNCTION public.guard_assignment_update();

CREATE OR REPLACE FUNCTION public.protect_message_author()
RETURNS TRIGGER
LANGUAGE plpgsql
SET search_path = public
AS $$
BEGIN
  IF NEW.sender_id IS DISTINCT FROM OLD.sender_id
     OR NEW.conversation_id IS DISTINCT FROM OLD.conversation_id THEN
    RAISE EXCEPTION 'A message cannot be moved or reassigned.';
  END IF;
  IF auth.uid() IS NOT NULL AND auth.uid() IS DISTINCT FROM OLD.sender_id THEN
    IF NEW.body IS DISTINCT FROM OLD.body
       OR NEW.attachment_path IS DISTINCT FROM OLD.attachment_path
       OR NEW.attachment_name IS DISTINCT FROM OLD.attachment_name THEN
      RAISE EXCEPTION 'You can only mark another person''s message as read.';
    END IF;
  END IF;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS protect_message_author_trg ON public.messages;
CREATE TRIGGER protect_message_author_trg
  BEFORE UPDATE ON public.messages
  FOR EACH ROW EXECUTE FUNCTION public.protect_message_author();

CREATE OR REPLACE FUNCTION public.submit_employee_application(
  _department public.staff_department,
  _requested_role public.app_role,
  _note TEXT
)
RETURNS public.employee_profiles
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  uid UUID := auth.uid();
  existing public.employee_profiles;
  result public.employee_profiles;
BEGIN
  IF uid IS NULL THEN
    RAISE EXCEPTION 'Sign in before submitting an employee application.';
  END IF;
  IF public.has_any_role(uid, ARRAY['super_admin', 'admin', 'manager', 'finance', 'operations', 'support', 'driver', 'housekeeping']::public.app_role[]) THEN
    RAISE EXCEPTION 'This account already has an employee role.';
  END IF;
  IF _requested_role NOT IN ('manager', 'finance', 'operations', 'support', 'driver', 'housekeeping') THEN
    RAISE EXCEPTION 'That role cannot be requested.';
  END IF;
  IF NOT public.role_matches_department(_requested_role, _department) THEN
    RAISE EXCEPTION 'That role does not belong to the selected department.';
  END IF;
  IF _department = 'administration' THEN
    RAISE EXCEPTION 'Administration roles are assigned by the Super Administrator.';
  END IF;

  SELECT * INTO existing FROM public.employee_profiles WHERE user_id = uid;
  IF existing.user_id IS NOT NULL AND existing.employment_status = 'pending' THEN
    RAISE EXCEPTION 'Your employee application is already pending review.';
  END IF;
  IF existing.user_id IS NOT NULL AND existing.employment_status = 'approved' THEN
    RAISE EXCEPTION 'This account is already an employee.';
  END IF;
  IF existing.user_id IS NOT NULL AND existing.employment_status = 'suspended' THEN
    RAISE EXCEPTION 'This account is suspended. Contact an administrator.';
  END IF;
  IF existing.user_id IS NOT NULL AND existing.employment_status = 'rejected' THEN
    DELETE FROM public.employee_profiles WHERE user_id = uid;
  END IF;

  INSERT INTO public.employee_profiles (
    user_id, department, requested_role, employment_status, application_note
  )
  VALUES (uid, _department, _requested_role, 'pending', NULLIF(btrim(COALESCE(_note, '')), ''))
  RETURNING * INTO result;
  RETURN result;
END;
$$;

CREATE OR REPLACE FUNCTION public.review_employee_application(
  _user_id UUID,
  _decision TEXT,
  _department public.staff_department,
  _role public.app_role
)
RETURNS public.employee_profiles
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  target_email TEXT;
  result public.employee_profiles;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'Sign in required.';
  END IF;
  IF NOT public.role_is_active(auth.uid(), ARRAY['super_admin', 'admin']::public.app_role[]) THEN
    RAISE EXCEPTION 'Only an administrator can review employee applications.';
  END IF;
  IF _user_id = auth.uid() THEN
    RAISE EXCEPTION 'You cannot approve your own role change.';
  END IF;
  IF _decision NOT IN ('approved', 'rejected', 'suspended') THEN
    RAISE EXCEPTION 'Unknown decision.';
  END IF;

  SELECT lower(email) INTO target_email FROM auth.users WHERE id = _user_id;
  IF target_email = 'zimdav02@gmail.com' AND _decision <> 'approved' THEN
    RAISE EXCEPTION 'The Super Administrator account cannot be removed or suspended.';
  END IF;
  IF target_email = 'zimdav02@gmail.com' AND _role IS DISTINCT FROM 'super_admin' THEN
    RAISE EXCEPTION 'The Super Administrator role cannot be changed.';
  END IF;

  IF _decision = 'approved' THEN
    IF _role = 'super_admin' THEN
      RAISE EXCEPTION 'The super_admin role cannot be granted from an application.';
    END IF;
    IF _role = 'admin' AND NOT public.is_super_admin(auth.uid()) THEN
      RAISE EXCEPTION 'Only the Super Administrator can grant the admin role.';
    END IF;
    IF _role NOT IN ('admin', 'manager', 'finance', 'operations', 'support', 'driver', 'housekeeping') THEN
      RAISE EXCEPTION 'That role cannot be assigned.';
    END IF;
    IF NOT public.role_matches_department(_role, _department) THEN
      RAISE EXCEPTION 'That role does not belong to the selected department.';
    END IF;
    IF _role = 'manager' AND _department = 'administration' THEN
      RAISE EXCEPTION 'A manager must belong to a department.';
    END IF;

    UPDATE public.employee_profiles
      SET department = _department,
          requested_role = _role,
          employment_status = 'approved',
          reviewed_by = auth.uid(),
          reviewed_at = now()
      WHERE user_id = _user_id
      RETURNING * INTO result;
    IF result.user_id IS NULL THEN
      INSERT INTO public.employee_profiles (
        user_id, department, requested_role, employment_status, reviewed_by, reviewed_at
      )
      VALUES (_user_id, _department, _role, 'approved', auth.uid(), now())
      RETURNING * INTO result;
    END IF;

    INSERT INTO public.user_roles (user_id, role)
    VALUES (_user_id, _role)
    ON CONFLICT (user_id, role) DO NOTHING;
    RETURN result;
  END IF;

  DELETE FROM public.user_roles
  WHERE user_id = _user_id
    AND role <> 'customer'
    AND role <> 'super_admin';

  UPDATE public.employee_profiles
    SET employment_status = _decision,
        reviewed_by = auth.uid(),
        reviewed_at = now()
    WHERE user_id = _user_id
    RETURNING * INTO result;
  IF result.user_id IS NULL THEN
    RAISE EXCEPTION 'No employee application exists for that account.';
  END IF;
  RETURN result;
END;
$$;

CREATE OR REPLACE FUNCTION public.set_employee_department(
  _user_id UUID,
  _department public.staff_department
)
RETURNS public.employee_profiles
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  result public.employee_profiles;
BEGIN
  IF NOT public.role_is_active(auth.uid(), ARRAY['super_admin', 'admin']::public.app_role[]) THEN
    RAISE EXCEPTION 'Only an administrator can set a department.';
  END IF;
  IF _user_id = auth.uid() THEN
    RAISE EXCEPTION 'You cannot change your own department from this action.';
  END IF;
  UPDATE public.employee_profiles
    SET department = _department
    WHERE user_id = _user_id
      AND employment_status = 'approved'
    RETURNING * INTO result;
  IF result.user_id IS NULL THEN
    RAISE EXCEPTION 'That approved employee record was not found.';
  END IF;
  RETURN result;
END;
$$;

CREATE OR REPLACE FUNCTION public.assign_work(
  _kind TEXT,
  _assignee_id UUID,
  _booking_id UUID,
  _transfer_id UUID,
  _booking_service_id UUID
)
RETURNS UUID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  new_id UUID;
  resolved_booking UUID;
  service_kind public.service_kind;
  caller_is_manager BOOLEAN;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'Sign in required.';
  END IF;
  IF NOT public.role_is_active(auth.uid(), ARRAY['super_admin', 'admin', 'manager', 'operations']::public.app_role[]) THEN
    RAISE EXCEPTION 'You cannot assign this work.';
  END IF;
  IF _kind NOT IN ('driver', 'housekeeping') THEN
    RAISE EXCEPTION 'Unknown assignment.';
  END IF;
  IF NOT public.has_role(_assignee_id, _kind::public.app_role)
     OR public.employment_blocks_staff(_assignee_id) THEN
    RAISE EXCEPTION 'That person is not an active employee in the required role.';
  END IF;

  caller_is_manager := public.has_role(auth.uid(), 'manager')
    AND NOT public.is_super_admin(auth.uid())
    AND NOT public.has_role(auth.uid(), 'admin');
  IF caller_is_manager AND NOT public.same_department(auth.uid(), _assignee_id) THEN
    RAISE EXCEPTION 'Managers can assign only within their own department.';
  END IF;

  IF _kind = 'driver' THEN
    SELECT booking_id INTO resolved_booking FROM public.airport_transfers WHERE id = _transfer_id;
    IF resolved_booking IS NULL THEN
      RAISE EXCEPTION 'That transfer was not found.';
    END IF;
    DELETE FROM public.work_assignments WHERE kind = 'driver' AND transfer_id = _transfer_id;
    INSERT INTO public.work_assignments (booking_id, transfer_id, assignee_id, kind, created_by)
    VALUES (resolved_booking, _transfer_id, _assignee_id, 'driver', auth.uid())
    RETURNING id INTO new_id;
    RETURN new_id;
  END IF;

  SELECT booking_id, kind INTO resolved_booking, service_kind
  FROM public.booking_services WHERE id = _booking_service_id;
  IF resolved_booking IS NULL OR service_kind IS DISTINCT FROM 'apartment' THEN
    RAISE EXCEPTION 'Housekeeping is assigned to an apartment stay.';
  END IF;
  DELETE FROM public.work_assignments
  WHERE kind = 'housekeeping' AND booking_service_id = _booking_service_id;
  INSERT INTO public.work_assignments (booking_id, booking_service_id, assignee_id, kind, created_by)
  VALUES (resolved_booking, _booking_service_id, _assignee_id, 'housekeeping', auth.uid())
  RETURNING id INTO new_id;
  RETURN new_id;
END;
$$;

CREATE OR REPLACE FUNCTION public.record_staff_action(
  _action TEXT,
  _entity_type TEXT,
  _entity_id TEXT,
  _details JSONB
)
RETURNS UUID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  new_id UUID;
  mail TEXT;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'Sign in required.';
  END IF;
  IF NOT public.role_is_active(
    auth.uid(),
    ARRAY['super_admin', 'admin', 'manager', 'finance', 'operations', 'support']::public.app_role[]
  ) THEN
    RAISE EXCEPTION 'You cannot write the audit log.';
  END IF;
  IF public.has_role(auth.uid(), 'support')
     AND NOT public.role_is_active(auth.uid(), ARRAY['super_admin', 'admin', 'manager', 'operations', 'finance']::public.app_role[])
     AND _action NOT IN ('booking.note', 'conversation.message') THEN
    RAISE EXCEPTION 'Support can record notes only.';
  END IF;
  IF public.has_role(auth.uid(), 'finance')
     AND NOT public.role_is_active(auth.uid(), ARRAY['super_admin', 'admin', 'manager', 'operations']::public.app_role[])
     AND _action NOT LIKE 'payment.%' THEN
    RAISE EXCEPTION 'Finance can record payment actions only.';
  END IF;

  SELECT email INTO mail FROM public.profiles WHERE id = auth.uid();
  INSERT INTO public.audit_logs (actor_id, actor_email, action, entity_type, entity_id, details)
  VALUES (auth.uid(), mail, _action, _entity_type, _entity_id, COALESCE(_details, '{}'::jsonb))
  RETURNING id INTO new_id;
  RETURN new_id;
END;
$$;

REVOKE ALL ON FUNCTION public.submit_employee_application(public.staff_department, public.app_role, text) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.review_employee_application(uuid, text, public.staff_department, public.app_role) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.set_employee_department(uuid, public.staff_department) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.assign_work(text, uuid, uuid, uuid, uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.record_staff_action(text, text, text, jsonb) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.submit_employee_application(public.staff_department, public.app_role, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.review_employee_application(uuid, text, public.staff_department, public.app_role) TO authenticated;
GRANT EXECUTE ON FUNCTION public.set_employee_department(uuid, public.staff_department) TO authenticated;
GRANT EXECUTE ON FUNCTION public.assign_work(text, uuid, uuid, uuid, uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.record_staff_action(text, text, text, jsonb) TO authenticated;

-- Notifications follow the event, not every staff role.
CREATE OR REPLACE FUNCTION public.notify_roles(
  _roles public.app_role[],
  _title TEXT,
  _description TEXT,
  _category TEXT,
  _action_url TEXT
)
RETURNS void
LANGUAGE sql
SECURITY DEFINER
SET search_path = public
AS $$
  INSERT INTO public.notifications (user_id, title, description, category, action_url)
  SELECT DISTINCT ur.user_id, _title, _description, _category, _action_url
  FROM public.user_roles ur
  WHERE ur.role = ANY (_roles)
    AND NOT public.employment_blocks_staff(ur.user_id);
$$;

CREATE OR REPLACE FUNCTION public.notify_staff(_title TEXT, _description TEXT, _category TEXT, _action_url TEXT)
RETURNS void
LANGUAGE sql
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT public.notify_roles(
    ARRAY['super_admin', 'admin', 'manager', 'operations']::public.app_role[],
    _title, _description, _category, _action_url
  );
$$;

CREATE OR REPLACE FUNCTION public.service_requests_notify()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  audience public.app_role[];
BEGIN
  IF TG_OP = 'INSERT' THEN
    IF NEW.type IN ('support', 'enquiry') THEN
      audience := ARRAY['super_admin', 'admin', 'manager', 'support']::public.app_role[];
    ELSE
      audience := ARRAY['super_admin', 'admin', 'manager', 'operations']::public.app_role[];
    END IF;
    PERFORM public.notify_roles(audience, 'New ' || replace(NEW.type::text, '_', ' ') || ' request',
      NEW.subject, 'request', '/admin/requests');
    IF NEW.user_id IS NOT NULL THEN
      INSERT INTO public.activity_events (user_id, title, description, icon)
      VALUES (NEW.user_id, 'Request submitted', NEW.subject, 'clipboard');
    END IF;
  ELSIF TG_OP = 'UPDATE' AND NEW.status IS DISTINCT FROM OLD.status AND NEW.user_id IS NOT NULL THEN
    INSERT INTO public.notifications (user_id, title, description, category, action_url)
    VALUES (NEW.user_id, 'Request ' || replace(NEW.status::text, '_', ' '), NEW.subject, 'request', '/portal/requests');
    INSERT INTO public.activity_events (user_id, title, description, icon)
    VALUES (NEW.user_id, 'Request updated', NEW.subject || ' is now ' || replace(NEW.status::text, '_', ' ') || '.', 'check');
  END IF;
  RETURN NEW;
END;
$$;

REVOKE ALL ON FUNCTION public.notify_roles(public.app_role[], text, text, text, text) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.notify_staff(text, text, text, text) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.service_requests_notify() FROM PUBLIC, anon, authenticated;

-- Replace broad staff policies. Own-row policies stay.
DROP POLICY IF EXISTS "Users view own profile" ON public.profiles;
CREATE POLICY "Users view own profile" ON public.profiles
  FOR SELECT TO authenticated
  USING (
    id = auth.uid()
    OR public.role_is_active(auth.uid(), ARRAY['super_admin', 'admin', 'manager', 'finance', 'operations', 'support']::public.app_role[])
    OR EXISTS (
      SELECT 1 FROM public.work_assignments wa
      JOIN public.bookings b ON b.id = wa.booking_id
      WHERE wa.assignee_id = auth.uid()
        AND b.user_id = profiles.id
        AND public.role_is_active(auth.uid(), ARRAY[wa.kind::public.app_role])
    )
  );

DROP POLICY IF EXISTS "Managers update departmental profiles" ON public.profiles;
CREATE POLICY "Managers update departmental profiles" ON public.profiles
  FOR UPDATE TO authenticated
  USING (
    public.has_role(auth.uid(), 'manager')
    AND public.role_is_active(auth.uid(), ARRAY['manager']::public.app_role[])
    AND id <> auth.uid()
    AND public.same_department(auth.uid(), id)
  )
  WITH CHECK (
    public.has_role(auth.uid(), 'manager')
    AND public.role_is_active(auth.uid(), ARRAY['manager']::public.app_role[])
    AND id <> auth.uid()
    AND public.same_department(auth.uid(), id)
  );

DROP POLICY IF EXISTS "Staff read all roles" ON public.user_roles;
CREATE POLICY "Administrators read all roles" ON public.user_roles
  FOR SELECT TO authenticated
  USING (public.role_is_active(auth.uid(), ARRAY['super_admin', 'admin']::public.app_role[]));

CREATE POLICY "Managers read departmental roles" ON public.user_roles
  FOR SELECT TO authenticated
  USING (
    public.has_role(auth.uid(), 'manager')
    AND public.role_is_active(auth.uid(), ARRAY['manager']::public.app_role[])
    AND public.same_department(auth.uid(), user_id)
  );

CREATE POLICY "Operations read assignment roles" ON public.user_roles
  FOR SELECT TO authenticated
  USING (
    public.role_is_active(auth.uid(), ARRAY['operations']::public.app_role[])
    AND role IN ('driver', 'housekeeping', 'operations', 'manager')
  );

DROP POLICY IF EXISTS "Users read own employee profile" ON public.employee_profiles;
CREATE POLICY "Users read own employee profile" ON public.employee_profiles
  FOR SELECT TO authenticated
  USING (user_id = auth.uid());

CREATE POLICY "Administrators read employee profiles" ON public.employee_profiles
  FOR SELECT TO authenticated
  USING (public.role_is_active(auth.uid(), ARRAY['super_admin', 'admin', 'operations']::public.app_role[]));

CREATE POLICY "Managers read departmental employees" ON public.employee_profiles
  FOR SELECT TO authenticated
  USING (
    public.has_role(auth.uid(), 'manager')
    AND public.role_is_active(auth.uid(), ARRAY['manager']::public.app_role[])
    AND public.same_department(auth.uid(), user_id)
  );

CREATE POLICY "Managers update departmental notes" ON public.employee_profiles
  FOR UPDATE TO authenticated
  USING (
    public.has_role(auth.uid(), 'manager')
    AND public.role_is_active(auth.uid(), ARRAY['manager']::public.app_role[])
    AND user_id <> auth.uid()
    AND public.same_department(auth.uid(), user_id)
  )
  WITH CHECK (
    public.has_role(auth.uid(), 'manager')
    AND public.role_is_active(auth.uid(), ARRAY['manager']::public.app_role[])
    AND user_id <> auth.uid()
    AND public.same_department(auth.uid(), user_id)
  );

DROP POLICY IF EXISTS "Staff read audit logs" ON public.audit_logs;
DROP POLICY IF EXISTS "Authenticated write audit logs" ON public.audit_logs;
REVOKE INSERT ON public.audit_logs FROM authenticated;

CREATE POLICY "Administrators read audit logs" ON public.audit_logs
  FOR SELECT TO authenticated
  USING (public.role_is_active(auth.uid(), ARRAY['super_admin', 'admin']::public.app_role[]));

CREATE POLICY "Finance read payment audit" ON public.audit_logs
  FOR SELECT TO authenticated
  USING (
    public.role_is_active(auth.uid(), ARRAY['finance']::public.app_role[])
    AND entity_type = 'payments'
  );

DROP POLICY IF EXISTS "Staff manage apartments" ON public.apartments;
CREATE POLICY "Operations manage apartments" ON public.apartments
  FOR INSERT TO authenticated
  WITH CHECK (public.role_is_active(auth.uid(), ARRAY['super_admin', 'admin', 'manager', 'operations']::public.app_role[]));
CREATE POLICY "Operations update apartments" ON public.apartments
  FOR UPDATE TO authenticated
  USING (public.role_is_active(auth.uid(), ARRAY['super_admin', 'admin', 'manager', 'operations']::public.app_role[]))
  WITH CHECK (public.role_is_active(auth.uid(), ARRAY['super_admin', 'admin', 'manager', 'operations']::public.app_role[]));
CREATE POLICY "Administrators delete apartments" ON public.apartments
  FOR DELETE TO authenticated
  USING (public.role_is_active(auth.uid(), ARRAY['super_admin', 'admin']::public.app_role[]));

DROP POLICY IF EXISTS "Staff manage vehicles" ON public.vehicles;
CREATE POLICY "Operations manage vehicles" ON public.vehicles
  FOR INSERT TO authenticated
  WITH CHECK (public.role_is_active(auth.uid(), ARRAY['super_admin', 'admin', 'manager', 'operations']::public.app_role[]));
CREATE POLICY "Operations update vehicles" ON public.vehicles
  FOR UPDATE TO authenticated
  USING (public.role_is_active(auth.uid(), ARRAY['super_admin', 'admin', 'manager', 'operations']::public.app_role[]))
  WITH CHECK (public.role_is_active(auth.uid(), ARRAY['super_admin', 'admin', 'manager', 'operations']::public.app_role[]));
CREATE POLICY "Administrators delete vehicles" ON public.vehicles
  FOR DELETE TO authenticated
  USING (public.role_is_active(auth.uid(), ARRAY['super_admin', 'admin']::public.app_role[]));

DROP POLICY IF EXISTS "Users read own bookings" ON public.bookings;
CREATE POLICY "Users read own bookings" ON public.bookings
  FOR SELECT TO authenticated
  USING (
    user_id = auth.uid()
    OR public.role_is_active(auth.uid(), ARRAY['super_admin', 'admin', 'manager', 'finance', 'operations', 'support']::public.app_role[])
    OR EXISTS (
      SELECT 1 FROM public.work_assignments wa
      WHERE wa.booking_id = bookings.id
        AND wa.assignee_id = auth.uid()
        AND public.role_is_active(auth.uid(), ARRAY[wa.kind::public.app_role])
    )
  );

DROP POLICY IF EXISTS "Staff update bookings" ON public.bookings;
CREATE POLICY "Operations update bookings" ON public.bookings
  FOR UPDATE TO authenticated
  USING (public.role_is_active(auth.uid(), ARRAY['super_admin', 'admin', 'manager', 'operations']::public.app_role[]))
  WITH CHECK (public.role_is_active(auth.uid(), ARRAY['super_admin', 'admin', 'manager', 'operations']::public.app_role[]));

DROP POLICY IF EXISTS "Staff delete bookings" ON public.bookings;
CREATE POLICY "Super admin deletes bookings" ON public.bookings
  FOR DELETE TO authenticated
  USING (public.role_is_active(auth.uid(), ARRAY['super_admin']::public.app_role[]));

DROP POLICY IF EXISTS "Users read own booking services" ON public.booking_services;
CREATE POLICY "Users read own booking services" ON public.booking_services
  FOR SELECT TO authenticated
  USING (
    EXISTS (
      SELECT 1 FROM public.bookings b
      WHERE b.id = booking_id
        AND (
          b.user_id = auth.uid()
          OR public.role_is_active(auth.uid(), ARRAY['super_admin', 'admin', 'manager', 'finance', 'operations', 'support']::public.app_role[])
          OR EXISTS (
            SELECT 1 FROM public.work_assignments wa
            WHERE wa.booking_id = b.id
              AND wa.assignee_id = auth.uid()
              AND public.role_is_active(auth.uid(), ARRAY[wa.kind::public.app_role])
          )
        )
    )
  );

DROP POLICY IF EXISTS "Staff manage booking services" ON public.booking_services;
CREATE POLICY "Operations manage booking services" ON public.booking_services
  FOR ALL TO authenticated
  USING (public.role_is_active(auth.uid(), ARRAY['super_admin', 'admin', 'manager', 'operations']::public.app_role[]))
  WITH CHECK (public.role_is_active(auth.uid(), ARRAY['super_admin', 'admin', 'manager', 'operations']::public.app_role[]));

CREATE POLICY "Staff read booking notes" ON public.booking_notes
  FOR SELECT TO authenticated
  USING (public.role_is_active(auth.uid(), ARRAY['super_admin', 'admin', 'manager', 'operations', 'support']::public.app_role[]));

CREATE POLICY "Support add booking notes" ON public.booking_notes
  FOR INSERT TO authenticated
  WITH CHECK (
    author_id = auth.uid()
    AND public.role_is_active(auth.uid(), ARRAY['super_admin', 'admin', 'manager', 'operations', 'support']::public.app_role[])
  );

DROP POLICY IF EXISTS "Users read own transfers" ON public.airport_transfers;
CREATE POLICY "Users read own transfers" ON public.airport_transfers
  FOR SELECT TO authenticated
  USING (
    user_id = auth.uid()
    OR public.role_is_active(auth.uid(), ARRAY['super_admin', 'admin', 'manager', 'finance', 'operations', 'support']::public.app_role[])
    OR EXISTS (
      SELECT 1 FROM public.work_assignments wa
      WHERE wa.transfer_id = airport_transfers.id
        AND wa.assignee_id = auth.uid()
        AND wa.kind = 'driver'
        AND public.role_is_active(auth.uid(), ARRAY['driver']::public.app_role[])
    )
  );

DROP POLICY IF EXISTS "Staff manage transfers" ON public.airport_transfers;
CREATE POLICY "Operations manage transfers" ON public.airport_transfers
  FOR ALL TO authenticated
  USING (public.role_is_active(auth.uid(), ARRAY['super_admin', 'admin', 'manager', 'operations']::public.app_role[]))
  WITH CHECK (public.role_is_active(auth.uid(), ARRAY['super_admin', 'admin', 'manager', 'operations']::public.app_role[]));

CREATE POLICY "Drivers update assigned transfers" ON public.airport_transfers
  FOR UPDATE TO authenticated
  USING (
    public.role_is_active(auth.uid(), ARRAY['driver']::public.app_role[])
    AND EXISTS (
      SELECT 1 FROM public.work_assignments wa
      WHERE wa.transfer_id = airport_transfers.id
        AND wa.assignee_id = auth.uid()
        AND wa.kind = 'driver'
    )
  )
  WITH CHECK (
    public.role_is_active(auth.uid(), ARRAY['driver']::public.app_role[])
    AND EXISTS (
      SELECT 1 FROM public.work_assignments wa
      WHERE wa.transfer_id = airport_transfers.id
        AND wa.assignee_id = auth.uid()
        AND wa.kind = 'driver'
    )
  );

CREATE POLICY "Assignees read work" ON public.work_assignments
  FOR SELECT TO authenticated
  USING (
    assignee_id = auth.uid()
    OR public.role_is_active(auth.uid(), ARRAY['super_admin', 'admin', 'manager', 'operations', 'support']::public.app_role[])
  );

CREATE POLICY "Housekeeping update readiness" ON public.work_assignments
  FOR UPDATE TO authenticated
  USING (
    assignee_id = auth.uid()
    AND kind = 'housekeeping'
    AND public.role_is_active(auth.uid(), ARRAY['housekeeping']::public.app_role[])
  )
  WITH CHECK (
    assignee_id = auth.uid()
    AND kind = 'housekeeping'
    AND public.role_is_active(auth.uid(), ARRAY['housekeeping']::public.app_role[])
  );

DROP POLICY IF EXISTS "Users read own payments" ON public.payments;
CREATE POLICY "Users read own payments" ON public.payments
  FOR SELECT TO authenticated
  USING (
    user_id = auth.uid()
    OR public.role_is_active(auth.uid(), ARRAY['super_admin', 'admin', 'finance', 'manager']::public.app_role[])
  );

DROP POLICY IF EXISTS "Users create own payments" ON public.payments;
CREATE POLICY "Users create own payments" ON public.payments
  FOR INSERT TO authenticated
  WITH CHECK (
    (
      user_id = auth.uid()
      AND status = 'pending'
      AND reviewed_by IS NULL
      AND reviewed_at IS NULL
    )
    OR public.role_is_active(auth.uid(), ARRAY['super_admin', 'admin', 'finance']::public.app_role[])
  );

DROP POLICY IF EXISTS "Users upload own proof" ON public.payments;
CREATE POLICY "Users upload own proof" ON public.payments
  FOR UPDATE TO authenticated
  USING (user_id = auth.uid() AND status IN ('pending', 'rejected'))
  WITH CHECK (user_id = auth.uid() AND status IN ('pending', 'rejected'));

DROP POLICY IF EXISTS "Staff manage payments" ON public.payments;
CREATE POLICY "Finance manage payments" ON public.payments
  FOR UPDATE TO authenticated
  USING (public.role_is_active(auth.uid(), ARRAY['super_admin', 'admin', 'finance']::public.app_role[]))
  WITH CHECK (public.role_is_active(auth.uid(), ARRAY['super_admin', 'admin', 'finance']::public.app_role[]));

CREATE POLICY "Finance delete payments" ON public.payments
  FOR DELETE TO authenticated
  USING (public.role_is_active(auth.uid(), ARRAY['super_admin', 'admin', 'finance']::public.app_role[]));

DROP POLICY IF EXISTS "Staff read documents" ON public.documents;
CREATE POLICY "Relevant staff read documents" ON public.documents
  FOR SELECT TO authenticated
  USING (public.role_is_active(auth.uid(), ARRAY['super_admin', 'admin', 'finance', 'support', 'operations']::public.app_role[]));

DROP POLICY IF EXISTS "Staff manage notifications" ON public.notifications;
CREATE POLICY "Administrators manage notifications" ON public.notifications
  FOR ALL TO authenticated
  USING (public.role_is_active(auth.uid(), ARRAY['super_admin', 'admin']::public.app_role[]))
  WITH CHECK (public.role_is_active(auth.uid(), ARRAY['super_admin', 'admin']::public.app_role[]));

CREATE POLICY "Support notify conversation customers" ON public.notifications
  FOR INSERT TO authenticated
  WITH CHECK (
    public.role_is_active(auth.uid(), ARRAY['support']::public.app_role[])
    AND EXISTS (
      SELECT 1 FROM public.conversations c
      WHERE c.user_id = notifications.user_id
    )
  );

DROP POLICY IF EXISTS "Users read own conversations" ON public.conversations;
CREATE POLICY "Users read own conversations" ON public.conversations
  FOR SELECT TO authenticated
  USING (
    user_id = auth.uid()
    OR public.role_is_active(auth.uid(), ARRAY['super_admin', 'admin', 'support', 'operations', 'manager']::public.app_role[])
  );

DROP POLICY IF EXISTS "Participants update conversations" ON public.conversations;
CREATE POLICY "Participants update conversations" ON public.conversations
  FOR UPDATE TO authenticated
  USING (
    user_id = auth.uid()
    OR public.role_is_active(auth.uid(), ARRAY['super_admin', 'admin', 'support']::public.app_role[])
  )
  WITH CHECK (
    user_id = auth.uid()
    OR public.role_is_active(auth.uid(), ARRAY['super_admin', 'admin', 'support']::public.app_role[])
  );

DROP POLICY IF EXISTS "Participants read messages" ON public.messages;
CREATE POLICY "Participants read messages" ON public.messages
  FOR SELECT TO authenticated
  USING (
    EXISTS (
      SELECT 1 FROM public.conversations c
      WHERE c.id = conversation_id
        AND (
          c.user_id = auth.uid()
          OR public.role_is_active(auth.uid(), ARRAY['super_admin', 'admin', 'support', 'operations', 'manager']::public.app_role[])
        )
    )
  );

DROP POLICY IF EXISTS "Participants send messages" ON public.messages;
CREATE POLICY "Participants send messages" ON public.messages
  FOR INSERT TO authenticated
  WITH CHECK (
    sender_id = auth.uid()
    AND EXISTS (
      SELECT 1 FROM public.conversations c
      WHERE c.id = conversation_id
        AND (
          c.user_id = auth.uid()
          OR public.role_is_active(auth.uid(), ARRAY['super_admin', 'admin', 'support']::public.app_role[])
        )
    )
  );

DROP POLICY IF EXISTS "Participants update messages" ON public.messages;
CREATE POLICY "Participants update messages" ON public.messages
  FOR UPDATE TO authenticated
  USING (
    EXISTS (
      SELECT 1 FROM public.conversations c
      WHERE c.id = conversation_id
        AND (
          c.user_id = auth.uid()
          OR public.role_is_active(auth.uid(), ARRAY['super_admin', 'admin', 'support', 'operations', 'manager']::public.app_role[])
        )
    )
  )
  WITH CHECK (
    EXISTS (
      SELECT 1 FROM public.conversations c
      WHERE c.id = conversation_id
        AND (
          c.user_id = auth.uid()
          OR public.role_is_active(auth.uid(), ARRAY['super_admin', 'admin', 'support', 'operations', 'manager']::public.app_role[])
        )
    )
  );

DROP POLICY IF EXISTS "Staff read reviews" ON public.reviews;
CREATE POLICY "Staff read reviews" ON public.reviews
  FOR SELECT TO authenticated
  USING (public.role_is_active(auth.uid(), ARRAY['super_admin', 'admin', 'manager', 'support']::public.app_role[]));

DROP POLICY IF EXISTS "Users read own activity" ON public.activity_events;
CREATE POLICY "Users read own activity" ON public.activity_events
  FOR SELECT TO authenticated
  USING (
    user_id = auth.uid()
    OR public.role_is_active(auth.uid(), ARRAY['super_admin', 'admin', 'manager', 'operations', 'support']::public.app_role[])
  );

DROP POLICY IF EXISTS "Users read own requests" ON public.service_requests;
CREATE POLICY "Users read own requests" ON public.service_requests
  FOR SELECT TO authenticated
  USING (
    user_id = auth.uid()
    OR public.role_is_active(auth.uid(), ARRAY['super_admin', 'admin', 'manager', 'operations', 'support', 'finance']::public.app_role[])
  );

DROP POLICY IF EXISTS "Staff manage requests" ON public.service_requests;
CREATE POLICY "Operations manage requests" ON public.service_requests
  FOR UPDATE TO authenticated
  USING (public.role_is_active(auth.uid(), ARRAY['super_admin', 'admin', 'manager', 'operations']::public.app_role[]))
  WITH CHECK (public.role_is_active(auth.uid(), ARRAY['super_admin', 'admin', 'manager', 'operations']::public.app_role[]));

DROP POLICY IF EXISTS "Staff delete requests" ON public.service_requests;
CREATE POLICY "Super admin deletes requests" ON public.service_requests
  FOR DELETE TO authenticated
  USING (public.role_is_active(auth.uid(), ARRAY['super_admin']::public.app_role[]));

DROP POLICY IF EXISTS "Staff manage blackouts" ON public.apartment_blackouts;
CREATE POLICY "Operations manage blackouts" ON public.apartment_blackouts
  FOR INSERT TO authenticated
  WITH CHECK (public.role_is_active(auth.uid(), ARRAY['super_admin', 'admin', 'manager', 'operations']::public.app_role[]));
CREATE POLICY "Operations update blackouts" ON public.apartment_blackouts
  FOR UPDATE TO authenticated
  USING (public.role_is_active(auth.uid(), ARRAY['super_admin', 'admin', 'manager', 'operations']::public.app_role[]))
  WITH CHECK (public.role_is_active(auth.uid(), ARRAY['super_admin', 'admin', 'manager', 'operations']::public.app_role[]));
CREATE POLICY "Administrators delete blackouts" ON public.apartment_blackouts
  FOR DELETE TO authenticated
  USING (public.role_is_active(auth.uid(), ARRAY['super_admin', 'admin']::public.app_role[]));

DROP POLICY IF EXISTS "Staff manage vehicle maintenance" ON public.vehicle_maintenance;
CREATE POLICY "Finance read vehicle maintenance" ON public.vehicle_maintenance
  FOR SELECT TO authenticated
  USING (public.role_is_active(auth.uid(), ARRAY['super_admin', 'admin', 'manager', 'operations', 'finance']::public.app_role[]));
CREATE POLICY "Operations manage vehicle maintenance" ON public.vehicle_maintenance
  FOR INSERT TO authenticated
  WITH CHECK (public.role_is_active(auth.uid(), ARRAY['super_admin', 'admin', 'manager', 'operations']::public.app_role[]));
CREATE POLICY "Operations update vehicle maintenance" ON public.vehicle_maintenance
  FOR UPDATE TO authenticated
  USING (public.role_is_active(auth.uid(), ARRAY['super_admin', 'admin', 'manager', 'operations']::public.app_role[]))
  WITH CHECK (public.role_is_active(auth.uid(), ARRAY['super_admin', 'admin', 'manager', 'operations']::public.app_role[]));
CREATE POLICY "Administrators delete vehicle maintenance" ON public.vehicle_maintenance
  FOR DELETE TO authenticated
  USING (public.role_is_active(auth.uid(), ARRAY['super_admin', 'admin']::public.app_role[]));

DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM pg_namespace WHERE nspname = 'storage') THEN
    DROP POLICY IF EXISTS "Staff read payment proofs" ON storage.objects;
    CREATE POLICY "Finance read payment proofs" ON storage.objects
      FOR SELECT TO authenticated
      USING (
        bucket_id = 'payment-proofs'
        AND public.role_is_active(auth.uid(), ARRAY['super_admin', 'admin', 'finance']::public.app_role[])
      );
    DROP POLICY IF EXISTS "Staff read customer documents" ON storage.objects;
    CREATE POLICY "Relevant staff read customer documents" ON storage.objects
      FOR SELECT TO authenticated
      USING (
        bucket_id = 'customer-documents'
        AND public.role_is_active(auth.uid(), ARRAY['super_admin', 'admin', 'finance', 'support', 'operations']::public.app_role[])
      );
    DROP POLICY IF EXISTS "Staff manage apartment images" ON storage.objects;
    CREATE POLICY "Operations manage apartment images" ON storage.objects
      FOR ALL TO authenticated
      USING (
        bucket_id = 'apartment-images'
        AND public.role_is_active(auth.uid(), ARRAY['super_admin', 'admin', 'manager', 'operations']::public.app_role[])
      )
      WITH CHECK (
        bucket_id = 'apartment-images'
        AND public.role_is_active(auth.uid(), ARRAY['super_admin', 'admin', 'manager', 'operations']::public.app_role[])
      );
    DROP POLICY IF EXISTS "Staff manage vehicle images" ON storage.objects;
    CREATE POLICY "Operations manage vehicle images" ON storage.objects
      FOR ALL TO authenticated
      USING (
        bucket_id = 'vehicle-images'
        AND public.role_is_active(auth.uid(), ARRAY['super_admin', 'admin', 'manager', 'operations']::public.app_role[])
      )
      WITH CHECK (
        bucket_id = 'vehicle-images'
        AND public.role_is_active(auth.uid(), ARRAY['super_admin', 'admin', 'manager', 'operations']::public.app_role[])
      );
  END IF;
END $$;

DO $$
BEGIN
  BEGIN
    ALTER PUBLICATION supabase_realtime ADD TABLE public.employee_profiles;
  EXCEPTION WHEN duplicate_object OR undefined_object THEN NULL;
  END;
  BEGIN
    ALTER PUBLICATION supabase_realtime ADD TABLE public.work_assignments;
  EXCEPTION WHEN duplicate_object OR undefined_object THEN NULL;
  END;
  BEGIN
    ALTER PUBLICATION supabase_realtime ADD TABLE public.booking_notes;
  EXCEPTION WHEN duplicate_object OR undefined_object THEN NULL;
  END;
END $$;
