-- Admin airport-transfer workflow on the existing airport_transfers table.
-- Adds one status column and secure operations. It does not change payment rules
-- or the designated Super Admin functions.

ALTER TABLE public.airport_transfers
  ADD COLUMN IF NOT EXISTS ops_status text;

UPDATE public.airport_transfers AS transfer
SET ops_status = CASE
  WHEN booking.status = 'cancelled' THEN 'cancelled'
  WHEN transfer.stage = 'completed' OR booking.status = 'completed' THEN 'completed'
  WHEN transfer.stage IN ('driver_en_route', 'driver_waiting', 'picked_up') THEN 'in_progress'
  WHEN transfer.stage = 'driver_assigned'
       OR (transfer.vehicle_id IS NOT NULL AND NULLIF(btrim(transfer.driver_name), '') IS NOT NULL)
    THEN 'assigned'
  WHEN booking.status = 'pending' THEN 'pending'
  WHEN booking.status IN ('approved', 'in_progress')
       AND (transfer.vehicle_id IS NULL OR NULLIF(btrim(transfer.driver_name), '') IS NULL)
    THEN 'awaiting_assignment'
  WHEN booking.status IN ('approved', 'in_progress') THEN 'confirmed'
  ELSE 'pending'
END
FROM public.bookings AS booking
WHERE booking.id = transfer.booking_id
  AND transfer.ops_status IS NULL;

UPDATE public.airport_transfers
SET ops_status = 'pending'
WHERE ops_status IS NULL;

ALTER TABLE public.airport_transfers
  ALTER COLUMN ops_status SET DEFAULT 'pending';

ALTER TABLE public.airport_transfers
  ALTER COLUMN ops_status SET NOT NULL;

ALTER TABLE public.airport_transfers
  DROP CONSTRAINT IF EXISTS airport_transfers_ops_status_check;

ALTER TABLE public.airport_transfers
  ADD CONSTRAINT airport_transfers_ops_status_check
  CHECK (ops_status IN (
    'pending',
    'confirmed',
    'awaiting_assignment',
    'assigned',
    'in_progress',
    'completed',
    'cancelled'
  ));

CREATE OR REPLACE FUNCTION public.transfer_status_change_allowed(
  _from text,
  _to text,
  _stage public.transfer_stage
)
RETURNS boolean
LANGUAGE sql
IMMUTABLE
AS $$
  SELECT _from = _to
    OR (
      _from NOT IN ('completed', 'cancelled')
      AND _to = 'cancelled'
    )
    OR (_from = 'pending' AND _to = 'confirmed')
    OR (_from = 'confirmed' AND _to IN ('awaiting_assignment', 'assigned', 'cancelled'))
    OR (_from = 'awaiting_assignment' AND _to IN ('assigned', 'confirmed'))
    OR (_from = 'assigned' AND _to IN ('in_progress', 'awaiting_assignment'))
    OR (_from = 'in_progress' AND _to = 'completed')
    OR (
      _to = 'in_progress'
      AND _stage IN ('driver_en_route', 'driver_waiting', 'picked_up')
      AND _from NOT IN ('completed', 'cancelled')
    )
    OR (
      _to = 'completed'
      AND _stage = 'completed'
      AND _from <> 'cancelled'
    );
$$;

REVOKE ALL ON FUNCTION public.transfer_status_change_allowed(text, text, public.transfer_stage) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.transfer_status_change_allowed(text, text, public.transfer_stage) TO authenticated;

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
     OR NEW.emergency_contact IS DISTINCT FROM OLD.emergency_contact
     OR NEW.ops_status IS DISTINCT FROM OLD.ops_status THEN
    RAISE EXCEPTION 'You can only update the stage of an assigned transfer.';
  END IF;
  IF NEW.stage IN ('driver_en_route', 'driver_waiting', 'picked_up')
     AND OLD.ops_status NOT IN ('completed', 'cancelled') THEN
    NEW.ops_status := 'in_progress';
  ELSIF NEW.stage = 'completed' AND OLD.ops_status <> 'cancelled' THEN
    NEW.ops_status := 'completed';
  END IF;
  RETURN NEW;
END;
$$;

CREATE OR REPLACE FUNCTION public.guard_transfer_workflow()
RETURNS TRIGGER
LANGUAGE plpgsql
SET search_path = public
AS $$
BEGIN
  IF NEW.ops_status IS NOT DISTINCT FROM OLD.ops_status THEN
    RETURN NEW;
  END IF;
  IF NOT public.transfer_status_change_allowed(OLD.ops_status, NEW.ops_status, NEW.stage) THEN
    RAISE EXCEPTION 'That transfer status change is not allowed.';
  END IF;
  IF NEW.ops_status = 'assigned'
     AND (
       NEW.vehicle_id IS NULL
       OR NULLIF(btrim(NEW.driver_name), '') IS NULL
     ) THEN
    RAISE EXCEPTION 'Assign a driver and a vehicle before marking the transfer assigned.';
  END IF;
  IF NEW.ops_status = 'in_progress'
     AND NEW.stage IN ('flight_scheduled', 'driver_assigned') THEN
    NEW.stage := 'driver_en_route';
  ELSIF NEW.ops_status = 'completed' THEN
    NEW.stage := 'completed';
  ELSIF NEW.ops_status = 'assigned' AND NEW.stage = 'flight_scheduled' THEN
    NEW.stage := 'driver_assigned';
  END IF;

  IF NEW.ops_status = 'cancelled' THEN
    UPDATE public.bookings
    SET status = 'cancelled'
    WHERE id = NEW.booking_id
      AND status <> 'cancelled';
  ELSIF NEW.ops_status IN ('confirmed', 'awaiting_assignment', 'assigned', 'in_progress') THEN
    UPDATE public.bookings
    SET status = 'approved'
    WHERE id = NEW.booking_id
      AND status = 'pending';
  ELSIF NEW.ops_status = 'completed' THEN
    UPDATE public.bookings
    SET status = 'completed'
    WHERE id = NEW.booking_id
      AND status <> 'cancelled';
  END IF;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS guard_transfer_workflow_trg ON public.airport_transfers;
CREATE TRIGGER guard_transfer_workflow_trg
  BEFORE UPDATE ON public.airport_transfers
  FOR EACH ROW EXECUTE FUNCTION public.guard_transfer_workflow();

CREATE OR REPLACE FUNCTION public.guard_transfer_delete()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  IF auth.uid() IS NOT NULL
     AND NOT public.role_is_active(auth.uid(), ARRAY['super_admin', 'admin']::public.app_role[]) THEN
    RAISE EXCEPTION 'Only an administrator can delete a transfer.';
  END IF;
  INSERT INTO public.audit_logs (actor_id, actor_email, action, entity_type, entity_id, details)
  VALUES (
    auth.uid(),
    (SELECT email FROM public.profiles WHERE id = auth.uid()),
    'airport_transfers.deleted',
    'airport_transfers',
    OLD.id::text,
    jsonb_build_object(
      'before', jsonb_build_object(
        'ops_status', OLD.ops_status,
        'stage', OLD.stage,
        'flight_number', OLD.flight_number,
        'vehicle_id', OLD.vehicle_id,
        'driver_name', OLD.driver_name
      )
    )
  );
  RETURN OLD;
END;
$$;

DROP TRIGGER IF EXISTS guard_transfer_delete_trg ON public.airport_transfers;
CREATE TRIGGER guard_transfer_delete_trg
  BEFORE DELETE ON public.airport_transfers
  FOR EACH ROW EXECUTE FUNCTION public.guard_transfer_delete();

CREATE OR REPLACE FUNCTION public.log_row_audit()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_action text;
  v_old text;
  v_new text;
  v_details jsonb;
BEGIN
  v_new := concat_ws('|',
    to_jsonb(NEW)->>'status',
    to_jsonb(NEW)->>'stage',
    to_jsonb(NEW)->>'ops_status',
    to_jsonb(NEW)->>'driver_name',
    to_jsonb(NEW)->>'vehicle_id',
    to_jsonb(NEW)->>'pickup_location',
    to_jsonb(NEW)->>'airport',
    to_jsonb(NEW)->>'flight_number',
    to_jsonb(NEW)->>'arrival_at'
  );
  IF TG_OP = 'INSERT' THEN
    v_action := TG_TABLE_NAME || '.created';
    v_details := jsonb_build_object('after', to_jsonb(NEW));
  ELSE
    v_old := concat_ws('|',
      to_jsonb(OLD)->>'status',
      to_jsonb(OLD)->>'stage',
      to_jsonb(OLD)->>'ops_status',
      to_jsonb(OLD)->>'driver_name',
      to_jsonb(OLD)->>'vehicle_id',
      to_jsonb(OLD)->>'pickup_location',
      to_jsonb(OLD)->>'airport',
      to_jsonb(OLD)->>'flight_number',
      to_jsonb(OLD)->>'arrival_at'
    );
    IF v_old IS NOT DISTINCT FROM v_new THEN
      RETURN NEW;
    END IF;
    IF to_jsonb(OLD)->>'status' IS DISTINCT FROM to_jsonb(NEW)->>'status'
       OR to_jsonb(OLD)->>'stage' IS DISTINCT FROM to_jsonb(NEW)->>'stage'
       OR to_jsonb(OLD)->>'ops_status' IS DISTINCT FROM to_jsonb(NEW)->>'ops_status' THEN
      v_action := TG_TABLE_NAME || '.status_changed';
    ELSIF to_jsonb(OLD)->>'driver_name' IS DISTINCT FROM to_jsonb(NEW)->>'driver_name'
       OR to_jsonb(OLD)->>'vehicle_id' IS DISTINCT FROM to_jsonb(NEW)->>'vehicle_id' THEN
      v_action := TG_TABLE_NAME || '.assignment_changed';
    ELSE
      v_action := TG_TABLE_NAME || '.updated';
    END IF;
    v_details := jsonb_build_object('before', to_jsonb(OLD), 'after', to_jsonb(NEW));
  END IF;

  INSERT INTO public.audit_logs (actor_id, actor_email, action, entity_type, entity_id, details)
  VALUES (
    auth.uid(),
    (SELECT email FROM public.profiles WHERE id = auth.uid()),
    v_action,
    TG_TABLE_NAME,
    to_jsonb(NEW)->>'id',
    v_details
  );
  RETURN NEW;
END;
$$;

CREATE OR REPLACE FUNCTION public.transfer_actor_allowed()
RETURNS boolean
LANGUAGE sql
STABLE
AS $$
  SELECT public.role_is_active(
    auth.uid(),
    ARRAY['super_admin', 'admin', 'manager', 'operations']::public.app_role[]
  );
$$;

CREATE OR REPLACE FUNCTION public.set_airport_transfer_status(
  _transfer_id uuid,
  _status text
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  row public.airport_transfers;
BEGIN
  IF auth.uid() IS NULL OR NOT public.transfer_actor_allowed() THEN
    RAISE EXCEPTION 'You cannot change this transfer.';
  END IF;
  IF _status NOT IN (
    'pending', 'confirmed', 'awaiting_assignment', 'assigned', 'in_progress', 'completed', 'cancelled'
  ) THEN
    RAISE EXCEPTION 'Unknown transfer status.';
  END IF;
  SELECT * INTO row FROM public.airport_transfers WHERE id = _transfer_id;
  IF row.id IS NULL THEN
    RAISE EXCEPTION 'That transfer was not found.';
  END IF;
  UPDATE public.airport_transfers
  SET ops_status = _status
  WHERE id = _transfer_id
  RETURNING * INTO row;
  RETURN jsonb_build_object('id', row.id, 'ops_status', row.ops_status, 'stage', row.stage);
END;
$$;

CREATE OR REPLACE FUNCTION public.update_airport_transfer(
  _transfer_id uuid,
  _pickup text,
  _airport text,
  _flight_number text,
  _arrival timestamp,
  _emergency_contact text,
  _destination text,
  _passengers integer
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  row public.airport_transfers;
  service public.booking_services;
  next_details jsonb;
BEGIN
  IF auth.uid() IS NULL OR NOT public.transfer_actor_allowed() THEN
    RAISE EXCEPTION 'You cannot change this transfer.';
  END IF;
  IF _passengers IS NOT NULL AND (_passengers < 1 OR _passengers > 30) THEN
    RAISE EXCEPTION 'Passengers must be between 1 and 30.';
  END IF;
  SELECT * INTO row FROM public.airport_transfers WHERE id = _transfer_id;
  IF row.id IS NULL THEN
    RAISE EXCEPTION 'That transfer was not found.';
  END IF;
  IF row.ops_status IN ('completed', 'cancelled') THEN
    RAISE EXCEPTION 'A completed or cancelled transfer cannot be edited.';
  END IF;

  UPDATE public.airport_transfers
  SET
    pickup_location = NULLIF(btrim(COALESCE(_pickup, '')), ''),
    airport = NULLIF(btrim(COALESCE(_airport, '')), ''),
    flight_number = NULLIF(btrim(COALESCE(_flight_number, '')), ''),
    arrival_at = CASE WHEN _arrival IS NULL THEN NULL ELSE _arrival AT TIME ZONE 'Africa/Lusaka' END,
    emergency_contact = NULLIF(btrim(COALESCE(_emergency_contact, '')), '')
  WHERE id = _transfer_id
  RETURNING * INTO row;

  SELECT * INTO service
  FROM public.booking_services
  WHERE booking_id = row.booking_id
    AND kind = 'airport_transfer'
  ORDER BY created_at
  LIMIT 1;
  IF service.id IS NOT NULL THEN
    next_details := COALESCE(service.details, '{}'::jsonb);
    next_details := next_details || jsonb_strip_nulls(jsonb_build_object(
      'destination', NULLIF(btrim(COALESCE(_destination, '')), ''),
      'passengers', _passengers
    ));
    UPDATE public.booking_services
    SET details = next_details
    WHERE id = service.id;
  END IF;
  RETURN jsonb_build_object('id', row.id, 'ops_status', row.ops_status);
END;
$$;

CREATE OR REPLACE FUNCTION public.assign_airport_transfer(
  _transfer_id uuid,
  _driver_id uuid,
  _vehicle_id uuid
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  row public.airport_transfers;
  assigned_name text;
  assigned_phone text;
  window_end timestamptz;
  caller_is_manager boolean;
BEGIN
  IF auth.uid() IS NULL OR NOT public.transfer_actor_allowed() THEN
    RAISE EXCEPTION 'You cannot assign this transfer.';
  END IF;
  SELECT * INTO row FROM public.airport_transfers WHERE id = _transfer_id;
  IF row.id IS NULL THEN
    RAISE EXCEPTION 'That transfer was not found.';
  END IF;
  IF row.ops_status IN ('completed', 'cancelled') THEN
    RAISE EXCEPTION 'A completed or cancelled transfer cannot be assigned.';
  END IF;

  caller_is_manager := public.has_role(auth.uid(), 'manager')
    AND NOT public.is_super_admin(auth.uid())
    AND NOT public.has_role(auth.uid(), 'admin');

  IF _driver_id IS NULL THEN
    assigned_name := NULL;
    assigned_phone := NULL;
    DELETE FROM public.work_assignments
    WHERE kind = 'driver' AND transfer_id = _transfer_id;
  ELSE
    IF NOT public.has_role(_driver_id, 'driver')
       OR public.employment_blocks_staff(_driver_id) THEN
      RAISE EXCEPTION 'That person is not an active driver.';
    END IF;
    IF caller_is_manager AND NOT public.same_department(auth.uid(), _driver_id) THEN
      RAISE EXCEPTION 'Managers can assign only within their own department.';
    END IF;
    SELECT full_name, phone INTO assigned_name, assigned_phone
    FROM public.profiles WHERE id = _driver_id;
    IF row.arrival_at IS NOT NULL THEN
      window_end := row.arrival_at + interval '12 hours';
      IF EXISTS (
        SELECT 1
        FROM public.work_assignments assignment
        JOIN public.airport_transfers other ON other.id = assignment.transfer_id
        JOIN public.bookings booking ON booking.id = other.booking_id
        WHERE assignment.kind = 'driver'
          AND assignment.assignee_id = _driver_id
          AND assignment.transfer_id <> _transfer_id
          AND other.stage <> 'completed'
          AND booking.status <> 'cancelled'
          AND other.arrival_at IS NOT NULL
          AND other.arrival_at < window_end
          AND other.arrival_at + interval '12 hours' > row.arrival_at
      ) THEN
        RAISE EXCEPTION 'That driver is already assigned to another transfer at this time.';
      END IF;
    END IF;
    DELETE FROM public.work_assignments
    WHERE kind = 'driver' AND transfer_id = _transfer_id;
    INSERT INTO public.work_assignments (booking_id, transfer_id, assignee_id, kind, created_by)
    VALUES (row.booking_id, _transfer_id, _driver_id, 'driver', auth.uid());
  END IF;

  IF _vehicle_id IS NOT NULL THEN
    IF row.arrival_at IS NULL THEN
      RAISE EXCEPTION 'Set a pickup time before assigning a vehicle.';
    END IF;
    IF public.vehicle_has_conflict(
      _vehicle_id,
      row.arrival_at,
      row.arrival_at + interval '12 hours',
      NULL,
      _transfer_id,
      row.booking_id
    ) THEN
      RAISE EXCEPTION 'This vehicle is already booked for those dates';
    END IF;
  END IF;

  UPDATE public.airport_transfers
  SET
    driver_name = assigned_name,
    driver_phone = assigned_phone,
    vehicle_id = _vehicle_id,
    ops_status = CASE
      WHEN row.ops_status IN ('confirmed', 'awaiting_assignment', 'assigned')
           AND _driver_id IS NOT NULL
           AND _vehicle_id IS NOT NULL
        THEN 'assigned'
      WHEN row.ops_status = 'assigned'
           AND (_driver_id IS NULL OR _vehicle_id IS NULL)
        THEN 'awaiting_assignment'
      ELSE row.ops_status
    END
  WHERE id = _transfer_id
  RETURNING * INTO row;

  RETURN jsonb_build_object(
    'id', row.id,
    'ops_status', row.ops_status,
    'driver_name', row.driver_name,
    'vehicle_id', row.vehicle_id
  );
END;
$$;

REVOKE ALL ON FUNCTION public.set_airport_transfer_status(uuid, text) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.update_airport_transfer(uuid, text, text, text, timestamp, text, text, integer) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.assign_airport_transfer(uuid, uuid, uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.set_airport_transfer_status(uuid, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.update_airport_transfer(uuid, text, text, text, timestamp, text, text, integer) TO authenticated;
GRANT EXECUTE ON FUNCTION public.assign_airport_transfer(uuid, uuid, uuid) TO authenticated;

DROP POLICY IF EXISTS "Operations read transfer audit" ON public.audit_logs;
CREATE POLICY "Operations read transfer audit" ON public.audit_logs
  FOR SELECT TO authenticated
  USING (
    entity_type = 'airport_transfers'
    AND public.role_is_active(auth.uid(), ARRAY['manager', 'operations']::public.app_role[])
  );
