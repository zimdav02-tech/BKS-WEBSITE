-- Notification centre for the existing notifications table.
-- No email provider is configured in this project. Delivery stays in the app.
-- SMS and WhatsApp are not added.

ALTER TABLE public.notifications
  ADD COLUMN IF NOT EXISTS priority TEXT NOT NULL DEFAULT 'normal',
  ADD COLUMN IF NOT EXISTS reference TEXT,
  ADD COLUMN IF NOT EXISTS event_key TEXT,
  ADD COLUMN IF NOT EXISTS expires_at TIMESTAMPTZ,
  ADD COLUMN IF NOT EXISTS created_by UUID,
  ADD COLUMN IF NOT EXISTS kind TEXT NOT NULL DEFAULT 'event';

ALTER TABLE public.notifications DROP CONSTRAINT IF EXISTS notifications_priority_check;
ALTER TABLE public.notifications
  ADD CONSTRAINT notifications_priority_check
  CHECK (priority IN ('low', 'normal', 'high', 'urgent'));

ALTER TABLE public.notifications DROP CONSTRAINT IF EXISTS notifications_kind_check;
ALTER TABLE public.notifications
  ADD CONSTRAINT notifications_kind_check
  CHECK (kind IN ('event', 'announcement'));

ALTER TABLE public.notifications DROP CONSTRAINT IF EXISTS notifications_created_by_fkey;
ALTER TABLE public.notifications
  ADD CONSTRAINT notifications_created_by_fkey
  FOREIGN KEY (created_by) REFERENCES auth.users(id) ON DELETE SET NULL;

CREATE UNIQUE INDEX IF NOT EXISTS notifications_event_once
  ON public.notifications (user_id, event_key)
  WHERE event_key IS NOT NULL;

CREATE INDEX IF NOT EXISTS notifications_user_recent_idx
  ON public.notifications (user_id, created_at DESC);

CREATE TABLE IF NOT EXISTS public.notification_preferences (
  user_id UUID NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  category TEXT NOT NULL,
  enabled BOOLEAN NOT NULL DEFAULT true,
  PRIMARY KEY (user_id, category),
  CONSTRAINT notification_preferences_category_check CHECK (
    category IN ('booking', 'transfer', 'cargo', 'support', 'request', 'announcement', 'general')
  )
);

GRANT SELECT ON public.notification_preferences TO authenticated;
GRANT ALL ON public.notification_preferences TO service_role;
ALTER TABLE public.notification_preferences ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS "Users read own notification preferences" ON public.notification_preferences;
CREATE POLICY "Users read own notification preferences"
  ON public.notification_preferences
  FOR SELECT TO authenticated
  USING (user_id = auth.uid());

-- Owners can read, mark and dismiss their own rows. They cannot insert or rewrite them.
DROP POLICY IF EXISTS "Users manage own notifications" ON public.notifications;
DROP POLICY IF EXISTS "Administrators manage notifications" ON public.notifications;
DROP POLICY IF EXISTS "Support notify conversation customers" ON public.notifications;
DROP POLICY IF EXISTS "Users read own notifications" ON public.notifications;
DROP POLICY IF EXISTS "Users update own notifications" ON public.notifications;
DROP POLICY IF EXISTS "Users dismiss own notifications" ON public.notifications;

CREATE POLICY "Users read own notifications"
  ON public.notifications
  FOR SELECT TO authenticated
  USING (
    user_id = auth.uid()
    AND (expires_at IS NULL OR expires_at > now())
  );

CREATE POLICY "Users update own notifications"
  ON public.notifications
  FOR UPDATE TO authenticated
  USING (user_id = auth.uid())
  WITH CHECK (user_id = auth.uid());

CREATE POLICY "Users dismiss own notifications"
  ON public.notifications
  FOR DELETE TO authenticated
  USING (user_id = auth.uid());

REVOKE INSERT ON public.notifications FROM authenticated;

CREATE OR REPLACE FUNCTION public.protect_notification_update()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = public
AS $$
BEGIN
  IF current_user IS DISTINCT FROM 'authenticated' THEN
    RETURN NEW;
  END IF;
  IF NEW.user_id IS DISTINCT FROM OLD.user_id
     OR NEW.title IS DISTINCT FROM OLD.title
     OR NEW.description IS DISTINCT FROM OLD.description
     OR NEW.category IS DISTINCT FROM OLD.category
     OR NEW.action_url IS DISTINCT FROM OLD.action_url
     OR NEW.priority IS DISTINCT FROM OLD.priority
     OR NEW.reference IS DISTINCT FROM OLD.reference
     OR NEW.event_key IS DISTINCT FROM OLD.event_key
     OR NEW.expires_at IS DISTINCT FROM OLD.expires_at
     OR NEW.created_by IS DISTINCT FROM OLD.created_by
     OR NEW.kind IS DISTINCT FROM OLD.kind
     OR NEW.created_at IS DISTINCT FROM OLD.created_at THEN
    RAISE EXCEPTION 'You can only mark your own notification as read.';
  END IF;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_protect_notification_update ON public.notifications;
CREATE TRIGGER trg_protect_notification_update
  BEFORE UPDATE ON public.notifications
  FOR EACH ROW EXECUTE FUNCTION public.protect_notification_update();

CREATE OR REPLACE FUNCTION public.notify_event(
  _roles public.app_role[],
  _user_ids uuid[],
  _title text,
  _description text,
  _category text,
  _action_url text,
  _priority text DEFAULT 'normal',
  _reference text DEFAULT NULL,
  _event_key text DEFAULT NULL,
  _expires_at timestamptz DEFAULT NULL,
  _created_by uuid DEFAULT NULL,
  _kind text DEFAULT 'event',
  _essential boolean DEFAULT false,
  _department public.staff_department DEFAULT NULL
)
RETURNS integer
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_priority text := CASE
    WHEN _priority IN ('low', 'normal', 'high', 'urgent') THEN _priority
    ELSE 'normal'
  END;
  v_kind text := CASE WHEN _kind = 'announcement' THEN 'announcement' ELSE 'event' END;
  v_key text := COALESCE(_event_key, 'once:' || gen_random_uuid()::text);
  v_count integer := 0;
  v_written integer := 0;
BEGIN
  INSERT INTO public.notifications (
    user_id, title, description, category, action_url,
    priority, reference, event_key, expires_at, created_by, kind
  )
  SELECT
    people.recipient, _title, _description, _category, _action_url,
    v_priority, NULLIF(btrim(COALESCE(_reference, '')), ''), v_key, _expires_at, _created_by, v_kind
  FROM (
    SELECT ur.user_id AS recipient
    FROM public.user_roles ur
    WHERE _roles IS NOT NULL
      AND ur.role = ANY (_roles)
      AND NOT public.employment_blocks_staff(ur.user_id)
      AND (_user_ids IS NULL OR ur.user_id <> ALL (COALESCE(_user_ids, ARRAY[]::uuid[])))
      AND (
        _department IS NULL
        OR ur.role IN ('super_admin', 'admin')
        OR (ur.role = 'operations' AND _department = 'operations')
        OR (ur.role = 'finance' AND _department = 'finance')
        OR (ur.role = 'support' AND _department = 'support')
        OR (ur.role = 'housekeeping' AND _department = 'housekeeping')
        OR (ur.role = 'driver' AND _department = 'operations')
        OR EXISTS (
          SELECT 1 FROM public.employee_profiles ep
          WHERE ep.user_id = ur.user_id
            AND ep.employment_status = 'approved'
            AND ep.department = _department
        )
      )
    UNION
    SELECT uid
    FROM unnest(COALESCE(_user_ids, ARRAY[]::uuid[])) AS uid
    WHERE uid IS NOT NULL
  ) people
  WHERE people.recipient IS NOT NULL
    AND (
      _essential
      OR v_priority IN ('high', 'urgent')
      OR _category IN ('payment', 'employee')
      OR NOT EXISTS (
        SELECT 1 FROM public.notification_preferences pref
        WHERE pref.user_id = people.recipient
          AND pref.category = _category
          AND pref.enabled = false
      )
    )
  ON CONFLICT (user_id, event_key) WHERE event_key IS NOT NULL
  DO UPDATE SET
    title = EXCLUDED.title,
    description = EXCLUDED.description,
    category = EXCLUDED.category,
    action_url = EXCLUDED.action_url,
    priority = EXCLUDED.priority,
    reference = EXCLUDED.reference,
    expires_at = EXCLUDED.expires_at,
    is_read = false,
    created_at = now();

  GET DIAGNOSTICS v_written = ROW_COUNT;
  v_count := v_count + v_written;
  RETURN v_count;
END;
$$;

REVOKE ALL ON FUNCTION public.notify_event(
  public.app_role[], uuid[], text, text, text, text, text, text, text, timestamptz, uuid, text, boolean, public.staff_department
) FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION public.bookings_notify()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_ref text := COALESCE(NEW.reference, 'Booking');
  v_title text;
  v_status text;
  v_priority text := 'normal';
BEGIN
  IF TG_OP = 'INSERT' THEN
    PERFORM public.notify_event(
      ARRAY['super_admin', 'admin', 'manager', 'operations']::public.app_role[],
      ARRAY[NEW.user_id],
      'New booking received',
      v_ref || ' is awaiting review.',
      'booking',
      '/admin/bookings',
      'normal',
      v_ref,
      'booking:' || NEW.id::text || ':received',
      NULL, NULL, 'event', false, 'operations'
    );
    PERFORM public.notify_event(
      NULL,
      ARRAY[NEW.user_id],
      'New booking received',
      v_ref || ' is awaiting review.',
      'booking',
      '/portal/bookings',
      'normal',
      v_ref,
      'booking:' || NEW.id::text || ':received',
      NULL, NULL, 'event', true, NULL
    );
    INSERT INTO public.activity_events (user_id, title, description, icon)
    VALUES (NEW.user_id, 'Booking submitted', v_ref || ' has been submitted for review.', 'calendar');
  ELSIF TG_OP = 'UPDATE' AND NEW.status IS DISTINCT FROM OLD.status THEN
    v_status := NEW.status::text;
    v_title := CASE v_status
      WHEN 'approved' THEN 'Booking confirmed'
      WHEN 'cancelled' THEN 'Booking cancelled'
      WHEN 'completed' THEN 'Booking completed'
      ELSE 'Booking status changed'
    END;
    v_priority := CASE WHEN v_status = 'cancelled' THEN 'high' ELSE 'normal' END;
    PERFORM public.notify_event(
      ARRAY['super_admin', 'admin', 'manager', 'operations']::public.app_role[],
      ARRAY[NEW.user_id],
      v_title,
      v_ref || ' is now ' || replace(v_status, '_', ' ') || '.',
      'booking',
      '/admin/bookings',
      v_priority,
      v_ref,
      'booking:' || NEW.id::text || ':' || v_status,
      NULL, NULL, 'event', false, 'operations'
    );
    PERFORM public.notify_event(
      NULL,
      ARRAY[NEW.user_id],
      v_title,
      v_ref || ' is now ' || replace(v_status, '_', ' ') || '.',
      'booking',
      '/portal/bookings',
      v_priority,
      v_ref,
      'booking:' || NEW.id::text || ':' || v_status,
      NULL, NULL, 'event', true, NULL
    );
    INSERT INTO public.activity_events (user_id, title, description, icon)
    VALUES (NEW.user_id, 'Booking updated', v_ref || ' status changed to ' || v_status || '.', 'check');
  ELSIF TG_OP = 'UPDATE' AND NEW.stage IS DISTINCT FROM OLD.stage THEN
    INSERT INTO public.activity_events (user_id, title, description, icon)
    VALUES (NEW.user_id, 'Booking updated', v_ref || ' moved to the next stage.', 'check');
  END IF;
  RETURN NEW;
END;
$$;

CREATE OR REPLACE FUNCTION public.payments_notify()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_ref text := COALESCE(NULLIF(btrim(COALESCE(NEW.reference, '')), ''), 'Payment');
  v_title text;
  v_customer text;
  v_staff text;
  v_priority text := 'normal';
BEGIN
  IF TG_OP = 'UPDATE' AND NEW.status IS NOT DISTINCT FROM OLD.status THEN
    RETURN NEW;
  END IF;

  IF NEW.status = 'pending' THEN
    v_title := 'Payment submitted';
    v_customer := v_ref || ' has been submitted and is waiting for verification.';
    v_staff := v_ref || ' needs verification.';
    v_priority := 'high';
  ELSIF NEW.status = 'under_review' THEN
    v_title := 'Payment verification required';
    v_customer := v_ref || ' is being reviewed.';
    v_staff := v_ref || ' is waiting for verification.';
    v_priority := 'high';
  ELSIF NEW.status = 'approved' THEN
    v_title := 'Payment approved';
    v_customer := v_ref || ' has been verified.';
    v_staff := v_ref || ' has been verified.';
  ELSIF NEW.status = 'rejected' THEN
    v_title := 'Payment rejected';
    v_customer := v_ref || ' was not verified.';
    v_staff := v_ref || ' was rejected.';
    v_priority := 'high';
  ELSIF NEW.status = 'refunded' THEN
    v_title := 'Refund processed';
    v_customer := 'A refund was recorded for ' || v_ref || '.';
    v_staff := 'A refund was recorded for ' || v_ref || '.';
  ELSE
    RETURN NEW;
  END IF;

  PERFORM public.notify_event(
    ARRAY['super_admin', 'admin', 'finance', 'manager']::public.app_role[],
    ARRAY[NEW.user_id],
    CASE WHEN NEW.status = 'pending' THEN 'Payment verification required' ELSE v_title END,
    v_staff,
    'payment',
    '/admin/bookings',
    v_priority,
    v_ref,
    'payment:' || NEW.id::text || ':' || NEW.status::text,
    NULL, NULL, 'event', true, 'finance'
  );
  PERFORM public.notify_event(
    NULL,
    ARRAY[NEW.user_id],
    v_title,
    v_customer,
    'payment',
    '/portal/bookings',
    v_priority,
    v_ref,
    'payment:' || NEW.id::text || ':' || NEW.status::text,
    NULL, NULL, 'event', true, NULL
  );
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS payments_notify_trg ON public.payments;
CREATE TRIGGER payments_notify_trg
  AFTER INSERT OR UPDATE OF status ON public.payments
  FOR EACH ROW EXECUTE FUNCTION public.payments_notify();

CREATE OR REPLACE FUNCTION public.transfers_notify()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_ref text;
  v_title text;
  v_key text;
  v_priority text := 'normal';
BEGIN
  SELECT COALESCE(reference, 'Transfer') INTO v_ref
  FROM public.bookings WHERE id = NEW.booking_id;
  v_ref := COALESCE(v_ref, 'Transfer');

  IF TG_OP = 'INSERT' THEN
    v_title := 'New airport transfer request';
    v_key := 'transfer:' || NEW.id::text || ':received';
  ELSIF NEW.ops_status IS DISTINCT FROM OLD.ops_status THEN
    v_title := CASE NEW.ops_status
      WHEN 'confirmed' THEN 'Transfer confirmed'
      WHEN 'awaiting_assignment' THEN 'Transfer awaiting assignment'
      WHEN 'assigned' THEN 'Driver assigned'
      WHEN 'in_progress' THEN 'Transfer started'
      WHEN 'completed' THEN 'Transfer completed'
      WHEN 'cancelled' THEN 'Transfer cancelled'
      ELSE 'Transfer updated'
    END;
    v_key := 'transfer:' || NEW.id::text || ':' || NEW.ops_status;
    IF NEW.ops_status = 'cancelled' THEN
      v_priority := 'high';
    END IF;
  END IF;

  IF v_title IS NOT NULL THEN
    PERFORM public.notify_event(
      ARRAY['super_admin', 'admin', 'manager', 'operations']::public.app_role[],
      ARRAY[NEW.user_id],
      v_title,
      v_ref || ' — ' || replace(NEW.ops_status, '_', ' ') || '.',
      'transfer',
      '/admin/transfers',
      v_priority,
      v_ref,
      v_key,
      NULL, NULL, 'event', false, 'operations'
    );
    PERFORM public.notify_event(
      NULL,
      ARRAY[NEW.user_id],
      v_title,
      v_ref || ' — ' || replace(NEW.ops_status, '_', ' ') || '.',
      'transfer',
      '/portal/transfers',
      v_priority,
      v_ref,
      v_key,
      NULL, NULL, 'event', true, NULL
    );
  END IF;

  IF NEW.vehicle_id IS NOT NULL AND (TG_OP = 'INSERT' OR NEW.vehicle_id IS DISTINCT FROM OLD.vehicle_id) THEN
    PERFORM public.notify_event(
      ARRAY['super_admin', 'admin', 'manager', 'operations']::public.app_role[],
      NULL,
      'Vehicle assigned',
      v_ref || ' has a vehicle assigned.',
      'transfer',
      '/admin/transfers',
      'normal',
      v_ref,
      'transfer:' || NEW.id::text || ':vehicle:' || NEW.vehicle_id::text,
      NULL, NULL, 'event', false, 'operations'
    );
  END IF;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS transfers_notify_trg ON public.airport_transfers;
CREATE TRIGGER transfers_notify_trg
  AFTER INSERT OR UPDATE OF ops_status, vehicle_id ON public.airport_transfers
  FOR EACH ROW EXECUTE FUNCTION public.transfers_notify();

CREATE OR REPLACE FUNCTION public.cargo_orders_notify()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_title text;
  v_key text;
BEGIN
  IF TG_OP = 'INSERT' THEN
    v_title := 'New cargo order';
    v_key := 'cargo-order:' || NEW.id::text || ':received';
  ELSIF NEW.status IS DISTINCT FROM OLD.status AND NEW.status = 'confirmed' THEN
    v_title := 'Cargo order approved';
    v_key := 'cargo-order:' || NEW.id::text || ':confirmed';
  ELSIF NEW.status IS DISTINCT FROM OLD.status AND NEW.status = 'cancelled' THEN
    v_title := 'Cargo order cancelled';
    v_key := 'cargo-order:' || NEW.id::text || ':cancelled';
  ELSIF NEW.status IS DISTINCT FROM OLD.status AND NEW.status = 'returned' THEN
    v_title := 'Delivery returned';
    v_key := 'cargo-order:' || NEW.id::text || ':returned';
  ELSE
    RETURN NEW;
  END IF;

  PERFORM public.notify_event(
    ARRAY['super_admin', 'admin', 'manager', 'operations']::public.app_role[],
    ARRAY[NEW.user_id],
    v_title,
    NEW.reference || '.',
    'cargo',
    '/admin/logistics',
    CASE WHEN NEW.status IN ('cancelled', 'returned') THEN 'high' ELSE 'normal' END,
    NEW.reference,
    v_key,
    NULL, NULL, 'event', false, 'operations'
  );
  PERFORM public.notify_event(
    NULL,
    ARRAY[NEW.user_id],
    v_title,
    NEW.reference || '.',
    'cargo',
    '/portal/bookings',
    CASE WHEN NEW.status IN ('cancelled', 'returned') THEN 'high' ELSE 'normal' END,
    NEW.reference,
    v_key,
    NULL, NULL, 'event', true, NULL
  );
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS cargo_orders_notify_trg ON public.cargo_orders;
CREATE TRIGGER cargo_orders_notify_trg
  AFTER INSERT OR UPDATE OF status ON public.cargo_orders
  FOR EACH ROW EXECUTE FUNCTION public.cargo_orders_notify();

CREATE OR REPLACE FUNCTION public.cargo_shipments_notify()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_order public.cargo_orders;
  v_title text;
  v_key text;
  v_priority text := 'normal';
BEGIN
  SELECT * INTO v_order FROM public.cargo_orders WHERE id = NEW.cargo_order_id;
  IF v_order.id IS NULL THEN
    RETURN NEW;
  END IF;

  IF TG_OP = 'INSERT' THEN
    v_title := 'Collection scheduled';
    v_key := 'shipment:' || NEW.id::text || ':collection';
  ELSIF NEW.status IS DISTINCT FROM OLD.status THEN
    v_title := CASE NEW.status
      WHEN 'dispatched' THEN 'Shipment dispatched'
      WHEN 'in_transit' THEN 'Shipment in transit'
      WHEN 'out_for_delivery' THEN 'Shipment in transit'
      WHEN 'delivered' THEN 'Delivery completed'
      WHEN 'failed_delivery' THEN 'Delivery failed'
      WHEN 'returned' THEN 'Delivery returned'
      WHEN 'cancelled' THEN 'Cargo order cancelled'
      ELSE NULL
    END;
    v_key := 'shipment:' || NEW.id::text || ':' || NEW.status;
    IF NEW.status IN ('failed_delivery', 'returned', 'cancelled') THEN
      v_priority := 'high';
    END IF;
  END IF;

  IF v_title IS NOT NULL THEN
    PERFORM public.notify_event(
      ARRAY['super_admin', 'admin', 'manager', 'operations']::public.app_role[],
      ARRAY[v_order.user_id],
      v_title,
      COALESCE(NEW.reference, v_order.reference) || '.',
      'cargo',
      '/admin/logistics',
      v_priority,
      COALESCE(NEW.reference, v_order.reference),
      v_key,
      NULL, NULL, 'event', false, 'operations'
    );
    PERFORM public.notify_event(
      NULL,
      ARRAY[v_order.user_id],
      v_title,
      COALESCE(NEW.reference, v_order.reference) || '.',
      'cargo',
      '/portal/bookings',
      v_priority,
      COALESCE(NEW.reference, v_order.reference),
      v_key,
      NULL, NULL, 'event', true, NULL
    );
  END IF;

  IF NEW.driver_id IS NOT NULL AND (TG_OP = 'INSERT' OR NEW.driver_id IS DISTINCT FROM OLD.driver_id) THEN
    PERFORM public.notify_event(
      NULL,
      ARRAY[NEW.driver_id],
      'Cargo delivery assigned',
      COALESCE(NEW.reference, v_order.reference) || ' is assigned to you.',
      'cargo',
      '/portal/assignments',
      'high',
      COALESCE(NEW.reference, v_order.reference),
      'shipment:' || NEW.id::text || ':driver:' || NEW.driver_id::text,
      NULL, NULL, 'event', true, NULL
    );
  END IF;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS cargo_shipments_notify_trg ON public.cargo_shipments;
CREATE TRIGGER cargo_shipments_notify_trg
  AFTER INSERT OR UPDATE OF status, driver_id ON public.cargo_shipments
  FOR EACH ROW EXECUTE FUNCTION public.cargo_shipments_notify();

CREATE OR REPLACE FUNCTION public.assignments_notify()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_ref text;
BEGIN
  IF TG_OP <> 'INSERT' THEN
    RETURN NEW;
  END IF;
  SELECT COALESCE(reference, 'Assignment') INTO v_ref
  FROM public.bookings WHERE id = NEW.booking_id;
  PERFORM public.notify_event(
    NULL,
    ARRAY[NEW.assignee_id],
    CASE WHEN NEW.kind = 'driver' THEN 'Airport transfer assigned' ELSE 'Housekeeping assignment' END,
    COALESCE(v_ref, 'Assignment') || ' is assigned to you.',
    CASE WHEN NEW.kind = 'driver' THEN 'transfer' ELSE 'booking' END,
    '/portal/assignments',
    'high',
    v_ref,
    'assignment:' || NEW.id::text,
    NULL, NULL, 'event', true, NULL
  );
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS assignments_notify_trg ON public.work_assignments;
CREATE TRIGGER assignments_notify_trg
  AFTER INSERT ON public.work_assignments
  FOR EACH ROW EXECUTE FUNCTION public.assignments_notify();

CREATE OR REPLACE FUNCTION public.publish_announcement(
  _title text,
  _message text,
  _priority text,
  _department public.staff_department DEFAULT NULL,
  _roles public.app_role[] DEFAULT NULL,
  _all_approved boolean DEFAULT false,
  _expires_at timestamptz DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_admin boolean;
  v_dept public.staff_department;
  v_roles public.app_role[] := COALESCE(_roles, ARRAY[]::public.app_role[]);
  v_title text := btrim(COALESCE(_title, ''));
  v_message text := btrim(COALESCE(_message, ''));
  v_id uuid := gen_random_uuid();
  v_staff uuid[];
  v_field uuid[];
  v_count integer := 0;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'Sign in required.';
  END IF;
  v_admin := public.role_is_active(auth.uid(), ARRAY['super_admin', 'admin']::public.app_role[]);
  IF NOT v_admin AND NOT public.role_is_active(auth.uid(), ARRAY['manager']::public.app_role[]) THEN
    RAISE EXCEPTION 'You cannot publish announcements.';
  END IF;
  IF char_length(v_title) < 3 OR char_length(v_title) > 140 THEN
    RAISE EXCEPTION 'Write an announcement title between 3 and 140 characters.';
  END IF;
  IF char_length(v_message) < 3 OR char_length(v_message) > 1000 THEN
    RAISE EXCEPTION 'Write an announcement message between 3 and 1000 characters.';
  END IF;
  IF _priority NOT IN ('low', 'normal', 'high', 'urgent') THEN
    RAISE EXCEPTION 'Choose a priority of low, normal, high, or urgent.';
  END IF;
  IF _expires_at IS NOT NULL AND _expires_at <= now() THEN
    RAISE EXCEPTION 'The expiry must be in the future.';
  END IF;
  IF 'customer' = ANY (v_roles) THEN
    RAISE EXCEPTION 'Customers cannot receive staff announcements.';
  END IF;

  IF NOT v_admin THEN
    SELECT department INTO v_dept
    FROM public.employee_profiles
    WHERE user_id = auth.uid() AND employment_status = 'approved';
    IF v_dept IS NULL THEN
      RAISE EXCEPTION 'A department is required before you can send an announcement.';
    END IF;
    IF COALESCE(_all_approved, false) THEN
      RAISE EXCEPTION 'Managers cannot announce to every employee.';
    END IF;
    IF _department IS NOT NULL AND _department IS DISTINCT FROM v_dept THEN
      RAISE EXCEPTION 'Managers can announce only to their own department.';
    END IF;
    _department := v_dept;
    IF v_roles && ARRAY['super_admin', 'admin']::public.app_role[] THEN
      RAISE EXCEPTION 'Managers cannot announce to administrators.';
    END IF;
    IF EXISTS (
      SELECT 1 FROM unnest(v_roles) AS role
      WHERE NOT public.role_matches_department(role, v_dept)
    ) THEN
      RAISE EXCEPTION 'Managers can announce only to their own department.';
    END IF;
  ELSIF NOT COALESCE(_all_approved, false) AND _department IS NULL AND cardinality(v_roles) = 0 THEN
    RAISE EXCEPTION 'Choose who should receive this announcement.';
  END IF;

  SELECT COALESCE(array_agg(DISTINCT ep.user_id), ARRAY[]::uuid[])
  INTO v_staff
  FROM public.employee_profiles ep
  WHERE ep.employment_status = 'approved'
    AND NOT public.employment_blocks_staff(ep.user_id)
    AND (
      (v_admin AND COALESCE(_all_approved, false))
      OR (_department IS NOT NULL AND ep.department = _department)
      OR (v_admin AND _department IS NULL AND cardinality(v_roles) > 0)
    )
    AND (
      COALESCE(_all_approved, false)
      OR cardinality(v_roles) = 0
      OR EXISTS (
        SELECT 1 FROM public.user_roles ur
        WHERE ur.user_id = ep.user_id AND ur.role = ANY (v_roles)
      )
    )
    AND (
      v_admin
      OR NOT EXISTS (
        SELECT 1 FROM public.user_roles ur
        WHERE ur.user_id = ep.user_id AND ur.role IN ('super_admin', 'admin')
      )
    );

  IF cardinality(v_staff) = 0 THEN
    RAISE EXCEPTION 'No recipients match that audience.';
  END IF;

  SELECT COALESCE(array_agg(uid), ARRAY[]::uuid[])
  INTO v_field
  FROM unnest(v_staff) AS uid
  WHERE NOT public.role_is_active(uid, ARRAY['super_admin', 'admin', 'manager', 'finance', 'operations', 'support']::public.app_role[]);

  SELECT COALESCE(array_agg(uid), ARRAY[]::uuid[])
  INTO v_staff
  FROM unnest(v_staff) AS uid
  WHERE public.role_is_active(uid, ARRAY['super_admin', 'admin', 'manager', 'finance', 'operations', 'support']::public.app_role[]);

  IF cardinality(v_staff) > 0 THEN
    v_count := v_count + public.notify_event(
      NULL, v_staff, v_title, v_message, 'announcement', '/admin/notifications',
      _priority, NULL, 'announcement:' || v_id::text, _expires_at, auth.uid(), 'announcement', false, NULL
    );
  END IF;
  IF cardinality(v_field) > 0 THEN
    v_count := v_count + public.notify_event(
      NULL, v_field, v_title, v_message, 'announcement', '/portal/assignments',
      _priority, NULL, 'announcement:' || v_id::text, _expires_at, auth.uid(), 'announcement', false, NULL
    );
  END IF;

  INSERT INTO public.audit_logs (actor_id, actor_email, action, entity_type, entity_id, details)
  VALUES (
    auth.uid(),
    (SELECT email FROM public.profiles WHERE id = auth.uid()),
    'announcement.published',
    'notifications',
    v_id::text,
    jsonb_build_object(
      'title', v_title,
      'department', _department,
      'roles', v_roles,
      'all_approved', COALESCE(_all_approved, false),
      'priority', _priority,
      'recipients', v_count
    )
  );
  RETURN v_id;
END;
$$;

CREATE OR REPLACE FUNCTION public.deactivate_announcement(_id uuid)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'Sign in required.';
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM public.notifications
    WHERE event_key = 'announcement:' || _id::text
      AND kind = 'announcement'
      AND (
        created_by = auth.uid()
        OR public.role_is_active(auth.uid(), ARRAY['super_admin', 'admin']::public.app_role[])
      )
  ) THEN
    RAISE EXCEPTION 'You cannot deactivate that announcement.';
  END IF;
  UPDATE public.notifications
  SET expires_at = now()
  WHERE event_key = 'announcement:' || _id::text
    AND kind = 'announcement';
  INSERT INTO public.audit_logs (actor_id, actor_email, action, entity_type, entity_id, details)
  VALUES (
    auth.uid(),
    (SELECT email FROM public.profiles WHERE id = auth.uid()),
    'announcement.deactivated',
    'notifications',
    _id::text,
    '{}'::jsonb
  );
END;
$$;

CREATE OR REPLACE FUNCTION public.set_notification_preference(_category text, _enabled boolean)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'Sign in required.';
  END IF;
  IF _category NOT IN ('booking', 'transfer', 'cargo', 'support', 'request', 'announcement', 'general') THEN
    RAISE EXCEPTION 'That notification cannot be turned off.';
  END IF;
  INSERT INTO public.notification_preferences (user_id, category, enabled)
  VALUES (auth.uid(), _category, COALESCE(_enabled, true))
  ON CONFLICT (user_id, category) DO UPDATE SET enabled = EXCLUDED.enabled;
END;
$$;

REVOKE ALL ON FUNCTION public.publish_announcement(text, text, text, public.staff_department, public.app_role[], boolean, timestamptz) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.deactivate_announcement(uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.set_notification_preference(text, boolean) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.payments_notify() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.transfers_notify() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.cargo_orders_notify() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.cargo_shipments_notify() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.assignments_notify() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.protect_notification_update() FROM PUBLIC, anon, authenticated;

GRANT EXECUTE ON FUNCTION public.publish_announcement(text, text, text, public.staff_department, public.app_role[], boolean, timestamptz) TO authenticated;
GRANT EXECUTE ON FUNCTION public.deactivate_announcement(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.set_notification_preference(text, boolean) TO authenticated;
