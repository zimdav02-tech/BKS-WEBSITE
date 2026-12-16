-- Customer booking submission.
-- Adds a priced, atomic submit path for apartments, car hire and airport transfers.
-- Does not add tables, enum values, or policies, and does not change existing rows.
-- Customers still cannot update bookings, approve them, or insert airport transfers directly.
-- Non-staff inserts are forced to pending / submitted, and service amounts are taken from
-- apartments.nightly_rate and vehicles.daily_rate / hourly_rate. The browser cannot set the total.

CREATE OR REPLACE FUNCTION public.catalogue_service_amount(
  _kind text,
  _apartment_id uuid,
  _vehicle_id uuid,
  _start timestamptz,
  _end timestamptz
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_name text;
  v_active boolean;
  v_nightly numeric;
  v_daily numeric;
  v_hourly numeric;
  v_status public.vehicle_status;
  v_hold public.vehicle_status;
  v_nights integer;
  v_hours numeric;
  v_days integer;
  v_rate numeric;
  v_quantity numeric;
  v_unit text;
  v_amount numeric;
  v_priced boolean;
  v_message text;
BEGIN
  IF _kind = 'apartment' THEN
    IF _apartment_id IS NULL THEN
      RAISE EXCEPTION 'Choose an apartment';
    END IF;
    IF _start IS NULL OR _end IS NULL THEN
      RAISE EXCEPTION 'Choose a check-in and check-out date';
    END IF;
    SELECT name, is_active, nightly_rate
      INTO v_name, v_active, v_nightly
    FROM public.apartments
    WHERE id = _apartment_id;
    IF NOT FOUND OR v_active IS NOT TRUE THEN
      RAISE EXCEPTION 'This apartment is not available';
    END IF;
    v_nights := (timezone('Africa/Lusaka', _end))::date - (timezone('Africa/Lusaka', _start))::date;
    IF v_nights < 1 THEN
      RAISE EXCEPTION 'Check-out must be after check-in';
    END IF;
    IF v_nights > 366 THEN
      RAISE EXCEPTION 'A stay can cover at most 366 nights';
    END IF;
    v_rate := COALESCE(v_nightly, 0);
    v_quantity := v_nights;
    v_unit := 'night';
    v_amount := round(v_rate * v_quantity, 2);
    v_priced := v_rate > 0;
    v_message := CASE
      WHEN v_priced THEN NULL
      ELSE 'This apartment has no nightly rate yet. The team will confirm the fare.'
    END;

  ELSIF _kind = 'vehicle' THEN
    IF _vehicle_id IS NULL THEN
      RAISE EXCEPTION 'Choose a vehicle';
    END IF;
    IF _start IS NULL OR _end IS NULL OR _end <= _start THEN
      RAISE EXCEPTION 'The return must be after the pickup';
    END IF;
    SELECT name, is_active, daily_rate, hourly_rate, status, service_hold
      INTO v_name, v_active, v_daily, v_hourly, v_status, v_hold
    FROM public.vehicles
    WHERE id = _vehicle_id;
    IF NOT FOUND OR v_active IS NOT TRUE
       OR v_status IN ('maintenance', 'unavailable')
       OR v_hold IN ('maintenance', 'unavailable') THEN
      RAISE EXCEPTION 'This vehicle is not available';
    END IF;
    v_hours := EXTRACT(EPOCH FROM (_end - _start)) / 3600.0;
    IF v_hours > 366 * 24 THEN
      RAISE EXCEPTION 'Car hire can cover at most 366 days';
    END IF;
    IF COALESCE(v_daily, 0) > 0 THEN
      v_days := GREATEST(1, CEIL(v_hours / 24.0)::integer);
      v_rate := v_daily;
      v_quantity := v_days;
      v_unit := 'day';
    ELSIF COALESCE(v_hourly, 0) > 0 THEN
      v_rate := v_hourly;
      v_quantity := GREATEST(1, CEIL(v_hours)::integer);
      v_unit := 'hour';
    ELSE
      v_rate := 0;
      v_quantity := GREATEST(1, CEIL(v_hours / 24.0)::integer);
      v_unit := 'day';
    END IF;
    v_amount := round(v_rate * v_quantity, 2);
    v_priced := v_rate > 0;
    v_message := CASE
      WHEN v_priced THEN NULL
      ELSE 'This vehicle has no hire rate yet. The team will confirm the fare.'
    END;

  ELSIF _kind = 'airport_transfer' THEN
    IF _start IS NULL THEN
      RAISE EXCEPTION 'Choose a pickup date and time';
    END IF;
    IF _vehicle_id IS NULL THEN
      v_name := 'Airport transfer';
      v_rate := 0;
      v_quantity := 1;
      v_unit := 'unassigned';
      v_amount := 0;
      v_priced := false;
      v_message := 'No vehicle selected. The fare is confirmed when a vehicle is assigned.';
    ELSE
      SELECT name, is_active, daily_rate, hourly_rate, status, service_hold
        INTO v_name, v_active, v_daily, v_hourly, v_status, v_hold
      FROM public.vehicles
      WHERE id = _vehicle_id;
      IF NOT FOUND OR v_active IS NOT TRUE
         OR v_status IN ('maintenance', 'unavailable')
         OR v_hold IN ('maintenance', 'unavailable') THEN
        RAISE EXCEPTION 'This vehicle is not available';
      END IF;
      IF COALESCE(v_daily, 0) > 0 THEN
        v_rate := v_daily;
        v_unit := 'day';
      ELSIF COALESCE(v_hourly, 0) > 0 THEN
        v_rate := v_hourly;
        v_unit := 'hour';
      ELSE
        v_rate := 0;
        v_unit := 'day';
      END IF;
      v_quantity := 1;
      v_amount := round(v_rate, 2);
      v_priced := v_rate > 0;
      v_message := CASE
        WHEN v_priced THEN NULL
        ELSE 'This vehicle has no hire rate yet. The team will confirm the fare.'
      END;
    END IF;
  ELSE
    RAISE EXCEPTION 'This service cannot be booked here';
  END IF;

  RETURN jsonb_build_object(
    'amount', v_amount,
    'rate', v_rate,
    'quantity', v_quantity,
    'rate_unit', v_unit,
    'currency', 'ZMW',
    'label', v_name,
    'priced', v_priced,
    'message', v_message
  );
END;
$$;

REVOKE ALL ON FUNCTION public.catalogue_service_amount(text, uuid, uuid, timestamptz, timestamptz) FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION public.quote_customer_booking(
  _kind text,
  _apartment_id uuid DEFAULT NULL,
  _vehicle_id uuid DEFAULT NULL,
  _start timestamp DEFAULT NULL,
  _end timestamp DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_start timestamptz;
  v_end timestamptz;
  v_quote jsonb;
  v_available boolean := true;
  v_message text;
BEGIN
  IF _kind = 'apartment' THEN
    IF _start IS NULL OR _end IS NULL THEN
      RAISE EXCEPTION 'Choose a check-in and check-out date';
    END IF;
    IF _start::date < (timezone('Africa/Lusaka', now()))::date THEN
      RAISE EXCEPTION 'Check-in cannot be in the past';
    END IF;
    v_start := (_start::date + time '14:00') AT TIME ZONE 'Africa/Lusaka';
    v_end := (_end::date + time '10:00') AT TIME ZONE 'Africa/Lusaka';
  ELSIF _kind = 'airport_transfer' THEN
    IF _start IS NULL THEN
      RAISE EXCEPTION 'Choose a pickup date and time';
    END IF;
    v_start := _start AT TIME ZONE 'Africa/Lusaka';
    v_end := v_start + interval '12 hours';
    IF v_start < now() - interval '15 minutes' THEN
      RAISE EXCEPTION 'Pickup time cannot be in the past';
    END IF;
  ELSE
    IF _start IS NULL OR _end IS NULL THEN
      RAISE EXCEPTION 'Choose a pickup and return time';
    END IF;
    v_start := _start AT TIME ZONE 'Africa/Lusaka';
    v_end := _end AT TIME ZONE 'Africa/Lusaka';
    IF v_start < now() - interval '15 minutes' THEN
      RAISE EXCEPTION 'Pickup time cannot be in the past';
    END IF;
  END IF;

  v_quote := public.catalogue_service_amount(_kind, _apartment_id, _vehicle_id, v_start, v_end);

  IF _kind = 'apartment' THEN
    v_available := public.is_apartment_available(_apartment_id, v_start, v_end, NULL);
    IF NOT v_available THEN
      v_message := 'These dates are no longer available for this apartment';
    END IF;
  ELSIF _vehicle_id IS NOT NULL THEN
    IF public.vehicle_has_conflict(_vehicle_id, v_start, v_end, NULL, NULL, NULL) THEN
      v_available := false;
      v_message := 'This vehicle is already booked for those dates';
    END IF;
  END IF;

  RETURN v_quote || jsonb_build_object(
    'ok', true,
    'available', v_available,
    'message', COALESCE(v_message, v_quote->>'message')
  );
EXCEPTION
  WHEN OTHERS THEN
    RETURN jsonb_build_object(
      'ok', false,
      'available', false,
      'priced', false,
      'amount', NULL,
      'rate', NULL,
      'quantity', NULL,
      'rate_unit', NULL,
      'currency', 'ZMW',
      'label', NULL,
      'message', SQLERRM
    );
END;
$$;

REVOKE ALL ON FUNCTION public.quote_customer_booking(text, uuid, uuid, timestamp, timestamp) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.quote_customer_booking(text, uuid, uuid, timestamp, timestamp) TO anon, authenticated;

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
  _passengers integer DEFAULT NULL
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

  INSERT INTO public.bookings (
    user_id, reference, title, status, stage, start_date, end_date, total_amount, currency, notes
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
    v_notes
  )
  RETURNING id, reference INTO v_booking_id, v_reference;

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

REVOKE ALL ON FUNCTION public.submit_customer_booking(text, uuid, uuid, timestamp, timestamp, integer, text, text, text, text, text, text, integer) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.submit_customer_booking(text, uuid, uuid, timestamp, timestamp, integer, text, text, text, text, text, text, integer) TO authenticated;

CREATE OR REPLACE FUNCTION public.enforce_customer_booking_defaults()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  IF auth.uid() IS NULL OR public.is_staff(auth.uid()) THEN
    RETURN NEW;
  END IF;
  NEW.user_id := auth.uid();
  NEW.status := 'pending';
  NEW.stage := 'submitted';
  NEW.currency := 'ZMW';
  NEW.total_amount := 0;
  NEW.reference := 'BKS-' || to_char(now(), 'YYYY') || '-' || lpad(nextval('public.booking_ref_seq')::text, 6, '0');
  IF NEW.notes IS NOT NULL THEN
    NEW.notes := NULLIF(btrim(NEW.notes), '');
    IF NEW.notes IS NOT NULL AND length(NEW.notes) > 2000 THEN
      RAISE EXCEPTION 'Notes must be 2000 characters or fewer';
    END IF;
  END IF;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_customer_booking_defaults ON public.bookings;
CREATE TRIGGER trg_customer_booking_defaults
  BEFORE INSERT ON public.bookings
  FOR EACH ROW EXECUTE FUNCTION public.enforce_customer_booking_defaults();

CREATE OR REPLACE FUNCTION public.enforce_customer_service_price()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_quote jsonb;
BEGIN
  IF auth.uid() IS NULL OR public.is_staff(auth.uid()) THEN
    RETURN NEW;
  END IF;
  v_quote := public.catalogue_service_amount(
    NEW.kind::text,
    NEW.apartment_id,
    NEW.vehicle_id,
    NEW.start_at,
    NEW.end_at
  );
  NEW.amount := (v_quote->>'amount')::numeric;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_customer_service_price ON public.booking_services;
CREATE TRIGGER trg_customer_service_price
  BEFORE INSERT ON public.booking_services
  FOR EACH ROW EXECUTE FUNCTION public.enforce_customer_service_price();

CREATE OR REPLACE FUNCTION public.sync_customer_booking_total()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  IF auth.uid() IS NULL OR public.is_staff(auth.uid()) THEN
    RETURN NEW;
  END IF;
  UPDATE public.bookings
  SET total_amount = (
    SELECT COALESCE(SUM(amount), 0)
    FROM public.booking_services
    WHERE booking_id = NEW.booking_id
  )
  WHERE id = NEW.booking_id
    AND user_id = auth.uid();
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_customer_service_total ON public.booking_services;
CREATE TRIGGER trg_customer_service_total
  AFTER INSERT ON public.booking_services
  FOR EACH ROW EXECUTE FUNCTION public.sync_customer_booking_total();

REVOKE ALL ON FUNCTION public.enforce_customer_booking_defaults() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.enforce_customer_service_price() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.sync_customer_booking_total() FROM PUBLIC, anon, authenticated;
