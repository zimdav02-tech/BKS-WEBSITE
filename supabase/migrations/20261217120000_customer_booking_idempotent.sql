-- Customer booking stays on the existing bookings, booking_services and airport_transfers tables.
-- A repeated submit with the same request id returns the original booking.
-- The booking total may change only when it matches the sum of catalogue line amounts.
-- Payment policies, role grants and the designated Super Admin functions are unchanged.

ALTER TABLE public.bookings
  ADD COLUMN IF NOT EXISTS client_request_id uuid;

CREATE UNIQUE INDEX IF NOT EXISTS bookings_client_request_unique
  ON public.bookings (user_id, client_request_id)
  WHERE client_request_id IS NOT NULL;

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
     OR NEW.currency IS DISTINCT FROM OLD.currency
     OR NEW.reference IS DISTINCT FROM OLD.reference THEN
    RAISE EXCEPTION 'You cannot change booking status, ownership, or amount.';
  END IF;
  IF NEW.total_amount IS DISTINCT FROM OLD.total_amount
     AND NEW.total_amount IS DISTINCT FROM (
       SELECT COALESCE(SUM(amount), 0)
       FROM public.booking_services
       WHERE booking_id = NEW.id
     ) THEN
    RAISE EXCEPTION 'You cannot change booking status, ownership, or amount.';
  END IF;
  RETURN NEW;
END;
$$;

DROP FUNCTION IF EXISTS public.submit_customer_booking(text, uuid, uuid, timestamp, timestamp, integer, text, text, text, text, text, text, integer);

CREATE OR REPLACE FUNCTION public.submit_customer_booking(
  _kind text,
  _apartment_id uuid DEFAULT NULL,
  _vehicle_id uuid DEFAULT NULL,
  _start timestamp DEFAULT NULL,
  _end timestamp DEFAULT NULL,
  _guests integer DEFAULT NULL,
  _notes text DEFAULT NULL,
  _pickup text DEFAULT NULL,
  _airport text DEFAULT NULL,
  _destination text DEFAULT NULL,
  _flight_number text DEFAULT NULL,
  _airline text DEFAULT NULL,
  _passengers integer DEFAULT NULL,
  _request_id uuid DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_user uuid := auth.uid();
  v_start timestamptz;
  v_end timestamptz;
  v_start_date date;
  v_end_date date;
  v_quote jsonb;
  v_notes text := NULLIF(btrim(COALESCE(_notes, '')), '');
  v_pickup text := NULLIF(btrim(COALESCE(_pickup, '')), '');
  v_airport text := NULLIF(btrim(COALESCE(_airport, '')), '');
  v_destination text := NULLIF(btrim(COALESCE(_destination, '')), '');
  v_flight text := NULLIF(btrim(COALESCE(_flight_number, '')), '');
  v_airline text := NULLIF(btrim(COALESCE(_airline, '')), '');
  v_details jsonb := '{}'::jsonb;
  v_booking_id uuid;
  v_reference text;
  v_total numeric;
  v_status public.booking_status;
  v_stage public.booking_stage;
BEGIN
  IF v_user IS NULL THEN
    RAISE EXCEPTION 'Sign in to submit a booking';
  END IF;
  IF _kind NOT IN ('apartment', 'vehicle', 'airport_transfer') THEN
    RAISE EXCEPTION 'This service cannot be booked here';
  END IF;

  IF _request_id IS NOT NULL THEN
    SELECT id, reference, total_amount, status, stage
      INTO v_booking_id, v_reference, v_total, v_status, v_stage
    FROM public.bookings
    WHERE user_id = v_user AND client_request_id = _request_id;
    IF v_booking_id IS NOT NULL THEN
      RETURN jsonb_build_object(
        'id', v_booking_id,
        'reference', v_reference,
        'total_amount', v_total,
        'currency', 'ZMW',
        'status', v_status,
        'stage', v_stage
      );
    END IF;
  END IF;

  IF v_notes IS NOT NULL AND length(v_notes) > 2000 THEN
    RAISE EXCEPTION 'Notes must be 2000 characters or fewer';
  END IF;

  IF _kind = 'apartment' THEN
    IF _guests IS NULL OR _guests < 1 OR _guests > 30 THEN
      RAISE EXCEPTION 'Enter the number of guests';
    END IF;
    IF _start IS NULL OR _end IS NULL OR _end::date <= _start::date THEN
      RAISE EXCEPTION 'Check-out must be after check-in';
    END IF;
    IF _start::date < (timezone('Africa/Lusaka', now()))::date THEN
      RAISE EXCEPTION 'Check-in cannot be in the past';
    END IF;
    v_start := (_start::date + time '14:00') AT TIME ZONE 'Africa/Lusaka';
    v_end := (_end::date + time '10:00') AT TIME ZONE 'Africa/Lusaka';
    v_start_date := _start::date;
    v_end_date := _end::date;
    IF NOT public.is_apartment_available(_apartment_id, v_start, v_end, NULL) THEN
      RAISE EXCEPTION 'These dates are no longer available for this apartment';
    END IF;
    v_details := jsonb_build_object('guests', _guests);
  ELSIF _kind = 'vehicle' THEN
    IF v_pickup IS NULL OR length(v_pickup) > 200 THEN
      RAISE EXCEPTION 'Enter a pickup location';
    END IF;
    IF _start IS NULL OR _end IS NULL OR _end <= _start THEN
      RAISE EXCEPTION 'The return must be after the pickup';
    END IF;
    v_start := _start AT TIME ZONE 'Africa/Lusaka';
    v_end := _end AT TIME ZONE 'Africa/Lusaka';
    IF v_start < now() - interval '15 minutes' THEN
      RAISE EXCEPTION 'Pickup time cannot be in the past';
    END IF;
    IF public.vehicle_has_conflict(_vehicle_id, v_start, v_end, NULL, NULL, NULL) THEN
      RAISE EXCEPTION 'This vehicle is already booked for those dates';
    END IF;
    v_start_date := (timezone('Africa/Lusaka', v_start))::date;
    v_end_date := (timezone('Africa/Lusaka', v_end))::date;
    v_details := jsonb_build_object('pickup', v_pickup);
  ELSE
    IF v_airport IS NULL OR length(v_airport) > 120 THEN
      RAISE EXCEPTION 'Enter the airport';
    END IF;
    IF v_pickup IS NULL OR length(v_pickup) > 200 THEN
      RAISE EXCEPTION 'Enter the pickup location';
    END IF;
    IF v_destination IS NULL OR length(v_destination) > 200 THEN
      RAISE EXCEPTION 'Enter the destination';
    END IF;
    IF _passengers IS NULL OR _passengers < 1 OR _passengers > 30 THEN
      RAISE EXCEPTION 'Enter the number of passengers';
    END IF;
    IF v_flight IS NOT NULL AND length(v_flight) > 40 THEN
      RAISE EXCEPTION 'Flight number is too long';
    END IF;
    IF v_airline IS NOT NULL AND length(v_airline) > 80 THEN
      RAISE EXCEPTION 'Airline name is too long';
    END IF;
    IF _start IS NULL THEN
      RAISE EXCEPTION 'Choose a pickup date and time';
    END IF;
    v_start := _start AT TIME ZONE 'Africa/Lusaka';
    v_end := v_start + interval '12 hours';
    IF v_start < now() - interval '15 minutes' THEN
      RAISE EXCEPTION 'Pickup time cannot be in the past';
    END IF;
    IF _vehicle_id IS NOT NULL
       AND public.vehicle_has_conflict(_vehicle_id, v_start, v_end, NULL, NULL, NULL) THEN
      RAISE EXCEPTION 'This vehicle is already booked for those dates';
    END IF;
    v_start_date := (timezone('Africa/Lusaka', v_start))::date;
    v_end_date := v_start_date;
    v_details := jsonb_strip_nulls(jsonb_build_object(
      'pickup', v_pickup,
      'destination', v_destination,
      'airline', v_airline,
      'passengers', _passengers,
      'flight_number', v_flight
    ));
  END IF;

  v_quote := public.catalogue_service_amount(_kind, _apartment_id, _vehicle_id, v_start, v_end);
  v_reference := 'BKS-' || to_char(now(), 'YYYY') || '-' || lpad(nextval('public.booking_ref_seq')::text, 6, '0');

  WITH inserted AS (
    INSERT INTO public.bookings (
      user_id, reference, title, status, stage, start_date, end_date, total_amount, currency, notes, client_request_id
    ) VALUES (
      v_user,
      v_reference,
      v_quote->>'label',
      'pending',
      'submitted',
      v_start_date,
      v_end_date,
      0,
      'ZMW',
      v_notes,
      _request_id
    )
    ON CONFLICT (user_id, client_request_id) WHERE client_request_id IS NOT NULL
    DO NOTHING
    RETURNING id, reference
  )
  SELECT id, reference INTO v_booking_id, v_reference FROM inserted;

  IF v_booking_id IS NULL THEN
    SELECT id, reference, total_amount, status, stage
      INTO v_booking_id, v_reference, v_total, v_status, v_stage
    FROM public.bookings
    WHERE user_id = v_user AND client_request_id = _request_id;
    IF v_booking_id IS NULL THEN
      RAISE EXCEPTION 'This booking could not be saved';
    END IF;
    RETURN jsonb_build_object(
      'id', v_booking_id,
      'reference', v_reference,
      'total_amount', v_total,
      'currency', 'ZMW',
      'status', v_status,
      'stage', v_stage
    );
  END IF;

  INSERT INTO public.booking_services (
    booking_id, kind, label, apartment_id, vehicle_id, start_at, end_at, amount, details
  ) VALUES (
    v_booking_id,
    _kind::public.service_kind,
    v_quote->>'label',
    CASE WHEN _kind = 'apartment' THEN _apartment_id ELSE NULL END,
    CASE WHEN _kind = 'apartment' THEN NULL ELSE _vehicle_id END,
    v_start,
    v_end,
    (v_quote->>'amount')::numeric,
    v_details
  );

  IF _kind = 'airport_transfer' THEN
    INSERT INTO public.airport_transfers (
      booking_id, user_id, flight_number, airport, arrival_at, pickup_location, vehicle_id, stage
    ) VALUES (
      v_booking_id,
      v_user,
      v_flight,
      v_airport,
      v_start,
      v_pickup,
      _vehicle_id,
      'flight_scheduled'
    );
  END IF;

  UPDATE public.bookings
  SET total_amount = (
    SELECT COALESCE(SUM(amount), 0)
    FROM public.booking_services
    WHERE booking_id = v_booking_id
  )
  WHERE id = v_booking_id
  RETURNING total_amount, status, stage INTO v_total, v_status, v_stage;

  RETURN jsonb_build_object(
    'id', v_booking_id,
    'reference', v_reference,
    'total_amount', v_total,
    'currency', 'ZMW',
    'status', v_status,
    'stage', v_stage
  );
END;
$$;

REVOKE ALL ON FUNCTION public.submit_customer_booking(text, uuid, uuid, timestamp, timestamp, integer, text, text, text, text, text, text, integer, uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.submit_customer_booking(text, uuid, uuid, timestamp, timestamp, integer, text, text, text, text, text, text, integer, uuid) TO authenticated;
