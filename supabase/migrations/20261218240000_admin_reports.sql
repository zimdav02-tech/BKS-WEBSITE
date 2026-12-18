-- Reports read the records that already exist. Verified revenue is an approved
-- payment only. A booking total is a quote, and pending, under-review, rejected
-- and refunded payments stay out of received revenue.

CREATE OR REPLACE FUNCTION public.report_lusaka_day(_at timestamptz)
RETURNS date
LANGUAGE sql
IMMUTABLE
AS $$
  SELECT (_at AT TIME ZONE 'Africa/Lusaka')::date;
$$;

CREATE OR REPLACE FUNCTION public.report_in_period(_at timestamptz, _from date, _to date)
RETURNS boolean
LANGUAGE sql
IMMUTABLE
AS $$
  SELECT _at IS NOT NULL
    AND (_from IS NULL OR public.report_lusaka_day(_at) >= _from)
    AND (_to IS NULL OR public.report_lusaka_day(_at) <= _to);
$$;

CREATE OR REPLACE FUNCTION public.report_status_applies(_status text, _values text[])
RETURNS boolean
LANGUAGE sql
IMMUTABLE
AS $$
  SELECT NULLIF(btrim(COALESCE(_status, '')), '') IS NOT NULL
    AND btrim(_status) = ANY (_values);
$$;

CREATE OR REPLACE FUNCTION public.report_service_department(_kind text)
RETURNS text
LANGUAGE sql
IMMUTABLE
AS $$
  SELECT CASE _kind
    WHEN 'apartment' THEN 'housekeeping'
    WHEN 'property' THEN 'housekeeping'
    WHEN 'get_cash' THEN 'finance'
    ELSE 'operations'
  END;
$$;

CREATE OR REPLACE FUNCTION public.report_support_category(_category text)
RETURNS text
LANGUAGE sql
IMMUTABLE
AS $$
  SELECT CASE _category
    WHEN 'airport_transfer' THEN 'Airport Transfer'
    WHEN 'cargo' THEN 'Cargo & Logistics'
    WHEN 'logistics' THEN 'Cargo & Logistics'
    WHEN 'apartment' THEN 'Furnished Apartments'
    WHEN 'vehicle' THEN 'Vehicle Hire'
    WHEN 'get_cash' THEN 'Payment Enquiry'
    ELSE NULL
  END;
$$;

REVOKE ALL ON FUNCTION public.report_lusaka_day(timestamptz) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.report_in_period(timestamptz, date, date) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.report_status_applies(text, text[]) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.report_service_department(text) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.report_support_category(text) FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION public.report_context(_department text)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  actor uuid := auth.uid();
  own public.staff_department;
  is_admin boolean;
  is_finance boolean;
  is_operations boolean;
  is_support boolean;
  is_manager boolean;
  sections text[] := ARRAY[]::text[];
  requested text := NULLIF(btrim(COALESCE(_department, '')), '');
  locked boolean := false;
  include_names boolean := false;
BEGIN
  IF actor IS NULL THEN
    RAISE EXCEPTION 'Sign in required.';
  END IF;
  IF NOT public.role_is_active(
    actor,
    ARRAY['super_admin', 'admin', 'manager', 'finance', 'operations', 'support']::public.app_role[]
  ) THEN
    RAISE EXCEPTION 'You cannot view management reports.';
  END IF;

  is_admin := public.role_is_active(actor, ARRAY['super_admin', 'admin']::public.app_role[]);
  is_finance := public.role_is_active(actor, ARRAY['finance']::public.app_role[]);
  is_operations := public.role_is_active(actor, ARRAY['operations']::public.app_role[]);
  is_support := public.role_is_active(actor, ARRAY['support']::public.app_role[]);
  is_manager := public.role_is_active(actor, ARRAY['manager']::public.app_role[]);

  SELECT department INTO own
  FROM public.employee_profiles
  WHERE user_id = actor AND employment_status = 'approved';

  IF is_admin THEN
    sections := ARRAY['executive', 'finance', 'bookings', 'transfers', 'cargo', 'customers', 'employees', 'support'];
    include_names := true;
  ELSE
    IF is_finance THEN
      sections := sections || ARRAY['executive', 'finance', 'customers'];
    END IF;
    IF is_operations THEN
      sections := sections || ARRAY['executive', 'bookings', 'transfers', 'cargo', 'customers'];
    END IF;
    IF is_support THEN
      sections := sections || ARRAY['executive', 'support'];
    END IF;
    IF is_manager AND NOT is_finance AND NOT is_operations AND NOT is_support THEN
      IF own IS NULL THEN
        RAISE EXCEPTION 'A department is required before a manager can open reports.';
      END IF;
      IF own = 'finance' THEN
        sections := sections || ARRAY['executive', 'finance', 'customers'];
      ELSE
        IF requested IS NOT NULL AND requested <> own::text THEN
          RAISE EXCEPTION 'Managers can report only on their own department.';
        END IF;
        requested := own::text;
        locked := true;
        include_names := true;
        IF own = 'operations' THEN
          sections := sections || ARRAY['executive', 'bookings', 'transfers', 'cargo', 'customers', 'employees'];
        ELSIF own = 'support' THEN
          sections := sections || ARRAY['executive', 'support'];
        ELSIF own = 'housekeeping' THEN
          sections := sections || ARRAY['executive', 'bookings', 'customers', 'employees'];
        ELSE
          sections := sections || ARRAY['executive', 'employees'];
        END IF;
      END IF;
    END IF;
  END IF;

  IF requested IS NOT NULL AND requested NOT IN (
    'administration', 'finance', 'operations', 'support', 'housekeeping'
  ) THEN
    RAISE EXCEPTION 'Unknown department.';
  END IF;

  SELECT COALESCE(array_agg(DISTINCT item), ARRAY[]::text[])
  INTO sections
  FROM unnest(sections) AS item;

  RETURN jsonb_build_object(
    'department', requested,
    'locked', locked,
    'sections', to_jsonb(sections),
    'includeNames', include_names
  );
END;
$$;

REVOKE ALL ON FUNCTION public.report_context(text) FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION public.report_bookings(
  _from date,
  _to date,
  _department text,
  _category text,
  _status text
)
RETURNS TABLE (
  id uuid,
  reference text,
  status text,
  total_amount numeric,
  currency text,
  created_at timestamptz,
  user_id uuid,
  kinds text[],
  departments text[]
)
LANGUAGE sql
STABLE
SECURITY INVOKER
SET search_path = public
AS $$
  SELECT
    b.id,
    b.reference,
    b.status::text,
    b.total_amount,
    b.currency,
    b.created_at,
    b.user_id,
    COALESCE((
      SELECT array_agg(DISTINCT s.kind::text)
      FROM public.booking_services s
      WHERE s.booking_id = b.id
    ), ARRAY[]::text[]),
    COALESCE((
      SELECT array_agg(DISTINCT public.report_service_department(s.kind::text))
      FROM public.booking_services s
      WHERE s.booking_id = b.id
    ), ARRAY[]::text[])
  FROM public.bookings b
  WHERE public.report_in_period(b.created_at, _from, _to)
    AND (
      NOT public.report_status_applies(_status, ARRAY['pending', 'approved', 'in_progress', 'completed', 'cancelled'])
      OR b.status::text = _status
    )
    AND (
      _category IS NULL
      OR EXISTS (
        SELECT 1 FROM public.booking_services s
        WHERE s.booking_id = b.id AND s.kind::text = _category
      )
    )
    AND (
      _department IS NULL
      OR EXISTS (
        SELECT 1 FROM public.booking_services s
        WHERE s.booking_id = b.id
          AND public.report_service_department(s.kind::text) = _department
      )
    );
$$;

CREATE OR REPLACE FUNCTION public.report_payments(
  _department text,
  _category text,
  _status text
)
RETURNS TABLE (
  id uuid,
  amount numeric,
  currency text,
  status text,
  booking_id uuid,
  created_at timestamptz,
  reviewed_at timestamptz,
  reference text,
  user_id uuid,
  received_at timestamptz
)
LANGUAGE sql
STABLE
SECURITY INVOKER
SET search_path = public
AS $$
  SELECT
    p.id,
    p.amount,
    p.currency,
    p.status::text,
    p.booking_id,
    p.created_at,
    p.reviewed_at,
    p.reference,
    p.user_id,
    COALESCE(p.reviewed_at, p.created_at)
  FROM public.payments p
  WHERE (
      NOT public.report_status_applies(
        _status,
        ARRAY['pending', 'under_review', 'approved', 'rejected', 'refunded']
      )
      OR p.status::text = _status
    )
    AND (
      _department IS NULL
      OR EXISTS (
        SELECT 1 FROM public.booking_services s
        WHERE s.booking_id = p.booking_id
          AND public.report_service_department(s.kind::text) = _department
      )
    )
    AND (
      _category IS NULL
      OR EXISTS (
        SELECT 1 FROM public.booking_services s
        WHERE s.booking_id = p.booking_id AND s.kind::text = _category
      )
    );
$$;

REVOKE ALL ON FUNCTION public.report_bookings(date, date, text, text, text) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.report_payments(text, text, text) FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION public.admin_report(
  _from date DEFAULT NULL,
  _to date DEFAULT NULL,
  _department text DEFAULT NULL,
  _category text DEFAULT NULL,
  _status text DEFAULT NULL,
  _section text DEFAULT NULL,
  _row_limit integer DEFAULT 40
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  ctx jsonb;
  sections text[];
  dept text;
  v_category text := NULLIF(btrim(COALESCE(_category, '')), '');
  v_status text := NULLIF(btrim(COALESCE(_status, '')), '');
  section text := NULLIF(btrim(COALESCE(_section, '')), '');
  row_limit integer;
  prev_from date;
  prev_to date;
  result jsonb;
  booking_summary jsonb;
  prev_booking_summary jsonb;
  finance_body jsonb;
  transfer_body jsonb;
  cargo_body jsonb;
  customer_body jsonb;
  employee_body jsonb;
  support_body jsonb;
  booking_body jsonb;
  departments jsonb := '[]'::jsonb;
  dept_name text;
  include_names boolean;
  activity integer := 0;
BEGIN
  IF v_category IS NOT NULL AND v_category NOT IN (
    'apartment', 'vehicle', 'airport_transfer', 'tour', 'cargo', 'logistics', 'get_cash', 'construction', 'property'
  ) THEN
    RAISE EXCEPTION 'Unknown service category.';
  END IF;
  IF v_status IS NOT NULL AND v_status NOT IN (
    'pending', 'approved', 'in_progress', 'completed', 'cancelled',
    'under_review', 'rejected', 'refunded',
    'confirmed', 'awaiting_assignment', 'assigned',
    'awaiting_collection', 'in_transit', 'delivered', 'failed_delivery', 'returned',
    'new', 'open', 'assigned', 'awaiting_customer', 'awaiting_department', 'escalated', 'resolved', 'closed',
    'in_review', 'active', 'suspended', 'anonymised'
  ) THEN
    RAISE EXCEPTION 'Unknown record status.';
  END IF;
  IF _from IS NOT NULL AND _to IS NOT NULL AND _to < _from THEN
    RAISE EXCEPTION 'The end date is before the start date.';
  END IF;

  ctx := public.report_context(_department);
  dept := NULLIF(ctx->>'department', '');
  include_names := COALESCE((ctx->>'includeNames')::boolean, false);
  SELECT COALESCE(array_agg(value), ARRAY[]::text[])
  INTO sections
  FROM jsonb_array_elements_text(ctx->'sections') AS value;

  IF section IS NOT NULL AND NOT (section = ANY (sections)) THEN
    RAISE EXCEPTION 'You cannot view this report.';
  END IF;

  IF _row_limit IS NULL OR _row_limit < 1 THEN
    row_limit := 40;
  ELSIF _row_limit > 2000 THEN
    row_limit := 2000;
  ELSE
    row_limit := _row_limit;
  END IF;

  IF _from IS NOT NULL AND _to IS NOT NULL THEN
    prev_to := _from - 1;
    prev_from := prev_to - ((_to - _from));
  END IF;

  IF 'bookings' = ANY (sections) THEN
    SELECT jsonb_build_object(
      'total', COUNT(*),
      'pending', COUNT(*) FILTER (WHERE status = 'pending'),
      'approved', COUNT(*) FILTER (WHERE status = 'approved'),
      'inProgress', COUNT(*) FILTER (WHERE status = 'in_progress'),
      'completed', COUNT(*) FILTER (WHERE status = 'completed'),
      'cancelled', COUNT(*) FILTER (WHERE status = 'cancelled'),
      'confirmed', COUNT(*) FILTER (WHERE status IN ('approved', 'in_progress'))
    )
    INTO booking_summary
    FROM public.report_bookings(_from, _to, dept, v_category, v_status);

    IF prev_from IS NOT NULL THEN
      SELECT jsonb_build_object('total', COUNT(*))
      INTO prev_booking_summary
      FROM public.report_bookings(prev_from, prev_to, dept, v_category, v_status);
    END IF;

    SELECT jsonb_build_object(
      'total', (booking_summary->>'total')::int,
      'pending', (booking_summary->>'pending')::int,
      'approved', (booking_summary->>'approved')::int,
      'inProgress', (booking_summary->>'inProgress')::int,
      'completed', (booking_summary->>'completed')::int,
      'cancelled', (booking_summary->>'cancelled')::int,
      'confirmed', (booking_summary->>'confirmed')::int,
      'previousTotal', CASE WHEN prev_from IS NULL THEN NULL ELSE (prev_booking_summary->>'total')::int END,
      'categoryCountsCanOverlap', true,
      'byCategory', COALESCE((
        SELECT jsonb_agg(jsonb_build_object('label', label, 'bookings', bookings) ORDER BY label)
        FROM (
          SELECT s.kind::text AS label, COUNT(DISTINCT b.id) AS bookings
          FROM public.report_bookings(_from, _to, dept, v_category, v_status) b
          JOIN public.booking_services s ON s.booking_id = b.id
          GROUP BY s.kind::text
        ) counts
      ), '[]'::jsonb),
      'trend', COALESCE((
        SELECT jsonb_agg(jsonb_build_object('day', day, 'count', total) ORDER BY day)
        FROM (
          SELECT public.report_lusaka_day(created_at) AS day, COUNT(*) AS total
          FROM public.report_bookings(_from, _to, dept, v_category, v_status)
          GROUP BY 1
        ) days
      ), '[]'::jsonb),
      'truncated', (
        SELECT COUNT(*) > row_limit FROM public.report_bookings(_from, _to, dept, v_category, v_status)
      ),
      'rows', COALESCE((
        SELECT jsonb_agg(row_to_json(limited)::jsonb)
        FROM (
          SELECT
            b.reference,
            b.status,
            b.total_amount AS "quotedAmount",
            b.currency,
            public.report_lusaka_day(b.created_at) AS "openedOn",
            COALESCE(array_to_string(b.kinds, ', '), '') AS services,
            COALESCE(p.full_name, 'Unnamed customer') AS customer
          FROM public.report_bookings(_from, _to, dept, v_category, v_status) b
          LEFT JOIN public.profiles p ON p.id = b.user_id
          ORDER BY b.created_at DESC
          LIMIT row_limit
        ) limited
      ), '[]'::jsonb)
    )
    INTO booking_body;
    activity := activity + COALESCE((booking_summary->>'total')::int, 0);
  END IF;

  IF 'finance' = ANY (sections) THEN
    WITH quotes AS (
      SELECT
        bookings.currency,
        COALESCE(SUM(bookings.total_amount) FILTER (WHERE bookings.status <> 'cancelled'), 0) AS quoted,
        COALESCE(SUM(
          CASE
            WHEN bookings.status = 'cancelled' THEN 0
            ELSE GREATEST(
              bookings.total_amount - COALESCE((
                SELECT SUM(pay.amount)
                FROM public.payments pay
                WHERE pay.booking_id = bookings.id
                  AND pay.status = 'approved'
                  AND pay.currency = bookings.currency
              ), 0),
              0
            )
          END
        ), 0) AS outstanding
      FROM public.report_bookings(_from, _to, dept, v_category, v_status) bookings
      GROUP BY bookings.currency
    )
    SELECT jsonb_build_object(
      'quoted', CASE WHEN count(*) = 1 THEN min(quoted) ELSE NULL END,
      'outstanding', CASE WHEN count(*) = 1 THEN min(outstanding) ELSE NULL END,
      'quotedByCurrency', COALESCE(jsonb_agg(jsonb_build_object('currency', currency, 'amount', quoted) ORDER BY currency), '[]'::jsonb),
      'outstandingByCurrency', COALESCE(jsonb_agg(jsonb_build_object('currency', currency, 'amount', outstanding) ORDER BY currency), '[]'::jsonb)
    )
    INTO finance_body
    FROM quotes;

    finance_body := finance_body || jsonb_build_object(
      'quotedNote', 'Quoted value is the booking total for bookings opened in this period, excluding cancelled bookings. It is not money received.',
      'outstandingNote', 'Outstanding is the quoted total minus verified payments in the same currency. It is not counted as revenue.',
      'byCurrency', COALESCE((
        SELECT jsonb_agg(jsonb_build_object(
          'currency', currency,
          'verified', verified,
          'pending', pending,
          'refunded', refunded
        ) ORDER BY currency)
        FROM (
          SELECT
            currency,
            COALESCE(SUM(amount) FILTER (
              WHERE status = 'approved' AND public.report_in_period(received_at, _from, _to)
            ), 0) AS verified,
            COALESCE(SUM(amount) FILTER (
              WHERE status IN ('pending', 'under_review') AND public.report_in_period(created_at, _from, _to)
            ), 0) AS pending,
            COALESCE(SUM(amount) FILTER (
              WHERE status = 'refunded' AND public.report_in_period(received_at, _from, _to)
            ), 0) AS refunded
          FROM public.report_payments(dept, v_category, v_status)
          GROUP BY currency
        ) money
      ), '[]'::jsonb),
      'previousByCurrency', CASE WHEN prev_from IS NULL THEN NULL ELSE COALESCE((
        SELECT jsonb_agg(jsonb_build_object('currency', currency, 'verified', verified) ORDER BY currency)
        FROM (
          SELECT currency, COALESCE(SUM(amount), 0) AS verified
          FROM public.report_payments(dept, v_category, v_status)
          WHERE status = 'approved' AND public.report_in_period(received_at, prev_from, prev_to)
          GROUP BY currency
        ) earlier
      ), '[]'::jsonb) END,
      'byCategory', COALESCE((
        SELECT jsonb_agg(jsonb_build_object('currency', currency, 'label', label, 'amount', amount) ORDER BY currency, label)
        FROM (
          SELECT currency, label, COALESCE(SUM(amount), 0) AS amount
          FROM (
            SELECT
              pay.currency,
              pay.amount,
              CASE
                WHEN pay.booking_id IS NULL THEN 'unallocated'
                WHEN (
                  SELECT COUNT(DISTINCT s.kind) FROM public.booking_services s WHERE s.booking_id = pay.booking_id
                ) <= 1 THEN COALESCE((
                  SELECT MIN(s.kind::text) FROM public.booking_services s WHERE s.booking_id = pay.booking_id
                ), 'unallocated')
                ELSE 'mixed'
              END AS label
            FROM public.report_payments(dept, v_category, v_status) pay
            WHERE pay.status = 'approved' AND public.report_in_period(pay.received_at, _from, _to)
          ) labelled
          GROUP BY currency, label
        ) grouped
      ), '[]'::jsonb),
      'byDepartment', COALESCE((
        SELECT jsonb_agg(jsonb_build_object('currency', currency, 'label', label, 'amount', amount) ORDER BY currency, label)
        FROM (
          SELECT currency, label, COALESCE(SUM(amount), 0) AS amount
          FROM (
            SELECT
              pay.currency,
              pay.amount,
              CASE
                WHEN pay.booking_id IS NULL THEN 'unallocated'
                WHEN (
                  SELECT COUNT(DISTINCT public.report_service_department(s.kind::text))
                  FROM public.booking_services s WHERE s.booking_id = pay.booking_id
                ) <= 1 THEN COALESCE((
                  SELECT MIN(public.report_service_department(s.kind::text))
                  FROM public.booking_services s WHERE s.booking_id = pay.booking_id
                ), 'unallocated')
                ELSE 'mixed'
              END AS label
            FROM public.report_payments(dept, v_category, v_status) pay
            WHERE pay.status = 'approved' AND public.report_in_period(pay.received_at, _from, _to)
          ) labelled
          GROUP BY currency, label
        ) grouped
      ), '[]'::jsonb),
      'trend', COALESCE((
        SELECT jsonb_agg(jsonb_build_object('day', day, 'currency', currency, 'amount', amount) ORDER BY day, currency)
        FROM (
          SELECT public.report_lusaka_day(received_at) AS day, currency, COALESCE(SUM(amount), 0) AS amount
          FROM public.report_payments(dept, v_category, v_status)
          WHERE status = 'approved' AND public.report_in_period(received_at, _from, _to)
          GROUP BY 1, 2
        ) days
      ), '[]'::jsonb),
      'transactionCount', (
        SELECT COUNT(*)
        FROM public.report_payments(dept, v_category, v_status) pay
        WHERE public.report_in_period(
          CASE WHEN pay.status IN ('pending', 'under_review') THEN pay.created_at ELSE pay.received_at END,
          _from,
          _to
        )
      ),
      'rows', COALESCE((
        SELECT jsonb_agg(row_to_json(limited)::jsonb)
        FROM (
          SELECT
            COALESCE(pay.reference, 'No reference') AS reference,
            pay.amount,
            pay.currency,
            pay.status,
            public.report_lusaka_day(
              CASE WHEN pay.status IN ('pending', 'under_review') THEN pay.created_at ELSE pay.received_at END
            ) AS "recordedOn",
            COALESCE(person.full_name, 'Unnamed customer') AS customer,
            COALESCE(booking.reference, '') AS "bookingReference"
          FROM public.report_payments(dept, v_category, v_status) pay
          LEFT JOIN public.profiles person ON person.id = pay.user_id
          LEFT JOIN public.bookings booking ON booking.id = pay.booking_id
          WHERE public.report_in_period(
            CASE WHEN pay.status IN ('pending', 'under_review') THEN pay.created_at ELSE pay.received_at END,
            _from,
            _to
          )
          ORDER BY pay.received_at DESC
          LIMIT row_limit
        ) limited
      ), '[]'::jsonb)
    );
    finance_body := finance_body || jsonb_build_object(
      'truncated', COALESCE((finance_body->>'transactionCount')::int, 0) > row_limit
    );
  END IF;

  IF 'transfers' = ANY (sections)
     AND (v_category IS NULL OR v_category = 'airport_transfer')
     AND (dept IS NULL OR dept = 'operations') THEN
    SELECT jsonb_build_object(
      'total', COUNT(*),
      'pending', COUNT(*) FILTER (WHERE ops_status = 'pending'),
      'confirmed', COUNT(*) FILTER (WHERE ops_status = 'confirmed'),
      'awaitingAssignment', COUNT(*) FILTER (WHERE ops_status = 'awaiting_assignment'),
      'assigned', COUNT(*) FILTER (WHERE ops_status = 'assigned'),
      'inProgress', COUNT(*) FILTER (WHERE ops_status = 'in_progress'),
      'completed', COUNT(*) FILTER (WHERE ops_status = 'completed'),
      'cancelled', COUNT(*) FILTER (WHERE ops_status = 'cancelled'),
      'withDriver', COUNT(*) FILTER (
        WHERE ops_status NOT IN ('cancelled') AND NULLIF(btrim(COALESCE(driver_name, '')), '') IS NOT NULL
      ),
      'withVehicle', COUNT(*) FILTER (
        WHERE ops_status NOT IN ('cancelled') AND vehicle_id IS NOT NULL
      ),
      'trend', COALESCE((
        SELECT jsonb_agg(jsonb_build_object('day', day, 'count', total) ORDER BY day)
        FROM (
          SELECT public.report_lusaka_day(created_at) AS day, COUNT(*) AS total
          FROM public.airport_transfers transfer
          WHERE public.report_in_period(transfer.created_at, _from, _to)
            AND (
              NOT public.report_status_applies(
                v_status,
                ARRAY['pending', 'confirmed', 'awaiting_assignment', 'assigned', 'in_progress', 'completed', 'cancelled']
              )
              OR transfer.ops_status = v_status
            )
          GROUP BY 1
        ) days
      ), '[]'::jsonb)
    )
    INTO transfer_body
    FROM public.airport_transfers transfer
    WHERE public.report_in_period(transfer.created_at, _from, _to)
      AND (
        NOT public.report_status_applies(
          v_status,
          ARRAY['pending', 'confirmed', 'awaiting_assignment', 'assigned', 'in_progress', 'completed', 'cancelled']
        )
        OR transfer.ops_status = v_status
      );

    transfer_body := transfer_body || jsonb_build_object(
      'truncated', COALESCE((transfer_body->>'total')::int, 0) > row_limit,
      'rows', COALESCE((
        SELECT jsonb_agg(row_to_json(limited)::jsonb)
        FROM (
          SELECT
            COALESCE(transfer.flight_number, 'No flight') AS flight,
            COALESCE(transfer.airport, '') AS airport,
            COALESCE(transfer.pickup_location, '') AS pickup,
            transfer.ops_status AS status,
            CASE WHEN NULLIF(btrim(COALESCE(transfer.driver_name, '')), '') IS NULL THEN 'Unassigned' ELSE transfer.driver_name END AS driver,
            CASE WHEN transfer.vehicle_id IS NULL THEN 'Unassigned' ELSE 'Assigned' END AS vehicle,
            public.report_lusaka_day(transfer.created_at) AS "openedOn"
          FROM public.airport_transfers transfer
          WHERE public.report_in_period(transfer.created_at, _from, _to)
            AND (
              NOT public.report_status_applies(
                v_status,
                ARRAY['pending', 'confirmed', 'awaiting_assignment', 'assigned', 'in_progress', 'completed', 'cancelled']
              )
              OR transfer.ops_status = v_status
            )
          ORDER BY transfer.created_at DESC
          LIMIT row_limit
        ) limited
      ), '[]'::jsonb)
    );
    activity := activity + COALESCE((transfer_body->>'total')::int, 0);
  ELSIF 'transfers' = ANY (sections) THEN
    transfer_body := jsonb_build_object(
      'total', 0, 'pending', 0, 'confirmed', 0, 'awaitingAssignment', 0, 'assigned', 0,
      'inProgress', 0, 'completed', 0, 'cancelled', 0, 'withDriver', 0, 'withVehicle', 0,
      'trend', '[]'::jsonb, 'rows', '[]'::jsonb, 'truncated', false
    );
  END IF;

  IF 'cargo' = ANY (sections)
     AND (v_category IS NULL OR v_category IN ('cargo', 'logistics'))
     AND (dept IS NULL OR dept = 'operations') THEN
    SELECT jsonb_build_object(
      'orders', COUNT(*),
      'awaitingCollection', COUNT(*) FILTER (
        WHERE EXISTS (
          SELECT 1 FROM public.cargo_shipments shipment
          WHERE shipment.cargo_order_id = cargo.id AND shipment.status = 'awaiting_collection'
        )
        OR (
          cargo.status IN ('pending', 'confirmed')
          AND NOT EXISTS (
            SELECT 1 FROM public.cargo_shipments shipment WHERE shipment.cargo_order_id = cargo.id
          )
        )
      ),
      'inTransit', (
        SELECT COUNT(*) FROM public.cargo_shipments shipment
        JOIN public.cargo_orders parent ON parent.id = shipment.cargo_order_id
        WHERE shipment.status IN ('dispatched', 'in_transit', 'out_for_delivery')
          AND public.report_in_period(parent.created_at, _from, _to)
          AND (
            NOT public.report_status_applies(v_status, ARRAY['pending', 'confirmed', 'cancelled', 'returned'])
            OR parent.status = v_status
          )
      ),
      'delivered', (
        SELECT COUNT(*) FROM public.cargo_shipments shipment
        JOIN public.cargo_orders parent ON parent.id = shipment.cargo_order_id
        WHERE shipment.status = 'delivered'
          AND public.report_in_period(parent.created_at, _from, _to)
          AND (
            NOT public.report_status_applies(v_status, ARRAY['pending', 'confirmed', 'cancelled', 'returned'])
            OR parent.status = v_status
          )
      ),
      'failedOrReturned', (
        SELECT COUNT(*) FROM public.cargo_shipments shipment
        JOIN public.cargo_orders parent ON parent.id = shipment.cargo_order_id
        WHERE shipment.status IN ('failed_delivery', 'returned')
          AND public.report_in_period(parent.created_at, _from, _to)
          AND (
            NOT public.report_status_applies(v_status, ARRAY['pending', 'confirmed', 'cancelled', 'returned'])
            OR parent.status = v_status
          )
      )
    )
    INTO cargo_body
    FROM public.cargo_orders cargo
    WHERE public.report_in_period(cargo.created_at, _from, _to)
      AND (
        NOT public.report_status_applies(v_status, ARRAY['pending', 'confirmed', 'cancelled', 'returned'])
        OR cargo.status = v_status
      );

    cargo_body := cargo_body || jsonb_build_object(
      'truncated', COALESCE((cargo_body->>'orders')::int, 0) > row_limit,
      'rows', COALESCE((
        SELECT jsonb_agg(row_to_json(limited)::jsonb)
        FROM (
          SELECT
            cargo.reference,
            cargo.status AS "orderStatus",
            COALESCE(shipment.status, 'No shipment') AS "shipmentStatus",
            cargo.packages,
            public.report_lusaka_day(cargo.created_at) AS "openedOn"
          FROM public.cargo_orders cargo
          LEFT JOIN public.cargo_shipments shipment ON shipment.cargo_order_id = cargo.id
          WHERE public.report_in_period(cargo.created_at, _from, _to)
            AND (
              NOT public.report_status_applies(v_status, ARRAY['pending', 'confirmed', 'cancelled', 'returned'])
              OR cargo.status = v_status
            )
          ORDER BY cargo.created_at DESC
          LIMIT row_limit
        ) limited
      ), '[]'::jsonb)
    );
    activity := activity + COALESCE((cargo_body->>'orders')::int, 0);
  ELSIF 'cargo' = ANY (sections) THEN
    cargo_body := jsonb_build_object(
      'orders', 0, 'awaitingCollection', 0, 'inTransit', 0, 'delivered', 0, 'failedOrReturned', 0,
      'rows', '[]'::jsonb, 'truncated', false
    );
  END IF;

  IF 'customers' = ANY (sections) THEN
    SELECT jsonb_build_object(
      'registered', COUNT(*) FILTER (
        WHERE (_to IS NULL OR public.report_lusaka_day(profile.created_at) <= _to)
      ),
      'newRegistrations', COUNT(*) FILTER (
        WHERE public.report_in_period(profile.created_at, _from, _to)
      ),
      'activeInPeriod', (
        SELECT COUNT(DISTINCT booking.user_id)
        FROM public.report_bookings(_from, _to, dept, v_category, v_status) booking
        WHERE public.is_customer_record(booking.user_id)
      )
    )
    INTO customer_body
    FROM public.profiles profile
    WHERE public.is_customer_record(profile.id)
      AND (
        NOT public.report_status_applies(v_status, ARRAY['active', 'suspended', 'anonymised'])
        OR profile.status = v_status
      )
      AND (
        dept IS NULL
        OR EXISTS (
          SELECT 1
          FROM public.bookings booking
          JOIN public.booking_services service ON service.booking_id = booking.id
          WHERE booking.user_id = profile.id
            AND public.report_service_department(service.kind::text) = dept
        )
      )
      AND (
        v_category IS NULL
        OR EXISTS (
          SELECT 1
          FROM public.bookings booking
          JOIN public.booking_services service ON service.booking_id = booking.id
          WHERE booking.user_id = profile.id AND service.kind::text = v_category
        )
      );

    customer_body := customer_body || jsonb_build_object(
      'rows', COALESCE((
        SELECT jsonb_agg(row_to_json(limited)::jsonb)
        FROM (
          SELECT
            COALESCE(profile.full_name, 'Unnamed customer') AS customer,
            profile.status,
            public.report_lusaka_day(profile.created_at) AS "registeredOn",
            (
              SELECT COUNT(*)
              FROM public.report_bookings(_from, _to, dept, v_category, v_status) booking
              WHERE booking.user_id = profile.id
            ) AS "bookingsInPeriod"
          FROM public.profiles profile
          WHERE public.is_customer_record(profile.id)
            AND public.report_in_period(profile.created_at, _from, _to)
            AND (
              NOT public.report_status_applies(v_status, ARRAY['active', 'suspended', 'anonymised'])
              OR profile.status = v_status
            )
            AND (
              dept IS NULL
              OR EXISTS (
                SELECT 1
                FROM public.bookings booking
                JOIN public.booking_services service ON service.booking_id = booking.id
                WHERE booking.user_id = profile.id
                  AND public.report_service_department(service.kind::text) = dept
              )
            )
            AND (
              v_category IS NULL
              OR EXISTS (
                SELECT 1
                FROM public.bookings booking
                JOIN public.booking_services service ON service.booking_id = booking.id
                WHERE booking.user_id = profile.id AND service.kind::text = v_category
              )
            )
          ORDER BY profile.created_at DESC
          LIMIT row_limit
        ) limited
      ), '[]'::jsonb)
    );
  END IF;

  IF 'employees' = ANY (sections) THEN
    SELECT jsonb_build_object(
      'approved', COUNT(*) FILTER (WHERE employment_status = 'approved'),
      'pending', COUNT(*) FILTER (WHERE employment_status = 'pending'),
      'suspended', COUNT(*) FILTER (WHERE employment_status = 'suspended'),
      'rejected', COUNT(*) FILTER (WHERE employment_status = 'rejected'),
      'newInPeriod', COUNT(*) FILTER (
        WHERE public.report_in_period(created_at, _from, _to)
      )
    )
    INTO employee_body
    FROM public.employee_profiles
    WHERE (_to IS NULL OR public.report_lusaka_day(created_at) <= _to)
      AND (dept IS NULL OR department::text = dept)
      AND (
        NOT public.report_status_applies(v_status, ARRAY['pending', 'approved', 'rejected', 'suspended'])
        OR employment_status = v_status
      );

    employee_body := employee_body || jsonb_build_object(
      'byDepartment', COALESCE((
        SELECT jsonb_agg(jsonb_build_object(
          'department', department,
          'approved', approved,
          'pending', pending,
          'total', total
        ) ORDER BY department)
        FROM (
          SELECT
            department::text AS department,
            COUNT(*) FILTER (WHERE employment_status = 'approved') AS approved,
            COUNT(*) FILTER (WHERE employment_status = 'pending') AS pending,
            COUNT(*) AS total
          FROM public.employee_profiles
          WHERE (_to IS NULL OR public.report_lusaka_day(created_at) <= _to)
            AND (dept IS NULL OR department::text = dept)
            AND (
              NOT public.report_status_applies(v_status, ARRAY['pending', 'approved', 'rejected', 'suspended'])
              OR employment_status = v_status
            )
          GROUP BY department
        ) grouped
      ), '[]'::jsonb),
      'rows', CASE WHEN NOT include_names THEN '[]'::jsonb ELSE COALESCE((
        SELECT jsonb_agg(row_to_json(limited)::jsonb)
        FROM (
          SELECT
            COALESCE(profile.full_name, 'Unnamed employee') AS employee,
            employee.department::text AS department,
            employee.employment_status AS status,
            employee.requested_role::text AS role,
            COALESCE(employee.job_title, '') AS "jobTitle",
            COALESCE(employee.employee_ref, '') AS reference
          FROM public.employee_profiles employee
          LEFT JOIN public.profiles profile ON profile.id = employee.user_id
          WHERE (_to IS NULL OR public.report_lusaka_day(employee.created_at) <= _to)
            AND (dept IS NULL OR employee.department::text = dept)
            AND (
              NOT public.report_status_applies(v_status, ARRAY['pending', 'approved', 'rejected', 'suspended'])
              OR employee.employment_status = v_status
            )
          ORDER BY profile.full_name NULLS LAST
          LIMIT row_limit
        ) limited
      ), '[]'::jsonb) END,
      'namesIncluded', include_names
    );
  END IF;

  IF 'support' = ANY (sections) THEN
    SELECT jsonb_build_object(
      'total', COUNT(*),
      'open', COUNT(*) FILTER (WHERE support_status NOT IN ('resolved', 'closed')),
      'resolved', COUNT(*) FILTER (WHERE support_status = 'resolved'),
      'closed', COUNT(*) FILTER (WHERE support_status = 'closed'),
      'escalated', COUNT(*) FILTER (WHERE support_status = 'escalated'),
      'averageResolutionHours', ROUND(AVG(
        EXTRACT(EPOCH FROM (updated_at - created_at)) / 3600.0
      ) FILTER (
        WHERE support_status IN ('resolved', 'closed') AND updated_at >= created_at
      )::numeric, 1),
      'resolutionNote', 'Resolved tickets have no separate resolution clock. The average uses the time from opening to the last update.'
    )
    INTO support_body
    FROM public.conversations ticket
    WHERE public.report_in_period(ticket.created_at, _from, _to)
      AND (
        dept IS NULL
        OR ticket.department::text = dept
        OR (ticket.department IS NULL AND dept = 'support')
      )
      AND (
        v_category IS NULL
        OR ticket.category = public.report_support_category(v_category)
      )
      AND (
        NOT public.report_status_applies(
          v_status,
          ARRAY['new', 'open', 'assigned', 'in_progress', 'awaiting_customer', 'awaiting_department', 'escalated', 'resolved', 'closed']
        )
        OR ticket.support_status = v_status
      );

    support_body := support_body || jsonb_build_object(
      'serviceRequests', (
        SELECT COUNT(*)
        FROM public.service_requests request
        WHERE request.type = 'support'
          AND public.report_in_period(request.created_at, _from, _to)
          AND (dept IS NULL OR dept = 'support')
          AND v_category IS NULL
          AND (
            NOT public.report_status_applies(v_status, ARRAY['new', 'in_review', 'approved', 'rejected', 'closed'])
            OR request.status::text = v_status
          )
      ),
      'byDepartment', COALESCE((
        SELECT jsonb_agg(jsonb_build_object('department', label, 'tickets', tickets) ORDER BY label)
        FROM (
          SELECT COALESCE(ticket.department::text, 'unassigned') AS label, COUNT(*) AS tickets
          FROM public.conversations ticket
          WHERE public.report_in_period(ticket.created_at, _from, _to)
            AND (
              dept IS NULL
              OR ticket.department::text = dept
              OR (ticket.department IS NULL AND dept = 'support')
            )
            AND (
              v_category IS NULL
              OR ticket.category = public.report_support_category(v_category)
            )
            AND (
              NOT public.report_status_applies(
                v_status,
                ARRAY['new', 'open', 'assigned', 'in_progress', 'awaiting_customer', 'awaiting_department', 'escalated', 'resolved', 'closed']
              )
              OR ticket.support_status = v_status
            )
          GROUP BY 1
        ) grouped
      ), '[]'::jsonb),
      'truncated', COALESCE((support_body->>'total')::int, 0) > row_limit,
      'rows', COALESCE((
        SELECT jsonb_agg(row_to_json(limited)::jsonb)
        FROM (
          SELECT
            ticket.reference,
            ticket.subject,
            ticket.category,
            ticket.support_status AS status,
            COALESCE(ticket.department::text, 'unassigned') AS department,
            ticket.priority,
            public.report_lusaka_day(ticket.created_at) AS "openedOn",
            public.report_lusaka_day(ticket.updated_at) AS "updatedOn"
          FROM public.conversations ticket
          WHERE public.report_in_period(ticket.created_at, _from, _to)
            AND (
              dept IS NULL
              OR ticket.department::text = dept
              OR (ticket.department IS NULL AND dept = 'support')
            )
            AND (
              v_category IS NULL
              OR ticket.category = public.report_support_category(v_category)
            )
            AND (
              NOT public.report_status_applies(
                v_status,
                ARRAY['new', 'open', 'assigned', 'in_progress', 'awaiting_customer', 'awaiting_department', 'escalated', 'resolved', 'closed']
              )
              OR ticket.support_status = v_status
            )
          ORDER BY ticket.created_at DESC
          LIMIT row_limit
        ) limited
      ), '[]'::jsonb)
    );
    activity := activity + COALESCE((support_body->>'total')::int, 0);
  END IF;

  IF 'executive' = ANY (sections) THEN
    FOR dept_name IN
      SELECT unnest(ARRAY['administration', 'finance', 'operations', 'support', 'housekeeping'])
    LOOP
      IF dept IS NOT NULL AND dept_name <> dept THEN
        CONTINUE;
      END IF;
      departments := departments || jsonb_build_array(jsonb_build_object(
        'department', dept_name,
        'bookings', CASE WHEN booking_body IS NULL THEN NULL ELSE (
          SELECT COUNT(*)
          FROM public.report_bookings(_from, _to, dept, v_category, v_status) booking
          WHERE dept_name = ANY (booking.departments)
        ) END,
        'transfers', CASE
          WHEN transfer_body IS NULL THEN NULL
          WHEN dept_name = 'operations' THEN COALESCE((transfer_body->>'total')::int, 0)
          ELSE 0
        END,
        'cargoOrders', CASE
          WHEN cargo_body IS NULL THEN NULL
          WHEN dept_name = 'operations' THEN COALESCE((cargo_body->>'orders')::int, 0)
          ELSE 0
        END,
        'openTickets', CASE WHEN support_body IS NULL THEN NULL ELSE (
          SELECT COUNT(*)
          FROM public.conversations ticket
          WHERE public.report_in_period(ticket.created_at, _from, _to)
            AND ticket.support_status NOT IN ('resolved', 'closed')
            AND ticket.department::text = dept_name
            AND (v_category IS NULL OR ticket.category = public.report_support_category(v_category))
        ) END
      ));
    END LOOP;
  END IF;

  result := jsonb_build_object(
    'allowed', ctx->'sections',
    'appliedDepartment', dept,
    'lockedDepartment', COALESCE((ctx->>'locked')::boolean, false),
    'period', jsonb_build_object('from', _from, 'to', _to),
    'previousPeriod', CASE
      WHEN prev_from IS NULL THEN NULL
      ELSE jsonb_build_object('from', prev_from, 'to', prev_to)
    END,
    'generatedAt', now(),
    'currencyNote', 'Amounts stay in the currency recorded on each payment. Different currencies are not added together.',
    'activity', activity
  );

  IF section IS NULL OR section = 'executive' THEN
    result := result || jsonb_build_object(
      'executive', jsonb_build_object(
        'bookings', booking_summary->>'total',
        'confirmed', booking_summary->>'confirmed',
        'pending', booking_summary->>'pending',
        'completed', booking_summary->>'completed',
        'cancelled', booking_summary->>'cancelled',
        'transfers', transfer_body->>'total',
        'cargoOrders', cargo_body->>'orders',
        'customers', customer_body->>'registered',
        'newCustomers', customer_body->>'newRegistrations',
        'approvedEmployees', employee_body->>'approved',
        'pendingEmployees', employee_body->>'pending',
        'previousBookings', CASE WHEN booking_summary IS NULL THEN NULL ELSE prev_booking_summary->>'total' END,
        'activity', activity,
        'departments', departments
      )
    );
  END IF;
  IF (section IS NULL OR section = 'finance') AND finance_body IS NOT NULL THEN
    result := result || jsonb_build_object('finance', finance_body);
  END IF;
  IF (section IS NULL OR section = 'bookings') AND booking_body IS NOT NULL THEN
    result := result || jsonb_build_object('bookings', booking_body);
  END IF;
  IF (section IS NULL OR section = 'transfers') AND transfer_body IS NOT NULL THEN
    result := result || jsonb_build_object('transfers', transfer_body);
  END IF;
  IF (section IS NULL OR section = 'cargo') AND cargo_body IS NOT NULL THEN
    result := result || jsonb_build_object('cargo', cargo_body);
  END IF;
  IF (section IS NULL OR section = 'customers') AND customer_body IS NOT NULL THEN
    result := result || jsonb_build_object('customers', customer_body);
  END IF;
  IF (section IS NULL OR section = 'employees') AND employee_body IS NOT NULL THEN
    result := result || jsonb_build_object('employees', employee_body);
  END IF;
  IF (section IS NULL OR section = 'support') AND support_body IS NOT NULL THEN
    result := result || jsonb_build_object('support', support_body);
  END IF;

  RETURN result;
END;
$$;

CREATE OR REPLACE FUNCTION public.record_report_export(
  _section text,
  _format text,
  _from date DEFAULT NULL,
  _to date DEFAULT NULL,
  _department text DEFAULT NULL,
  _category text DEFAULT NULL,
  _status text DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  ctx jsonb;
  sections text[];
  mail text;
  new_id uuid;
BEGIN
  IF _format NOT IN ('pdf', 'xlsx', 'csv') THEN
    RAISE EXCEPTION 'Choose a PDF, Excel or CSV export.';
  END IF;
  IF NULLIF(btrim(COALESCE(_section, '')), '') IS NULL THEN
    RAISE EXCEPTION 'Choose a report to export.';
  END IF;
  ctx := public.report_context(_department);
  SELECT COALESCE(array_agg(value), ARRAY[]::text[])
  INTO sections
  FROM jsonb_array_elements_text(ctx->'sections') AS value;
  IF NOT (btrim(_section) = ANY (sections)) THEN
    RAISE EXCEPTION 'You cannot export this report.';
  END IF;
  SELECT email INTO mail FROM public.profiles WHERE id = auth.uid();
  INSERT INTO public.audit_logs (actor_id, actor_email, action, entity_type, entity_id, details)
  VALUES (
    auth.uid(),
    mail,
    'report.export',
    'reports',
    btrim(_section),
    jsonb_build_object(
      'format', _format,
      'from', _from,
      'to', _to,
      'department', NULLIF(ctx->>'department', ''),
      'category', NULLIF(btrim(COALESCE(_category, '')), ''),
      'status', NULLIF(btrim(COALESCE(_status, '')), '')
    )
  )
  RETURNING id INTO new_id;
  RETURN new_id;
END;
$$;

REVOKE ALL ON FUNCTION public.admin_report(date, date, text, text, text, text, integer) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.record_report_export(text, text, date, date, text, text, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.admin_report(date, date, text, text, text, text, integer) TO authenticated;
GRANT EXECUTE ON FUNCTION public.record_report_export(text, text, date, date, text, text, text) TO authenticated;
