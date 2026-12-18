-- Customer account controls for the admin Customers page.
-- Profiles, roles, bookings, payments and cargo stay in their existing tables.
-- Closing an account keeps those records. It does not delete the auth user,
-- because bookings and payments are removed when that user row is deleted.

CREATE OR REPLACE FUNCTION public.account_is_open(_user_id uuid)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT COALESCE((SELECT status FROM public.profiles WHERE id = _user_id), 'active') = 'active';
$$;

CREATE OR REPLACE FUNCTION public.customer_staff_roles()
RETURNS public.app_role[]
LANGUAGE sql
IMMUTABLE
AS $$
  SELECT ARRAY['super_admin', 'admin', 'manager', 'driver', 'housekeeping', 'support', 'finance', 'operations']::public.app_role[];
$$;

CREATE OR REPLACE FUNCTION public.is_customer_record(_user_id uuid)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT EXISTS (
    SELECT 1 FROM public.user_roles
    WHERE user_id = _user_id AND role = 'customer'
  )
  AND NOT public.has_any_role(_user_id, public.customer_staff_roles());
$$;

CREATE OR REPLACE FUNCTION public.guard_profile_sensitive_columns()
RETURNS TRIGGER
LANGUAGE plpgsql
SET search_path = public
AS $$
BEGIN
  IF auth.uid() IS NULL THEN
    RETURN NEW;
  END IF;
  IF NEW.email IS DISTINCT FROM OLD.email
     OR NEW.status IS DISTINCT FROM OLD.status
     OR NEW.is_verified IS DISTINCT FROM OLD.is_verified
     OR NEW.id IS DISTINCT FROM OLD.id THEN
    IF NOT public.role_is_active(auth.uid(), ARRAY['super_admin']::public.app_role[]) THEN
      RAISE EXCEPTION 'You cannot change account status or sign-in details.';
    END IF;
  END IF;
  IF auth.uid() = OLD.id THEN
    RETURN NEW;
  END IF;
  IF public.role_is_active(auth.uid(), ARRAY['super_admin', 'admin']::public.app_role[]) THEN
    RETURN NEW;
  END IF;
  RETURN NEW;
END;
$$;

CREATE OR REPLACE FUNCTION public.guard_open_customer_account()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  IF auth.uid() IS NULL OR NEW.user_id IS DISTINCT FROM auth.uid() THEN
    RETURN NEW;
  END IF;
  IF public.has_any_role(auth.uid(), public.customer_staff_roles()) THEN
    RETURN NEW;
  END IF;
  IF NOT public.account_is_open(auth.uid()) THEN
    RAISE EXCEPTION 'This account is closed.';
  END IF;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS guard_open_customer_account_bookings ON public.bookings;
CREATE TRIGGER guard_open_customer_account_bookings
  BEFORE INSERT ON public.bookings
  FOR EACH ROW EXECUTE FUNCTION public.guard_open_customer_account();

DROP TRIGGER IF EXISTS guard_open_customer_account_payments ON public.payments;
CREATE TRIGGER guard_open_customer_account_payments
  BEFORE INSERT ON public.payments
  FOR EACH ROW EXECUTE FUNCTION public.guard_open_customer_account();

DROP TRIGGER IF EXISTS guard_open_customer_account_requests ON public.service_requests;
CREATE TRIGGER guard_open_customer_account_requests
  BEFORE INSERT ON public.service_requests
  FOR EACH ROW EXECUTE FUNCTION public.guard_open_customer_account();

DROP TRIGGER IF EXISTS guard_open_customer_account_conversations ON public.conversations;
CREATE TRIGGER guard_open_customer_account_conversations
  BEFORE INSERT ON public.conversations
  FOR EACH ROW EXECUTE FUNCTION public.guard_open_customer_account();

CREATE OR REPLACE FUNCTION public.audit_customer_profile()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_action text;
  v_reason text := NULLIF(btrim(COALESCE(current_setting('bks.customer_reason', true), '')), '');
BEGIN
  IF NEW.status IS DISTINCT FROM OLD.status AND NEW.status = 'suspended' THEN
    v_action := 'profiles.suspended';
  ELSIF NEW.status = 'active' AND OLD.status = 'suspended' THEN
    v_action := 'profiles.reactivated';
  ELSIF NEW.status = 'anonymised' AND OLD.status IS DISTINCT FROM 'anonymised' THEN
    v_action := 'profiles.anonymised';
  ELSIF NEW.full_name IS DISTINCT FROM OLD.full_name
     OR NEW.phone IS DISTINCT FROM OLD.phone
     OR NEW.email IS DISTINCT FROM OLD.email THEN
    v_action := 'profiles.updated';
  ELSE
    RETURN NEW;
  END IF;

  INSERT INTO public.audit_logs (actor_id, actor_email, action, entity_type, entity_id, details)
  VALUES (
    auth.uid(),
    (SELECT email FROM public.profiles WHERE id = auth.uid()),
    v_action,
    'profiles',
    NEW.id::text,
    jsonb_build_object('reason', v_reason, 'before', to_jsonb(OLD), 'after', to_jsonb(NEW))
  );
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS audit_customer_profile_trg ON public.profiles;
CREATE TRIGGER audit_customer_profile_trg
  AFTER UPDATE ON public.profiles
  FOR EACH ROW EXECUTE FUNCTION public.audit_customer_profile();

CREATE OR REPLACE FUNCTION public.require_customer_reader()
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  IF auth.uid() IS NULL
     OR NOT public.role_is_active(
       auth.uid(),
       ARRAY['super_admin', 'admin', 'manager', 'finance', 'operations', 'support']::public.app_role[]
     ) THEN
    RAISE EXCEPTION 'You cannot view the customer directory.';
  END IF;
END;
$$;

CREATE OR REPLACE FUNCTION public.require_customer_manager()
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  IF auth.uid() IS NULL
     OR NOT public.role_is_active(auth.uid(), ARRAY['super_admin']::public.app_role[]) THEN
    RAISE EXCEPTION 'Only the Super Administrator can change a customer account.';
  END IF;
END;
$$;

CREATE OR REPLACE FUNCTION public.require_customer_target(_customer_id uuid)
RETURNS public.profiles
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  row public.profiles;
BEGIN
  SELECT * INTO row FROM public.profiles WHERE id = _customer_id;
  IF row.id IS NULL OR NOT public.is_customer_record(_customer_id) THEN
    RAISE EXCEPTION 'That account is not a customer record.';
  END IF;
  IF lower(row.email) = 'zimdav02@gmail.com' THEN
    RAISE EXCEPTION 'The Super Administrator account cannot be changed here.';
  END IF;
  RETURN row;
END;
$$;

CREATE OR REPLACE FUNCTION public.list_customer_directory()
RETURNS TABLE (
  id uuid,
  full_name text,
  email text,
  phone text,
  status text,
  created_at timestamptz,
  booking_count integer,
  latest_booking_at timestamptz,
  active_bookings integer,
  completed_bookings integer,
  pending_bookings integer
)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  PERFORM public.require_customer_reader();
  RETURN QUERY
  SELECT
    profile.id,
    profile.full_name,
    profile.email,
    profile.phone,
    profile.status,
    profile.created_at,
    COUNT(booking.id)::integer,
    MAX(booking.created_at),
    COUNT(booking.id) FILTER (WHERE booking.status IN ('approved', 'in_progress'))::integer,
    COUNT(booking.id) FILTER (WHERE booking.status = 'completed')::integer,
    COUNT(booking.id) FILTER (WHERE booking.status = 'pending')::integer
  FROM public.profiles profile
  LEFT JOIN public.bookings booking ON booking.user_id = profile.id
  WHERE public.is_customer_record(profile.id)
  GROUP BY profile.id
  ORDER BY profile.created_at DESC;
END;
$$;

CREATE OR REPLACE FUNCTION public.note_customer_profile_view(_customer_id uuid)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  PERFORM public.require_customer_reader();
  PERFORM public.require_customer_target(_customer_id);
  INSERT INTO public.audit_logs (actor_id, actor_email, action, entity_type, entity_id, details)
  VALUES (
    auth.uid(),
    (SELECT email FROM public.profiles WHERE id = auth.uid()),
    'profiles.viewed',
    'profiles',
    _customer_id::text,
    jsonb_build_object('customer_id', _customer_id)
  );
END;
$$;

CREATE OR REPLACE FUNCTION public.update_customer_profile(
  _customer_id uuid,
  _full_name text,
  _phone text
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  row public.profiles;
BEGIN
  PERFORM public.require_customer_manager();
  row := public.require_customer_target(_customer_id);
  IF row.status = 'anonymised' THEN
    RAISE EXCEPTION 'A removed customer profile cannot be edited.';
  END IF;
  IF NULLIF(btrim(COALESCE(_full_name, '')), '') IS NULL THEN
    RAISE EXCEPTION 'A customer name is required.';
  END IF;
  UPDATE public.profiles
  SET
    full_name = btrim(_full_name),
    phone = NULLIF(btrim(COALESCE(_phone, '')), '')
  WHERE id = _customer_id
  RETURNING * INTO row;
  RETURN jsonb_build_object('id', row.id, 'full_name', row.full_name, 'phone', row.phone, 'status', row.status);
END;
$$;

CREATE OR REPLACE FUNCTION public.set_customer_account_status(
  _customer_id uuid,
  _status text,
  _reason text
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  row public.profiles;
BEGIN
  PERFORM public.require_customer_manager();
  row := public.require_customer_target(_customer_id);
  IF _status NOT IN ('active', 'suspended') THEN
    RAISE EXCEPTION 'Unknown customer account status.';
  END IF;
  IF row.status = 'anonymised' THEN
    RAISE EXCEPTION 'A removed customer account cannot be reactivated.';
  END IF;
  IF _status = 'suspended' AND NULLIF(btrim(COALESCE(_reason, '')), '') IS NULL THEN
    RAISE EXCEPTION 'Record why this account is being suspended.';
  END IF;
  IF _status = row.status THEN
    RETURN jsonb_build_object('id', row.id, 'status', row.status);
  END IF;
  PERFORM set_config('bks.customer_reason', COALESCE(_reason, ''), true);
  UPDATE public.profiles SET status = _status WHERE id = _customer_id RETURNING * INTO row;
  RETURN jsonb_build_object('id', row.id, 'status', row.status);
END;
$$;

CREATE OR REPLACE FUNCTION public.anonymise_customer_account(
  _customer_id uuid,
  _reason text
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  row public.profiles;
BEGIN
  PERFORM public.require_customer_manager();
  row := public.require_customer_target(_customer_id);
  IF row.status = 'anonymised' THEN
    RETURN jsonb_build_object('id', row.id, 'status', row.status);
  END IF;
  IF NULLIF(btrim(COALESCE(_reason, '')), '') IS NULL THEN
    RAISE EXCEPTION 'Record why this account is being closed.';
  END IF;
  PERFORM set_config('bks.customer_reason', _reason, true);
  UPDATE public.profiles
  SET
    status = 'anonymised',
    full_name = 'Removed customer',
    phone = NULL,
    avatar_url = NULL,
    email = 'removed+' || left(replace(row.id::text, '-', ''), 12) || '@invalid.bks'
  WHERE id = row.id
  RETURNING * INTO row;
  RETURN jsonb_build_object('id', row.id, 'status', row.status, 'email', row.email);
END;
$$;

REVOKE ALL ON FUNCTION public.account_is_open(uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.customer_staff_roles() FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.is_customer_record(uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.guard_open_customer_account() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.audit_customer_profile() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.require_customer_reader() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.require_customer_manager() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.require_customer_target(uuid) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.list_customer_directory() FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.note_customer_profile_view(uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.update_customer_profile(uuid, text, text) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.set_customer_account_status(uuid, text, text) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.anonymise_customer_account(uuid, text) FROM PUBLIC, anon;

GRANT EXECUTE ON FUNCTION public.list_customer_directory() TO authenticated;
GRANT EXECUTE ON FUNCTION public.note_customer_profile_view(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.update_customer_profile(uuid, text, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.set_customer_account_status(uuid, text, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.anonymise_customer_account(uuid, text) TO authenticated;

DROP POLICY IF EXISTS "Staff read customer audit" ON public.audit_logs;
CREATE POLICY "Staff read customer audit" ON public.audit_logs
  FOR SELECT TO authenticated
  USING (
    entity_type = 'profiles'
    AND public.role_is_active(
      auth.uid(),
      ARRAY['manager', 'operations', 'support', 'finance']::public.app_role[]
    )
  );
