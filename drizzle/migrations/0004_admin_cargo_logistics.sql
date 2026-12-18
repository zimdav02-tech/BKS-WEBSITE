-- Cargo orders and shipments for the admin logistics workspace.
-- Existing customers, vehicles, bookings, service requests and payments stay
-- where they are. This migration only adds cargo records and the checks around them.

CREATE SEQUENCE IF NOT EXISTS public.cargo_order_ref_seq START 1;
CREATE SEQUENCE IF NOT EXISTS public.cargo_shipment_ref_seq START 1;

CREATE TABLE IF NOT EXISTS public.cargo_orders (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  reference TEXT NOT NULL UNIQUE DEFAULT (
    'BKS-CGO-' || to_char(now(), 'YYYY') || '-' || lpad(nextval('public.cargo_order_ref_seq')::text, 6, '0')
  ),
  user_id UUID NOT NULL REFERENCES auth.users(id) ON DELETE RESTRICT,
  service_request_id UUID REFERENCES public.service_requests(id) ON DELETE SET NULL,
  booking_id UUID REFERENCES public.bookings(id) ON DELETE SET NULL,
  description TEXT NOT NULL,
  category TEXT NOT NULL,
  packages INTEGER NOT NULL,
  weight_kg NUMERIC(10,2),
  length_cm NUMERIC(10,2),
  width_cm NUMERIC(10,2),
  height_cm NUMERIC(10,2),
  collection_address TEXT NOT NULL,
  delivery_address TEXT NOT NULL,
  collection_contact TEXT,
  collection_phone TEXT,
  delivery_contact TEXT,
  delivery_phone TEXT,
  collection_at TIMESTAMPTZ,
  delivery_due_at TIMESTAMPTZ,
  handling_notes TEXT,
  estimated_amount NUMERIC(12,2) NOT NULL DEFAULT 0,
  currency TEXT NOT NULL DEFAULT 'ZMW',
  status TEXT NOT NULL DEFAULT 'pending',
  created_by UUID REFERENCES auth.users(id) ON DELETE SET NULL,
  client_request_id UUID,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  CONSTRAINT cargo_orders_status_check CHECK (
    status IN ('pending', 'confirmed', 'cancelled', 'returned')
  ),
  CONSTRAINT cargo_orders_packages_check CHECK (packages BETWEEN 1 AND 500),
  CONSTRAINT cargo_orders_weight_check CHECK (weight_kg IS NULL OR (weight_kg >= 0 AND weight_kg <= 100000)),
  CONSTRAINT cargo_orders_length_check CHECK (length_cm IS NULL OR (length_cm >= 0 AND length_cm <= 10000)),
  CONSTRAINT cargo_orders_width_check CHECK (width_cm IS NULL OR (width_cm >= 0 AND width_cm <= 10000)),
  CONSTRAINT cargo_orders_height_check CHECK (height_cm IS NULL OR (height_cm >= 0 AND height_cm <= 10000)),
  CONSTRAINT cargo_orders_estimate_check CHECK (estimated_amount >= 0),
  CONSTRAINT cargo_orders_schedule_check CHECK (
    collection_at IS NULL OR delivery_due_at IS NULL OR delivery_due_at >= collection_at
  )
);

CREATE UNIQUE INDEX IF NOT EXISTS cargo_orders_request_once
  ON public.cargo_orders (service_request_id)
  WHERE service_request_id IS NOT NULL;
CREATE UNIQUE INDEX IF NOT EXISTS cargo_orders_booking_once
  ON public.cargo_orders (booking_id)
  WHERE booking_id IS NOT NULL;
CREATE UNIQUE INDEX IF NOT EXISTS cargo_orders_client_request_once
  ON public.cargo_orders (created_by, client_request_id)
  WHERE client_request_id IS NOT NULL;
CREATE INDEX IF NOT EXISTS cargo_orders_status_idx
  ON public.cargo_orders (status, created_at DESC);

CREATE TABLE IF NOT EXISTS public.cargo_shipments (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  cargo_order_id UUID NOT NULL UNIQUE REFERENCES public.cargo_orders(id) ON DELETE CASCADE,
  reference TEXT NOT NULL UNIQUE DEFAULT (
    'BKS-SHP-' || to_char(now(), 'YYYY') || '-' || lpad(nextval('public.cargo_shipment_ref_seq')::text, 6, '0')
  ),
  status TEXT NOT NULL DEFAULT 'awaiting_collection',
  driver_id UUID REFERENCES auth.users(id) ON DELETE SET NULL,
  vehicle_id UUID REFERENCES public.vehicles(id) ON DELETE SET NULL,
  collected_at TIMESTAMPTZ,
  delivered_at TIMESTAMPTZ,
  delivery_notes TEXT,
  failure_reason TEXT,
  created_by UUID REFERENCES auth.users(id) ON DELETE SET NULL,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  CONSTRAINT cargo_shipments_status_check CHECK (
    status IN (
      'pending', 'confirmed', 'awaiting_collection', 'collected', 'awaiting_dispatch',
      'dispatched', 'in_transit', 'out_for_delivery', 'delivered', 'failed_delivery',
      'returned', 'cancelled'
    )
  )
);

CREATE INDEX IF NOT EXISTS cargo_shipments_status_idx
  ON public.cargo_shipments (status, created_at DESC);
CREATE INDEX IF NOT EXISTS cargo_shipments_driver_idx
  ON public.cargo_shipments (driver_id);
CREATE INDEX IF NOT EXISTS cargo_shipments_vehicle_idx
  ON public.cargo_shipments (vehicle_id);

CREATE TABLE IF NOT EXISTS public.cargo_tracking_events (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  shipment_id UUID NOT NULL REFERENCES public.cargo_shipments(id) ON DELETE CASCADE,
  status TEXT NOT NULL,
  note TEXT,
  actor_id UUID,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS cargo_tracking_events_shipment_idx
  ON public.cargo_tracking_events (shipment_id, created_at DESC);

GRANT SELECT, INSERT, UPDATE, DELETE ON public.cargo_orders TO authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.cargo_shipments TO authenticated;
GRANT SELECT ON public.cargo_tracking_events TO authenticated;
GRANT ALL ON public.cargo_orders TO service_role;
GRANT ALL ON public.cargo_shipments TO service_role;
GRANT ALL ON public.cargo_tracking_events TO service_role;
GRANT USAGE, SELECT ON SEQUENCE public.cargo_order_ref_seq TO authenticated, service_role;
GRANT USAGE, SELECT ON SEQUENCE public.cargo_shipment_ref_seq TO authenticated, service_role;

ALTER TABLE public.cargo_orders ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.cargo_shipments ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.cargo_tracking_events ENABLE ROW LEVEL SECURITY;

DROP TRIGGER IF EXISTS trg_cargo_orders_updated ON public.cargo_orders;
CREATE TRIGGER trg_cargo_orders_updated
  BEFORE UPDATE ON public.cargo_orders
  FOR EACH ROW EXECUTE FUNCTION public.update_updated_at_column();

DROP TRIGGER IF EXISTS trg_cargo_shipments_updated ON public.cargo_shipments;
CREATE TRIGGER trg_cargo_shipments_updated
  BEFORE UPDATE ON public.cargo_shipments
  FOR EACH ROW EXECUTE FUNCTION public.update_updated_at_column();

CREATE OR REPLACE FUNCTION public.cargo_actor_allowed()
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT public.role_is_active(
    auth.uid(),
    ARRAY['super_admin', 'admin', 'manager', 'operations']::public.app_role[]
  );
$$;

CREATE OR REPLACE FUNCTION public.cargo_order_transition_allowed(_from text, _to text)
RETURNS boolean
LANGUAGE sql
IMMUTABLE
AS $$
  SELECT _from = _to
    OR (_from = 'pending' AND _to IN ('confirmed', 'cancelled'))
    OR (_from = 'confirmed' AND _to IN ('cancelled', 'returned'));
$$;

CREATE OR REPLACE FUNCTION public.cargo_shipment_transition_allowed(_from text, _to text)
RETURNS boolean
LANGUAGE sql
IMMUTABLE
AS $$
  SELECT _from = _to
    OR (_to = 'cancelled' AND _from IN (
      'pending', 'confirmed', 'awaiting_collection', 'collected', 'awaiting_dispatch'
    ))
    OR (_from = 'pending' AND _to = 'confirmed')
    OR (_from = 'confirmed' AND _to = 'awaiting_collection')
    OR (_from = 'awaiting_collection' AND _to = 'collected')
    OR (_from = 'collected' AND _to = 'awaiting_dispatch')
    OR (_from = 'awaiting_dispatch' AND _to = 'dispatched')
    OR (_from = 'dispatched' AND _to = 'in_transit')
    OR (_from = 'in_transit' AND _to IN ('out_for_delivery', 'failed_delivery', 'returned'))
    OR (_from = 'out_for_delivery' AND _to IN ('delivered', 'failed_delivery', 'returned'))
    OR (_from = 'failed_delivery' AND _to IN ('out_for_delivery', 'awaiting_dispatch', 'returned', 'cancelled'));
$$;

CREATE OR REPLACE FUNCTION public.cargo_catalogue_amount(_booking_id uuid)
RETURNS numeric
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT COALESCE(SUM(amount), 0)
  FROM public.booking_services
  WHERE booking_id = _booking_id
    AND kind IN ('cargo', 'logistics');
$$;

CREATE OR REPLACE FUNCTION public.guard_cargo_order()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  IF auth.uid() IS NOT NULL AND NOT public.cargo_actor_allowed() THEN
    RAISE EXCEPTION 'You cannot change this cargo order.';
  END IF;
  IF TG_OP = 'INSERT' THEN
    NEW.created_by := COALESCE(NEW.created_by, auth.uid());
    NEW.status := COALESCE(NEW.status, 'pending');
    IF NEW.status <> 'pending' THEN
      RAISE EXCEPTION 'A new cargo order starts as pending.';
    END IF;
    RETURN NEW;
  END IF;
  IF auth.uid() IS NOT NULL AND (
    NEW.user_id IS DISTINCT FROM OLD.user_id
    OR NEW.reference IS DISTINCT FROM OLD.reference
    OR NEW.booking_id IS DISTINCT FROM OLD.booking_id
    OR NEW.service_request_id IS DISTINCT FROM OLD.service_request_id
    OR NEW.created_by IS DISTINCT FROM OLD.created_by
    OR NEW.currency IS DISTINCT FROM OLD.currency
  ) THEN
    RAISE EXCEPTION 'The customer link on this cargo order cannot be changed.';
  END IF;
  IF NEW.estimated_amount IS DISTINCT FROM OLD.estimated_amount
     AND OLD.booking_id IS NOT NULL
     AND public.cargo_catalogue_amount(OLD.booking_id) > 0 THEN
    RAISE EXCEPTION 'The catalogue charge cannot be overwritten.';
  END IF;
  IF NEW.status IS DISTINCT FROM OLD.status
     AND NOT public.cargo_order_transition_allowed(OLD.status, NEW.status) THEN
    RAISE EXCEPTION 'That cargo order status change is not allowed.';
  END IF;
  IF NEW.status = 'returned' AND NOT EXISTS (
    SELECT 1 FROM public.cargo_shipments
    WHERE cargo_order_id = NEW.id AND status = 'returned'
  ) THEN
    RAISE EXCEPTION 'Record the shipment as returned first.';
  END IF;
  IF NEW.status IN ('cancelled', 'returned') AND (
    NEW.description IS DISTINCT FROM OLD.description
    OR NEW.collection_address IS DISTINCT FROM OLD.collection_address
  ) AND OLD.status IN ('cancelled', 'returned') THEN
    RAISE EXCEPTION 'A closed cargo order cannot be edited.';
  END IF;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS guard_cargo_order_trg ON public.cargo_orders;
CREATE TRIGGER guard_cargo_order_trg
  BEFORE INSERT OR UPDATE ON public.cargo_orders
  FOR EACH ROW EXECUTE FUNCTION public.guard_cargo_order();

CREATE OR REPLACE FUNCTION public.guard_cargo_shipment()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  order_status text;
BEGIN
  IF auth.uid() IS NOT NULL AND NOT public.cargo_actor_allowed() THEN
    RAISE EXCEPTION 'You cannot change this shipment.';
  END IF;
  IF TG_OP = 'UPDATE' AND NEW.cargo_order_id IS DISTINCT FROM OLD.cargo_order_id THEN
    RAISE EXCEPTION 'A shipment stays linked to its cargo order.';
  END IF;
  SELECT status INTO order_status FROM public.cargo_orders WHERE id = NEW.cargo_order_id;
  IF TG_OP = 'INSERT' THEN
    IF order_status IS DISTINCT FROM 'confirmed' THEN
      RAISE EXCEPTION 'Confirm the cargo order before creating a shipment.';
    END IF;
    NEW.status := 'awaiting_collection';
    NEW.created_by := COALESCE(NEW.created_by, auth.uid());
    RETURN NEW;
  END IF;
  IF NEW.status IS DISTINCT FROM OLD.status
     AND NOT public.cargo_shipment_transition_allowed(OLD.status, NEW.status) THEN
    RAISE EXCEPTION 'That shipment status change is not allowed.';
  END IF;
  IF NEW.status IN ('collected', 'awaiting_dispatch', 'dispatched', 'in_transit', 'out_for_delivery', 'delivered')
     AND (NEW.driver_id IS NULL OR NEW.vehicle_id IS NULL) THEN
    RAISE EXCEPTION 'Assign a driver and a vehicle before moving this shipment.';
  END IF;
  IF NEW.status = 'failed_delivery' AND NULLIF(btrim(COALESCE(NEW.failure_reason, '')), '') IS NULL THEN
    RAISE EXCEPTION 'Record why the delivery failed.';
  END IF;
  IF NEW.status = 'collected' AND NEW.collected_at IS NULL THEN
    NEW.collected_at := now();
  END IF;
  IF NEW.status = 'delivered' AND NEW.delivered_at IS NULL THEN
    NEW.delivered_at := now();
  END IF;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS guard_cargo_shipment_trg ON public.cargo_shipments;
CREATE TRIGGER guard_cargo_shipment_trg
  BEFORE INSERT OR UPDATE ON public.cargo_shipments
  FOR EACH ROW EXECUTE FUNCTION public.guard_cargo_shipment();

CREATE OR REPLACE FUNCTION public.cargo_order_follow_shipment()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  IF TG_OP = 'UPDATE' AND NEW.status IS NOT DISTINCT FROM OLD.status THEN
    RETURN NEW;
  END IF;
  IF NEW.status = 'cancelled' THEN
    UPDATE public.cargo_orders
    SET status = 'cancelled'
    WHERE id = NEW.cargo_order_id
      AND status NOT IN ('cancelled', 'returned');
  ELSIF NEW.status = 'returned' THEN
    UPDATE public.cargo_orders
    SET status = 'returned'
    WHERE id = NEW.cargo_order_id
      AND status <> 'returned';
  END IF;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS cargo_order_follow_shipment_trg ON public.cargo_shipments;
CREATE TRIGGER cargo_order_follow_shipment_trg
  AFTER INSERT OR UPDATE OF status ON public.cargo_shipments
  FOR EACH ROW EXECUTE FUNCTION public.cargo_order_follow_shipment();

CREATE OR REPLACE FUNCTION public.cargo_shipment_follow_order()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  IF TG_OP = 'UPDATE'
     AND NEW.status = 'cancelled'
     AND OLD.status IS DISTINCT FROM 'cancelled' THEN
    UPDATE public.cargo_shipments
    SET status = 'cancelled'
    WHERE cargo_order_id = NEW.id
      AND status IN ('pending', 'confirmed', 'awaiting_collection', 'collected', 'awaiting_dispatch');
  END IF;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS cargo_shipment_follow_order_trg ON public.cargo_orders;
CREATE TRIGGER cargo_shipment_follow_order_trg
  AFTER UPDATE OF status ON public.cargo_orders
  FOR EACH ROW EXECUTE FUNCTION public.cargo_shipment_follow_order();

CREATE OR REPLACE FUNCTION public.record_cargo_tracking()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  event_note text;
BEGIN
  IF TG_OP = 'INSERT' THEN
    event_note := 'Shipment opened';
  ELSIF NEW.status IS DISTINCT FROM OLD.status THEN
    event_note := 'Status changed to ' || replace(NEW.status, '_', ' ');
  ELSIF NEW.driver_id IS DISTINCT FROM OLD.driver_id OR NEW.vehicle_id IS DISTINCT FROM OLD.vehicle_id THEN
    event_note := 'Assignment updated';
  ELSIF NEW.collected_at IS DISTINCT FROM OLD.collected_at OR NEW.delivered_at IS DISTINCT FROM OLD.delivered_at THEN
    event_note := 'Collection or delivery time recorded';
  ELSIF NEW.failure_reason IS DISTINCT FROM OLD.failure_reason OR NEW.delivery_notes IS DISTINCT FROM OLD.delivery_notes THEN
    event_note := 'Delivery note recorded';
  ELSE
    RETURN NEW;
  END IF;
  INSERT INTO public.cargo_tracking_events (shipment_id, status, note, actor_id)
  VALUES (NEW.id, NEW.status, event_note, auth.uid());
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS record_cargo_tracking_trg ON public.cargo_shipments;
CREATE TRIGGER record_cargo_tracking_trg
  AFTER INSERT OR UPDATE ON public.cargo_shipments
  FOR EACH ROW EXECUTE FUNCTION public.record_cargo_tracking();

CREATE OR REPLACE FUNCTION public.guard_cargo_order_delete()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  IF auth.uid() IS NOT NULL
     AND NOT public.role_is_active(auth.uid(), ARRAY['super_admin', 'admin']::public.app_role[]) THEN
    RAISE EXCEPTION 'Only an administrator can delete a cargo order.';
  END IF;
  INSERT INTO public.audit_logs (actor_id, actor_email, action, entity_type, entity_id, details)
  VALUES (
    auth.uid(),
    (SELECT email FROM public.profiles WHERE id = auth.uid()),
    'cargo_orders.deleted',
    'cargo_orders',
    OLD.id::text,
    jsonb_build_object('before', to_jsonb(OLD))
  );
  RETURN OLD;
END;
$$;

DROP TRIGGER IF EXISTS guard_cargo_order_delete_trg ON public.cargo_orders;
CREATE TRIGGER guard_cargo_order_delete_trg
  BEFORE DELETE ON public.cargo_orders
  FOR EACH ROW EXECUTE FUNCTION public.guard_cargo_order_delete();

CREATE OR REPLACE FUNCTION public.guard_cargo_shipment_delete()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  IF auth.uid() IS NOT NULL
     AND NOT public.role_is_active(auth.uid(), ARRAY['super_admin', 'admin']::public.app_role[]) THEN
    RAISE EXCEPTION 'Only an administrator can delete a shipment.';
  END IF;
  INSERT INTO public.audit_logs (actor_id, actor_email, action, entity_type, entity_id, details)
  VALUES (
    auth.uid(),
    (SELECT email FROM public.profiles WHERE id = auth.uid()),
    'cargo_shipments.deleted',
    'cargo_shipments',
    OLD.id::text,
    jsonb_build_object('before', to_jsonb(OLD))
  );
  RETURN OLD;
END;
$$;

DROP TRIGGER IF EXISTS guard_cargo_shipment_delete_trg ON public.cargo_shipments;
CREATE TRIGGER guard_cargo_shipment_delete_trg
  BEFORE DELETE ON public.cargo_shipments
  FOR EACH ROW EXECUTE FUNCTION public.guard_cargo_shipment_delete();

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
    to_jsonb(NEW)->>'driver_id',
    to_jsonb(NEW)->>'vehicle_id',
    to_jsonb(NEW)->>'pickup_location',
    to_jsonb(NEW)->>'airport',
    to_jsonb(NEW)->>'flight_number',
    to_jsonb(NEW)->>'arrival_at',
    to_jsonb(NEW)->>'description',
    to_jsonb(NEW)->>'collection_address',
    to_jsonb(NEW)->>'delivery_address',
    to_jsonb(NEW)->>'collected_at',
    to_jsonb(NEW)->>'delivered_at',
    to_jsonb(NEW)->>'failure_reason',
    to_jsonb(NEW)->>'handling_notes'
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
      to_jsonb(OLD)->>'driver_id',
      to_jsonb(OLD)->>'vehicle_id',
      to_jsonb(OLD)->>'pickup_location',
      to_jsonb(OLD)->>'airport',
      to_jsonb(OLD)->>'flight_number',
      to_jsonb(OLD)->>'arrival_at',
      to_jsonb(OLD)->>'description',
      to_jsonb(OLD)->>'collection_address',
      to_jsonb(OLD)->>'delivery_address',
      to_jsonb(OLD)->>'collected_at',
      to_jsonb(OLD)->>'delivered_at',
      to_jsonb(OLD)->>'failure_reason',
      to_jsonb(OLD)->>'handling_notes'
    );
    IF v_old IS NOT DISTINCT FROM v_new THEN
      RETURN NEW;
    END IF;
    IF to_jsonb(OLD)->>'status' IS DISTINCT FROM to_jsonb(NEW)->>'status'
       OR to_jsonb(OLD)->>'stage' IS DISTINCT FROM to_jsonb(NEW)->>'stage'
       OR to_jsonb(OLD)->>'ops_status' IS DISTINCT FROM to_jsonb(NEW)->>'ops_status' THEN
      v_action := TG_TABLE_NAME || '.status_changed';
    ELSIF to_jsonb(OLD)->>'driver_name' IS DISTINCT FROM to_jsonb(NEW)->>'driver_name'
       OR to_jsonb(OLD)->>'driver_id' IS DISTINCT FROM to_jsonb(NEW)->>'driver_id'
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

CREATE OR REPLACE FUNCTION public.cargo_at(_value timestamp)
RETURNS timestamptz
LANGUAGE sql
IMMUTABLE
AS $$
  SELECT CASE WHEN _value IS NULL THEN NULL ELSE _value AT TIME ZONE 'Africa/Lusaka' END;
$$;

CREATE OR REPLACE FUNCTION public.create_cargo_order(
  _customer_id uuid,
  _description text,
  _category text,
  _packages integer,
  _weight numeric,
  _length_cm numeric,
  _width_cm numeric,
  _height_cm numeric,
  _collection_address text,
  _delivery_address text,
  _collection_contact text,
  _collection_phone text,
  _delivery_contact text,
  _delivery_phone text,
  _collection_at timestamp,
  _delivery_due timestamp,
  _handling text,
  _estimated_amount numeric,
  _service_request_id uuid,
  _booking_id uuid,
  _request_id uuid
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  existing public.cargo_orders;
  request public.service_requests;
  booking public.bookings;
  request_budget numeric := 0;
  estimate numeric;
  money_code text := 'ZMW';
  created public.cargo_orders;
BEGIN
  IF auth.uid() IS NULL OR NOT public.cargo_actor_allowed() THEN
    RAISE EXCEPTION 'You cannot create a cargo order.';
  END IF;
  IF _request_id IS NOT NULL THEN
    SELECT * INTO existing
    FROM public.cargo_orders
    WHERE created_by = auth.uid() AND client_request_id = _request_id;
    IF existing.id IS NOT NULL THEN
      RETURN jsonb_build_object('id', existing.id, 'reference', existing.reference, 'status', existing.status);
    END IF;
  END IF;
  IF NOT EXISTS (SELECT 1 FROM public.profiles WHERE id = _customer_id) THEN
    RAISE EXCEPTION 'Choose an existing customer.';
  END IF;
  IF NULLIF(btrim(COALESCE(_description, '')), '') IS NULL
     OR NULLIF(btrim(COALESCE(_category, '')), '') IS NULL
     OR NULLIF(btrim(COALESCE(_collection_address, '')), '') IS NULL
     OR NULLIF(btrim(COALESCE(_delivery_address, '')), '') IS NULL THEN
    RAISE EXCEPTION 'Description, category, collection address and delivery address are required.';
  END IF;
  IF _packages IS NULL OR _packages < 1 OR _packages > 500 THEN
    RAISE EXCEPTION 'Packages must be between 1 and 500.';
  END IF;
  IF _service_request_id IS NOT NULL THEN
    SELECT * INTO request FROM public.service_requests WHERE id = _service_request_id;
    IF request.id IS NULL OR request.type <> 'cargo' THEN
      RAISE EXCEPTION 'That cargo request was not found.';
    END IF;
    IF request.user_id IS NOT NULL AND request.user_id <> _customer_id THEN
      RAISE EXCEPTION 'That cargo request belongs to a different customer.';
    END IF;
    IF EXISTS (SELECT 1 FROM public.cargo_orders WHERE service_request_id = _service_request_id) THEN
      RAISE EXCEPTION 'That cargo request is already an order.';
    END IF;
    request_budget := COALESCE(request.budget, 0);
  END IF;
  IF _booking_id IS NOT NULL THEN
    SELECT * INTO booking FROM public.bookings WHERE id = _booking_id;
    IF booking.id IS NULL THEN
      RAISE EXCEPTION 'That booking was not found.';
    END IF;
    IF booking.user_id <> _customer_id THEN
      RAISE EXCEPTION 'That booking belongs to a different customer.';
    END IF;
    IF EXISTS (SELECT 1 FROM public.cargo_orders WHERE booking_id = _booking_id) THEN
      RAISE EXCEPTION 'That booking is already linked to a cargo order.';
    END IF;
    money_code := COALESCE(booking.currency, 'ZMW');
  END IF;
  IF _booking_id IS NOT NULL AND public.cargo_catalogue_amount(_booking_id) > 0 THEN
    estimate := public.cargo_catalogue_amount(_booking_id);
  ELSE
    estimate := COALESCE(_estimated_amount, request_budget, 0);
  END IF;
  IF estimate < 0 THEN
    RAISE EXCEPTION 'The estimated charge cannot be negative.';
  END IF;

  INSERT INTO public.cargo_orders (
    user_id, service_request_id, booking_id, description, category, packages,
    weight_kg, length_cm, width_cm, height_cm,
    collection_address, delivery_address, collection_contact, collection_phone,
    delivery_contact, delivery_phone, collection_at, delivery_due_at, handling_notes,
    estimated_amount, currency, created_by, client_request_id
  ) VALUES (
    _customer_id, _service_request_id, _booking_id,
    btrim(_description), btrim(_category), _packages,
    _weight, _length_cm, _width_cm, _height_cm,
    btrim(_collection_address), btrim(_delivery_address),
    NULLIF(btrim(COALESCE(_collection_contact, '')), ''),
    NULLIF(btrim(COALESCE(_collection_phone, '')), ''),
    NULLIF(btrim(COALESCE(_delivery_contact, '')), ''),
    NULLIF(btrim(COALESCE(_delivery_phone, '')), ''),
    public.cargo_at(_collection_at), public.cargo_at(_delivery_due),
    NULLIF(btrim(COALESCE(_handling, '')), ''),
    estimate, money_code, auth.uid(), _request_id
  )
  RETURNING * INTO created;

  RETURN jsonb_build_object('id', created.id, 'reference', created.reference, 'status', created.status);
END;
$$;

CREATE OR REPLACE FUNCTION public.update_cargo_order(
  _order_id uuid,
  _description text,
  _category text,
  _packages integer,
  _weight numeric,
  _length_cm numeric,
  _width_cm numeric,
  _height_cm numeric,
  _collection_address text,
  _delivery_address text,
  _collection_contact text,
  _collection_phone text,
  _delivery_contact text,
  _delivery_phone text,
  _collection_at timestamp,
  _delivery_due timestamp,
  _handling text,
  _estimated_amount numeric
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  row public.cargo_orders;
  estimate numeric;
BEGIN
  IF auth.uid() IS NULL OR NOT public.cargo_actor_allowed() THEN
    RAISE EXCEPTION 'You cannot change this cargo order.';
  END IF;
  SELECT * INTO row FROM public.cargo_orders WHERE id = _order_id;
  IF row.id IS NULL THEN
    RAISE EXCEPTION 'That cargo order was not found.';
  END IF;
  IF row.status IN ('cancelled', 'returned') THEN
    RAISE EXCEPTION 'A closed cargo order cannot be edited.';
  END IF;
  IF _packages IS NULL OR _packages < 1 OR _packages > 500 THEN
    RAISE EXCEPTION 'Packages must be between 1 and 500.';
  END IF;
  IF NULLIF(btrim(COALESCE(_description, '')), '') IS NULL
     OR NULLIF(btrim(COALESCE(_category, '')), '') IS NULL
     OR NULLIF(btrim(COALESCE(_collection_address, '')), '') IS NULL
     OR NULLIF(btrim(COALESCE(_delivery_address, '')), '') IS NULL THEN
    RAISE EXCEPTION 'Description, category, collection address and delivery address are required.';
  END IF;
  IF row.booking_id IS NOT NULL AND public.cargo_catalogue_amount(row.booking_id) > 0 THEN
    estimate := row.estimated_amount;
  ELSE
    estimate := COALESCE(_estimated_amount, row.estimated_amount, 0);
  END IF;
  IF estimate < 0 THEN
    RAISE EXCEPTION 'The estimated charge cannot be negative.';
  END IF;

  UPDATE public.cargo_orders
  SET
    description = btrim(_description),
    category = btrim(_category),
    packages = _packages,
    weight_kg = _weight,
    length_cm = _length_cm,
    width_cm = _width_cm,
    height_cm = _height_cm,
    collection_address = btrim(_collection_address),
    delivery_address = btrim(_delivery_address),
    collection_contact = NULLIF(btrim(COALESCE(_collection_contact, '')), ''),
    collection_phone = NULLIF(btrim(COALESCE(_collection_phone, '')), ''),
    delivery_contact = NULLIF(btrim(COALESCE(_delivery_contact, '')), ''),
    delivery_phone = NULLIF(btrim(COALESCE(_delivery_phone, '')), ''),
    collection_at = public.cargo_at(_collection_at),
    delivery_due_at = public.cargo_at(_delivery_due),
    handling_notes = NULLIF(btrim(COALESCE(_handling, '')), ''),
    estimated_amount = estimate
  WHERE id = _order_id
  RETURNING * INTO row;

  RETURN jsonb_build_object('id', row.id, 'reference', row.reference, 'status', row.status);
END;
$$;

CREATE OR REPLACE FUNCTION public.set_cargo_order_status(_order_id uuid, _status text)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  row public.cargo_orders;
BEGIN
  IF auth.uid() IS NULL OR NOT public.cargo_actor_allowed() THEN
    RAISE EXCEPTION 'You cannot change this cargo order.';
  END IF;
  IF _status NOT IN ('pending', 'confirmed', 'cancelled', 'returned') THEN
    RAISE EXCEPTION 'Unknown cargo order status.';
  END IF;
  UPDATE public.cargo_orders
  SET status = _status
  WHERE id = _order_id
  RETURNING * INTO row;
  IF row.id IS NULL THEN
    RAISE EXCEPTION 'That cargo order was not found.';
  END IF;
  RETURN jsonb_build_object('id', row.id, 'status', row.status);
END;
$$;

CREATE OR REPLACE FUNCTION public.create_cargo_shipment(_order_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  created public.cargo_shipments;
BEGIN
  IF auth.uid() IS NULL OR NOT public.cargo_actor_allowed() THEN
    RAISE EXCEPTION 'You cannot create a shipment.';
  END IF;
  IF EXISTS (SELECT 1 FROM public.cargo_shipments WHERE cargo_order_id = _order_id) THEN
    RAISE EXCEPTION 'This order already has a shipment.';
  END IF;
  INSERT INTO public.cargo_shipments (cargo_order_id, created_by)
  VALUES (_order_id, auth.uid())
  RETURNING * INTO created;
  RETURN jsonb_build_object('id', created.id, 'reference', created.reference, 'status', created.status);
END;
$$;

CREATE OR REPLACE FUNCTION public.set_cargo_shipment_status(
  _shipment_id uuid,
  _status text,
  _failure_reason text
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  row public.cargo_shipments;
BEGIN
  IF auth.uid() IS NULL OR NOT public.cargo_actor_allowed() THEN
    RAISE EXCEPTION 'You cannot change this shipment.';
  END IF;
  IF _status NOT IN (
    'pending', 'confirmed', 'awaiting_collection', 'collected', 'awaiting_dispatch',
    'dispatched', 'in_transit', 'out_for_delivery', 'delivered', 'failed_delivery',
    'returned', 'cancelled'
  ) THEN
    RAISE EXCEPTION 'Unknown shipment status.';
  END IF;
  UPDATE public.cargo_shipments
  SET
    status = _status,
    failure_reason = CASE
      WHEN _status = 'failed_delivery' THEN NULLIF(btrim(COALESCE(_failure_reason, '')), '')
      ELSE failure_reason
    END
  WHERE id = _shipment_id
  RETURNING * INTO row;
  IF row.id IS NULL THEN
    RAISE EXCEPTION 'That shipment was not found.';
  END IF;
  RETURN jsonb_build_object('id', row.id, 'reference', row.reference, 'status', row.status);
END;
$$;

CREATE OR REPLACE FUNCTION public.assign_cargo_shipment(
  _shipment_id uuid,
  _driver_id uuid,
  _vehicle_id uuid
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  row public.cargo_shipments;
  parent public.cargo_orders;
  window_end timestamptz;
  caller_is_manager boolean;
BEGIN
  IF auth.uid() IS NULL OR NOT public.cargo_actor_allowed() THEN
    RAISE EXCEPTION 'You cannot assign this shipment.';
  END IF;
  SELECT * INTO row FROM public.cargo_shipments WHERE id = _shipment_id;
  IF row.id IS NULL THEN
    RAISE EXCEPTION 'That shipment was not found.';
  END IF;
  IF row.status IN ('delivered', 'cancelled', 'returned') THEN
    RAISE EXCEPTION 'A closed shipment cannot be assigned.';
  END IF;
  SELECT * INTO parent FROM public.cargo_orders WHERE id = row.cargo_order_id;
  IF _driver_id IS NOT NULL OR _vehicle_id IS NOT NULL THEN
    IF parent.collection_at IS NULL THEN
      RAISE EXCEPTION 'Set a collection time before assigning a driver or vehicle.';
    END IF;
  END IF;
  window_end := COALESCE(parent.delivery_due_at, parent.collection_at + interval '24 hours');
  caller_is_manager := public.has_role(auth.uid(), 'manager')
    AND NOT public.is_super_admin(auth.uid())
    AND NOT public.has_role(auth.uid(), 'admin');

  IF _driver_id IS NOT NULL THEN
    IF NOT public.has_role(_driver_id, 'driver') OR public.employment_blocks_staff(_driver_id) THEN
      RAISE EXCEPTION 'That person is not an active driver.';
    END IF;
    IF caller_is_manager AND NOT public.same_department(auth.uid(), _driver_id) THEN
      RAISE EXCEPTION 'Managers can assign only within their own department.';
    END IF;
    IF EXISTS (
      SELECT 1
      FROM public.cargo_shipments other
      JOIN public.cargo_orders other_order ON other_order.id = other.cargo_order_id
      WHERE other.driver_id = _driver_id
        AND other.id <> row.id
        AND other.status NOT IN ('delivered', 'cancelled', 'returned', 'failed_delivery')
        AND other_order.collection_at IS NOT NULL
        AND other_order.collection_at < window_end
        AND COALESCE(other_order.delivery_due_at, other_order.collection_at + interval '24 hours') > parent.collection_at
    ) OR EXISTS (
      SELECT 1
      FROM public.work_assignments assignment
      JOIN public.airport_transfers transfer ON transfer.id = assignment.transfer_id
      JOIN public.bookings booking ON booking.id = transfer.booking_id
      WHERE assignment.kind = 'driver'
        AND assignment.assignee_id = _driver_id
        AND transfer.stage <> 'completed'
        AND booking.status <> 'cancelled'
        AND transfer.arrival_at IS NOT NULL
        AND transfer.arrival_at < window_end
        AND transfer.arrival_at + interval '12 hours' > parent.collection_at
    ) THEN
      RAISE EXCEPTION 'That driver is already assigned during this collection window.';
    END IF;
  END IF;

  IF _vehicle_id IS NOT NULL THEN
    IF public.vehicle_has_conflict(
      _vehicle_id,
      parent.collection_at,
      window_end,
      NULL,
      NULL,
      parent.booking_id
    ) THEN
      RAISE EXCEPTION 'This vehicle is already booked for those dates';
    END IF;
    IF EXISTS (
      SELECT 1
      FROM public.cargo_shipments other
      JOIN public.cargo_orders other_order ON other_order.id = other.cargo_order_id
      WHERE other.vehicle_id = _vehicle_id
        AND other.id <> row.id
        AND other.status NOT IN ('delivered', 'cancelled', 'returned', 'failed_delivery')
        AND other_order.collection_at IS NOT NULL
        AND other_order.collection_at < window_end
        AND COALESCE(other_order.delivery_due_at, other_order.collection_at + interval '24 hours') > parent.collection_at
    ) THEN
      RAISE EXCEPTION 'This vehicle is already booked for those dates';
    END IF;
  END IF;

  UPDATE public.cargo_shipments
  SET driver_id = _driver_id, vehicle_id = _vehicle_id
  WHERE id = row.id
  RETURNING * INTO row;
  RETURN jsonb_build_object('id', row.id, 'driver_id', row.driver_id, 'vehicle_id', row.vehicle_id, 'status', row.status);
END;
$$;

CREATE OR REPLACE FUNCTION public.update_cargo_movement(
  _shipment_id uuid,
  _collected_at timestamp,
  _delivered_at timestamp,
  _delivery_notes text,
  _failure_reason text
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  row public.cargo_shipments;
BEGIN
  IF auth.uid() IS NULL OR NOT public.cargo_actor_allowed() THEN
    RAISE EXCEPTION 'You cannot change this shipment.';
  END IF;
  UPDATE public.cargo_shipments
  SET
    collected_at = public.cargo_at(_collected_at),
    delivered_at = public.cargo_at(_delivered_at),
    delivery_notes = NULLIF(btrim(COALESCE(_delivery_notes, '')), ''),
    failure_reason = NULLIF(btrim(COALESCE(_failure_reason, '')), '')
  WHERE id = _shipment_id
    AND status NOT IN ('cancelled', 'returned')
  RETURNING * INTO row;
  IF row.id IS NULL THEN
    RAISE EXCEPTION 'That shipment was not found.';
  END IF;
  RETURN jsonb_build_object('id', row.id, 'status', row.status);
END;
$$;

REVOKE ALL ON FUNCTION public.cargo_actor_allowed() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.cargo_actor_allowed() TO authenticated;
REVOKE ALL ON FUNCTION public.cargo_order_transition_allowed(text, text) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.cargo_shipment_transition_allowed(text, text) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.cargo_catalogue_amount(uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.cargo_at(timestamp) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.create_cargo_order(uuid, text, text, integer, numeric, numeric, numeric, numeric, text, text, text, text, text, text, timestamp, timestamp, text, numeric, uuid, uuid, uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.update_cargo_order(uuid, text, text, integer, numeric, numeric, numeric, numeric, text, text, text, text, text, text, timestamp, timestamp, text, numeric) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.set_cargo_order_status(uuid, text) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.create_cargo_shipment(uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.set_cargo_shipment_status(uuid, text, text) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.assign_cargo_shipment(uuid, uuid, uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.update_cargo_movement(uuid, timestamp, timestamp, text, text) FROM PUBLIC, anon;

GRANT EXECUTE ON FUNCTION public.create_cargo_order(uuid, text, text, integer, numeric, numeric, numeric, numeric, text, text, text, text, text, text, timestamp, timestamp, text, numeric, uuid, uuid, uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.update_cargo_order(uuid, text, text, integer, numeric, numeric, numeric, numeric, text, text, text, text, text, text, timestamp, timestamp, text, numeric) TO authenticated;
GRANT EXECUTE ON FUNCTION public.set_cargo_order_status(uuid, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.create_cargo_shipment(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.set_cargo_shipment_status(uuid, text, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.assign_cargo_shipment(uuid, uuid, uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.update_cargo_movement(uuid, timestamp, timestamp, text, text) TO authenticated;

DROP POLICY IF EXISTS "Staff read cargo orders" ON public.cargo_orders;
CREATE POLICY "Staff read cargo orders" ON public.cargo_orders
  FOR SELECT TO authenticated
  USING (
    user_id = auth.uid()
    OR public.role_is_active(auth.uid(), ARRAY['super_admin', 'admin', 'manager', 'operations', 'support', 'finance']::public.app_role[])
  );
DROP POLICY IF EXISTS "Operations create cargo orders" ON public.cargo_orders;
CREATE POLICY "Operations create cargo orders" ON public.cargo_orders
  FOR INSERT TO authenticated
  WITH CHECK (public.cargo_actor_allowed());
DROP POLICY IF EXISTS "Operations update cargo orders" ON public.cargo_orders;
CREATE POLICY "Operations update cargo orders" ON public.cargo_orders
  FOR UPDATE TO authenticated
  USING (public.cargo_actor_allowed())
  WITH CHECK (public.cargo_actor_allowed());
DROP POLICY IF EXISTS "Administrators delete cargo orders" ON public.cargo_orders;
CREATE POLICY "Administrators delete cargo orders" ON public.cargo_orders
  FOR DELETE TO authenticated
  USING (public.role_is_active(auth.uid(), ARRAY['super_admin', 'admin']::public.app_role[]));

DROP POLICY IF EXISTS "Staff read cargo shipments" ON public.cargo_shipments;
CREATE POLICY "Staff read cargo shipments" ON public.cargo_shipments
  FOR SELECT TO authenticated
  USING (
    EXISTS (
      SELECT 1 FROM public.cargo_orders parent
      WHERE parent.id = cargo_shipments.cargo_order_id
        AND (
          parent.user_id = auth.uid()
          OR public.role_is_active(auth.uid(), ARRAY['super_admin', 'admin', 'manager', 'operations', 'support', 'finance']::public.app_role[])
        )
    )
  );
DROP POLICY IF EXISTS "Operations create cargo shipments" ON public.cargo_shipments;
CREATE POLICY "Operations create cargo shipments" ON public.cargo_shipments
  FOR INSERT TO authenticated
  WITH CHECK (public.cargo_actor_allowed());
DROP POLICY IF EXISTS "Operations update cargo shipments" ON public.cargo_shipments;
CREATE POLICY "Operations update cargo shipments" ON public.cargo_shipments
  FOR UPDATE TO authenticated
  USING (public.cargo_actor_allowed())
  WITH CHECK (public.cargo_actor_allowed());
DROP POLICY IF EXISTS "Administrators delete cargo shipments" ON public.cargo_shipments;
CREATE POLICY "Administrators delete cargo shipments" ON public.cargo_shipments
  FOR DELETE TO authenticated
  USING (public.role_is_active(auth.uid(), ARRAY['super_admin', 'admin']::public.app_role[]));

DROP POLICY IF EXISTS "Staff read cargo tracking" ON public.cargo_tracking_events;
CREATE POLICY "Staff read cargo tracking" ON public.cargo_tracking_events
  FOR SELECT TO authenticated
  USING (
    EXISTS (
      SELECT 1
      FROM public.cargo_shipments shipment
      JOIN public.cargo_orders parent ON parent.id = shipment.cargo_order_id
      WHERE shipment.id = cargo_tracking_events.shipment_id
        AND (
          parent.user_id = auth.uid()
          OR public.role_is_active(auth.uid(), ARRAY['super_admin', 'admin', 'manager', 'operations', 'support', 'finance']::public.app_role[])
        )
    )
  );

DROP POLICY IF EXISTS "Operations read cargo audit" ON public.audit_logs;
CREATE POLICY "Operations read cargo audit" ON public.audit_logs
  FOR SELECT TO authenticated
  USING (
    entity_type IN ('cargo_orders', 'cargo_shipments')
    AND public.role_is_active(auth.uid(), ARRAY['manager', 'operations']::public.app_role[])
  );

DROP TRIGGER IF EXISTS cargo_orders_audit ON public.cargo_orders;
CREATE TRIGGER cargo_orders_audit
  AFTER INSERT OR UPDATE ON public.cargo_orders
  FOR EACH ROW EXECUTE FUNCTION public.log_row_audit();

DROP TRIGGER IF EXISTS cargo_shipments_audit ON public.cargo_shipments;
CREATE TRIGGER cargo_shipments_audit
  AFTER INSERT OR UPDATE ON public.cargo_shipments
  FOR EACH ROW EXECUTE FUNCTION public.log_row_audit();

DO $$
BEGIN
  BEGIN
    ALTER PUBLICATION supabase_realtime ADD TABLE public.cargo_orders;
  EXCEPTION WHEN duplicate_object THEN NULL;
  END;
  BEGIN
    ALTER PUBLICATION supabase_realtime ADD TABLE public.cargo_shipments;
  EXCEPTION WHEN duplicate_object THEN NULL;
  END;
END $$;
