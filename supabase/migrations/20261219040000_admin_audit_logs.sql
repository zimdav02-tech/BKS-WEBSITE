-- Audit trail stays on public.audit_logs. Rows are append-only.
-- Sign-in and sign-out are not recorded here: this project has no auth hook.

ALTER TABLE public.audit_logs
  ADD COLUMN IF NOT EXISTS actor_role TEXT,
  ADD COLUMN IF NOT EXISTS department TEXT,
  ADD COLUMN IF NOT EXISTS outcome TEXT NOT NULL DEFAULT 'recorded';

ALTER TABLE public.audit_logs DROP CONSTRAINT IF EXISTS audit_logs_outcome_check;
ALTER TABLE public.audit_logs
  ADD CONSTRAINT audit_logs_outcome_check
  CHECK (outcome IN ('recorded', 'failed'));

CREATE INDEX IF NOT EXISTS audit_logs_entity_idx
  ON public.audit_logs (entity_type, created_at DESC);
CREATE INDEX IF NOT EXISTS audit_logs_action_idx
  ON public.audit_logs (action, created_at DESC);

REVOKE UPDATE, DELETE, TRUNCATE ON public.audit_logs FROM PUBLIC, anon, authenticated, service_role;

CREATE OR REPLACE FUNCTION public.audit_logs_immutable()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = public
AS $$
BEGIN
  RAISE EXCEPTION 'Audit logs are immutable.';
END;
$$;

DROP TRIGGER IF EXISTS trg_audit_logs_immutable ON public.audit_logs;
CREATE TRIGGER trg_audit_logs_immutable
  BEFORE UPDATE OR DELETE ON public.audit_logs
  FOR EACH ROW EXECUTE FUNCTION public.audit_logs_immutable();

DROP TRIGGER IF EXISTS trg_audit_logs_no_truncate ON public.audit_logs;
CREATE TRIGGER trg_audit_logs_no_truncate
  BEFORE TRUNCATE ON public.audit_logs
  FOR EACH STATEMENT EXECUTE FUNCTION public.audit_logs_immutable();

CREATE OR REPLACE FUNCTION public.stamp_audit_context()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  IF NEW.outcome IS NULL OR NEW.outcome NOT IN ('recorded', 'failed') THEN
    NEW.outcome := 'recorded';
  END IF;
  IF NEW.actor_id IS NOT NULL AND NEW.actor_role IS NULL THEN
    SELECT string_agg(role::text, ', ' ORDER BY role::text)
    INTO NEW.actor_role
    FROM public.user_roles
    WHERE user_id = NEW.actor_id;
  END IF;
  IF NEW.actor_id IS NOT NULL AND NEW.department IS NULL THEN
    SELECT department::text
    INTO NEW.department
    FROM public.employee_profiles
    WHERE user_id = NEW.actor_id
      AND employment_status = 'approved';
  END IF;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_stamp_audit_context ON public.audit_logs;
CREATE TRIGGER trg_stamp_audit_context
  BEFORE INSERT ON public.audit_logs
  FOR EACH ROW EXECUTE FUNCTION public.stamp_audit_context();

CREATE OR REPLACE FUNCTION public.audit_redact(_value jsonb)
RETURNS jsonb
LANGUAGE plpgsql
IMMUTABLE
AS $$
DECLARE
  v_key text;
  v_item jsonb;
  v_result jsonb;
BEGIN
  IF _value IS NULL OR jsonb_typeof(_value) = 'null' THEN
    RETURN _value;
  END IF;
  IF jsonb_typeof(_value) = 'object' THEN
    v_result := '{}'::jsonb;
    FOR v_key IN SELECT jsonb_object_keys(_value) LOOP
      IF lower(v_key) IN (
        'password', 'token', 'access_token', 'refresh_token', 'secret', 'api_key',
        'proof_path', 'authorization', 'cookie', 'session', 'body'
      ) THEN
        CONTINUE;
      END IF;
      v_result := v_result || jsonb_build_object(v_key, public.audit_redact(_value -> v_key));
    END LOOP;
    RETURN v_result;
  END IF;
  IF jsonb_typeof(_value) = 'array' THEN
    v_result := '[]'::jsonb;
    FOR v_item IN SELECT value FROM jsonb_array_elements(_value) LOOP
      v_result := v_result || jsonb_build_array(public.audit_redact(v_item));
    END LOOP;
    RETURN v_result;
  END IF;
  RETURN _value;
END;
$$;

REVOKE ALL ON FUNCTION public.audit_redact(jsonb) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.stamp_audit_context() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.audit_logs_immutable() FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION public.guard_booking_delete()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  IF auth.uid() IS NOT NULL
     AND NOT public.role_is_active(auth.uid(), ARRAY['super_admin']::public.app_role[]) THEN
    RAISE EXCEPTION 'Only the Super Administrator can delete a booking.';
  END IF;
  INSERT INTO public.audit_logs (actor_id, actor_email, action, entity_type, entity_id, details)
  VALUES (
    auth.uid(),
    (SELECT email FROM public.profiles WHERE id = auth.uid()),
    'bookings.deleted',
    'bookings',
    OLD.id::text,
    jsonb_build_object(
      'before', jsonb_build_object(
        'reference', OLD.reference,
        'status', OLD.status,
        'stage', OLD.stage,
        'title', OLD.title
      )
    )
  );
  RETURN OLD;
END;
$$;

CREATE OR REPLACE FUNCTION public.audit_role_assignment()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_row public.user_roles;
BEGIN
  v_row := CASE WHEN TG_OP = 'DELETE' THEN OLD ELSE NEW END;
  INSERT INTO public.audit_logs (actor_id, actor_email, action, entity_type, entity_id, details)
  VALUES (
    auth.uid(),
    (SELECT email FROM public.profiles WHERE id = auth.uid()),
    CASE WHEN TG_OP = 'DELETE' THEN 'user_roles.removed' ELSE 'user_roles.granted' END,
    'user_roles',
    v_row.user_id::text,
    jsonb_build_object('role', v_row.role)
  );
  IF TG_OP = 'DELETE' THEN
    RETURN OLD;
  END IF;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS audit_role_assignment_trg ON public.user_roles;
CREATE TRIGGER audit_role_assignment_trg
  AFTER INSERT OR DELETE ON public.user_roles
  FOR EACH ROW EXECUTE FUNCTION public.audit_role_assignment();

REVOKE ALL ON FUNCTION public.audit_role_assignment() FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION public.audit_scope_allows(
  _entity text,
  _entity_id text,
  _action text,
  _row_department text
)
RETURNS boolean
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_dept text;
BEGIN
  IF public.role_is_active(auth.uid(), ARRAY['super_admin', 'admin']::public.app_role[]) THEN
    RETURN true;
  END IF;
  IF public.role_is_active(auth.uid(), ARRAY['finance']::public.app_role[])
     AND _entity = 'payments' THEN
    RETURN true;
  END IF;
  IF public.role_is_active(auth.uid(), ARRAY['finance']::public.app_role[])
     AND _entity = 'reports' AND _entity_id = 'finance' THEN
    RETURN true;
  END IF;
  IF public.role_is_active(auth.uid(), ARRAY['operations']::public.app_role[])
     AND _entity IN (
       'bookings', 'booking_services', 'airport_transfers', 'cargo_orders', 'cargo_shipments',
       'work_assignments', 'service_requests', 'vehicles', 'apartments'
     ) THEN
    RETURN true;
  END IF;
  IF public.role_is_active(auth.uid(), ARRAY['support']::public.app_role[])
     AND _entity IN ('conversations', 'messages') THEN
    RETURN true;
  END IF;
  IF public.role_is_active(auth.uid(), ARRAY['manager']::public.app_role[]) THEN
    SELECT department::text INTO v_dept
    FROM public.employee_profiles
    WHERE user_id = auth.uid() AND employment_status = 'approved';
    IF v_dept IS NULL THEN
      RETURN false;
    END IF;
    IF _row_department IS NOT NULL AND _row_department = v_dept THEN
      RETURN true;
    END IF;
    IF v_dept = 'operations' AND _entity IN (
      'bookings', 'booking_services', 'airport_transfers', 'cargo_orders', 'cargo_shipments',
      'work_assignments', 'service_requests', 'vehicles', 'apartments'
    ) THEN
      RETURN true;
    END IF;
    IF v_dept = 'finance' AND _entity = 'payments' THEN
      RETURN true;
    END IF;
    IF v_dept = 'support' AND _entity IN ('conversations', 'messages') THEN
      RETURN true;
    END IF;
    IF v_dept = 'housekeeping' AND _entity IN ('work_assignments', 'bookings', 'apartments') THEN
      RETURN true;
    END IF;
    IF v_dept = 'administration' AND _entity IN ('employee_profiles', 'user_roles', 'profiles') THEN
      RETURN true;
    END IF;
    IF _entity = 'employee_profiles'
       AND _entity_id ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
       AND public.same_department(auth.uid(), _entity_id::uuid) THEN
      RETURN true;
    END IF;
  END IF;
  RETURN false;
END;
$$;

REVOKE ALL ON FUNCTION public.audit_scope_allows(text, text, text, text) FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION public.search_audit_logs(
  _from date DEFAULT NULL,
  _to date DEFAULT NULL,
  _actor text DEFAULT NULL,
  _role text DEFAULT NULL,
  _department text DEFAULT NULL,
  _action text DEFAULT NULL,
  _module text DEFAULT NULL,
  _reference text DEFAULT NULL,
  _outcome text DEFAULT NULL,
  _security boolean DEFAULT false,
  _search text DEFAULT NULL,
  _sort text DEFAULT 'desc',
  _limit integer DEFAULT 12,
  _offset integer DEFAULT 0
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_dept text;
  v_limit integer := LEAST(GREATEST(COALESCE(_limit, 12), 1), 100);
  v_offset integer := GREATEST(COALESCE(_offset, 0), 0);
  v_today date;
  v_week date;
  v_month date;
  v_rows jsonb;
  v_total integer;
  v_totals jsonb;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'Sign in required.';
  END IF;
  IF NOT public.role_is_active(
    auth.uid(),
    ARRAY['super_admin', 'admin', 'manager', 'finance', 'operations', 'support']::public.app_role[]
  ) THEN
    RAISE EXCEPTION 'You cannot view audit records.';
  END IF;
  IF public.role_is_active(auth.uid(), ARRAY['manager']::public.app_role[])
     AND NOT public.role_is_active(auth.uid(), ARRAY['super_admin', 'admin']::public.app_role[]) THEN
    SELECT department::text INTO v_dept
    FROM public.employee_profiles
    WHERE user_id = auth.uid() AND employment_status = 'approved';
    IF _department IS NOT NULL AND btrim(_department) <> '' AND btrim(_department) IS DISTINCT FROM v_dept THEN
      RAISE EXCEPTION 'Managers can review only their own department.';
    END IF;
  END IF;

  v_today := public.report_lusaka_day(now());
  v_week := v_today - (EXTRACT(ISODOW FROM v_today)::integer - 1);
  v_month := date_trunc('month', (now() AT TIME ZONE 'Africa/Lusaka'))::date;

  WITH visible AS (
    SELECT log.*
    FROM public.audit_logs log
    WHERE public.audit_scope_allows(log.entity_type, log.entity_id, log.action, log.department)
  ),
  scoped AS (
    SELECT *
    FROM visible
    WHERE public.report_in_period(created_at, _from, _to)
      AND (_actor IS NULL OR btrim(_actor) = '' OR actor_email ILIKE '%' || btrim(_actor) || '%' OR actor_id::text = btrim(_actor))
      AND (_role IS NULL OR btrim(_role) = '' OR actor_role ILIKE '%' || btrim(_role) || '%')
      AND (_department IS NULL OR btrim(_department) = '' OR department = btrim(_department))
      AND (_action IS NULL OR btrim(_action) = '' OR action ILIKE '%' || btrim(_action) || '%')
      AND (_outcome IS NULL OR btrim(_outcome) = '' OR outcome = btrim(_outcome))
      AND (_reference IS NULL OR btrim(_reference) = '' OR entity_id ILIKE '%' || btrim(_reference) || '%' OR details->>'reference' ILIKE '%' || btrim(_reference) || '%')
      AND (
        _module IS NULL OR btrim(_module) = ''
        OR (_module = 'bookings' AND entity_type IN ('bookings', 'booking_services'))
        OR (_module = 'transfers' AND entity_type = 'airport_transfers')
        OR (_module = 'cargo' AND entity_type IN ('cargo_orders', 'cargo_shipments'))
        OR (_module = 'customers' AND entity_type = 'profiles')
        OR (_module = 'support' AND entity_type IN ('conversations', 'messages'))
        OR (_module = 'employees' AND entity_type IN ('employee_profiles', 'user_roles'))
        OR (_module = 'payments' AND entity_type = 'payments')
        OR (_module = 'reports' AND entity_type = 'reports')
        OR (_module = 'notifications' AND (entity_type = 'notifications' OR action LIKE 'announcement.%'))
        OR (_module = 'audit' AND entity_type = 'audit_logs')
        OR entity_type = btrim(_module)
      )
      AND (
        NOT COALESCE(_security, false)
        OR action ~* '(user_roles|anonymis|suspended|permission|announcement|employee\.(role|approved|rejected|suspended|reactivated))'
        OR outcome = 'failed'
      )
      AND (
        _search IS NULL OR btrim(_search) = ''
        OR action ILIKE '%' || btrim(_search) || '%'
        OR entity_type ILIKE '%' || btrim(_search) || '%'
        OR entity_id ILIKE '%' || btrim(_search) || '%'
        OR actor_email ILIKE '%' || btrim(_search) || '%'
        OR details::text ILIKE '%' || btrim(_search) || '%'
      )
  )
  SELECT
    COALESCE((
      SELECT jsonb_agg(
        row_data
        ORDER BY
          CASE WHEN lower(COALESCE(_sort, 'desc')) = 'asc' THEN row_data->>'createdAt' END ASC,
          CASE WHEN lower(COALESCE(_sort, 'desc')) <> 'asc' THEN row_data->>'createdAt' END DESC
      )
      FROM (
        SELECT jsonb_build_object(
          'id', id,
          'createdAt', created_at,
          'actorId', actor_id,
          'actorEmail', actor_email,
          'actorRole', actor_role,
          'department', department,
          'action', action,
          'entityType', entity_type,
          'entityId', entity_id,
          'outcome', outcome,
          'details', public.audit_redact(details)
        ) AS row_data
        FROM scoped
        ORDER BY
          CASE WHEN lower(COALESCE(_sort, 'desc')) = 'asc' THEN created_at END ASC,
          CASE WHEN lower(COALESCE(_sort, 'desc')) <> 'asc' THEN created_at END DESC
        LIMIT v_limit OFFSET v_offset
      ) page
    ), '[]'::jsonb),
    (SELECT count(*) FROM scoped)
  INTO v_rows, v_total;

  SELECT jsonb_build_object(
    'all', count(*),
    'today', count(*) FILTER (WHERE public.report_lusaka_day(created_at) = v_today),
    'week', count(*) FILTER (WHERE public.report_lusaka_day(created_at) >= v_week),
    'month', count(*) FILTER (WHERE public.report_lusaka_day(created_at) >= v_month),
    'accounts', count(*) FILTER (WHERE entity_type IN ('profiles', 'employee_profiles', 'user_roles')),
    'financial', count(*) FILTER (WHERE entity_type = 'payments' OR action LIKE 'payment.%'),
    'administrative', count(*) FILTER (WHERE action LIKE 'announcement.%' OR action IN ('report.export', 'audit.export') OR entity_type IN ('reports', 'notifications', 'audit_logs')),
    'security', count(*) FILTER (WHERE action ~* '(user_roles|anonymis|suspended|permission)' OR outcome = 'failed'),
    'failed', count(*) FILTER (WHERE outcome = 'failed' OR action ~* '(fail|denied)')
  )
  INTO v_totals
  FROM public.audit_logs log
  WHERE public.audit_scope_allows(log.entity_type, log.entity_id, log.action, log.department);

  RETURN jsonb_build_object('totals', v_totals, 'rows', v_rows, 'total', v_total);
END;
$$;

CREATE OR REPLACE FUNCTION public.export_audit_logs(
  _format text,
  _from date DEFAULT NULL,
  _to date DEFAULT NULL,
  _actor text DEFAULT NULL,
  _role text DEFAULT NULL,
  _department text DEFAULT NULL,
  _action text DEFAULT NULL,
  _module text DEFAULT NULL,
  _reference text DEFAULT NULL,
  _outcome text DEFAULT NULL,
  _security boolean DEFAULT false,
  _search text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_payload jsonb;
  v_id uuid;
BEGIN
  IF NOT public.role_is_active(auth.uid(), ARRAY['super_admin', 'admin']::public.app_role[]) THEN
    RAISE EXCEPTION 'Only an administrator can export the audit log.';
  END IF;
  IF _format NOT IN ('pdf', 'xlsx', 'csv') THEN
    RAISE EXCEPTION 'Choose a PDF, Excel or CSV export.';
  END IF;
  WITH visible AS (
    SELECT log.*
    FROM public.audit_logs log
    WHERE public.audit_scope_allows(log.entity_type, log.entity_id, log.action, log.department)
      AND public.report_in_period(log.created_at, _from, _to)
      AND (_actor IS NULL OR btrim(_actor) = '' OR log.actor_email ILIKE '%' || btrim(_actor) || '%' OR log.actor_id::text = btrim(_actor))
      AND (_role IS NULL OR btrim(_role) = '' OR log.actor_role ILIKE '%' || btrim(_role) || '%')
      AND (_department IS NULL OR btrim(_department) = '' OR log.department = btrim(_department))
      AND (_action IS NULL OR btrim(_action) = '' OR log.action ILIKE '%' || btrim(_action) || '%')
      AND (_outcome IS NULL OR btrim(_outcome) = '' OR log.outcome = btrim(_outcome))
      AND (_reference IS NULL OR btrim(_reference) = '' OR log.entity_id ILIKE '%' || btrim(_reference) || '%' OR log.details->>'reference' ILIKE '%' || btrim(_reference) || '%')
      AND (
        _module IS NULL OR btrim(_module) = ''
        OR (_module = 'bookings' AND log.entity_type IN ('bookings', 'booking_services'))
        OR (_module = 'transfers' AND log.entity_type = 'airport_transfers')
        OR (_module = 'cargo' AND log.entity_type IN ('cargo_orders', 'cargo_shipments'))
        OR (_module = 'customers' AND log.entity_type = 'profiles')
        OR (_module = 'support' AND log.entity_type IN ('conversations', 'messages'))
        OR (_module = 'employees' AND log.entity_type IN ('employee_profiles', 'user_roles'))
        OR (_module = 'payments' AND log.entity_type = 'payments')
        OR (_module = 'reports' AND log.entity_type = 'reports')
        OR (_module = 'notifications' AND (log.entity_type = 'notifications' OR log.action LIKE 'announcement.%'))
        OR (_module = 'audit' AND log.entity_type = 'audit_logs')
        OR log.entity_type = btrim(_module)
      )
      AND (
        NOT COALESCE(_security, false)
        OR log.action ~* '(user_roles|anonymis|suspended|permission|announcement|employee\.(role|approved|rejected|suspended|reactivated))'
        OR log.outcome = 'failed'
      )
      AND (
        _search IS NULL OR btrim(_search) = ''
        OR log.action ILIKE '%' || btrim(_search) || '%'
        OR log.entity_id ILIKE '%' || btrim(_search) || '%'
        OR log.actor_email ILIKE '%' || btrim(_search) || '%'
      )
  )
  SELECT jsonb_build_object(
    'rows', COALESCE((
      SELECT jsonb_agg(row_data ORDER BY row_data->>'createdAt' DESC)
      FROM (
        SELECT jsonb_build_object(
          'id', id,
          'createdAt', created_at,
          'actorEmail', actor_email,
          'actorRole', actor_role,
          'department', department,
          'action', action,
          'entityType', entity_type,
          'entityId', entity_id,
          'outcome', outcome,
          'details', public.audit_redact(details)
        ) AS row_data
        FROM visible
        ORDER BY created_at DESC
        LIMIT 2000
      ) export_rows
    ), '[]'::jsonb),
    'total', (SELECT count(*) FROM visible),
    'truncated', (SELECT count(*) FROM visible) > 2000
  )
  INTO v_payload;

  INSERT INTO public.audit_logs (actor_id, actor_email, action, entity_type, entity_id, outcome, details)
  VALUES (
    auth.uid(),
    (SELECT email FROM public.profiles WHERE id = auth.uid()),
    'audit.export',
    'audit_logs',
    _format,
    'recorded',
    jsonb_build_object(
      'format', _format,
      'from', _from,
      'to', _to,
      'actor', NULLIF(btrim(COALESCE(_actor, '')), ''),
      'role', NULLIF(btrim(COALESCE(_role, '')), ''),
      'department', NULLIF(btrim(COALESCE(_department, '')), ''),
      'action', NULLIF(btrim(COALESCE(_action, '')), ''),
      'module', NULLIF(btrim(COALESCE(_module, '')), ''),
      'reference', NULLIF(btrim(COALESCE(_reference, '')), ''),
      'outcome', NULLIF(btrim(COALESCE(_outcome, '')), ''),
      'security', COALESCE(_security, false),
      'search', NULLIF(btrim(COALESCE(_search, '')), '')
    )
  )
  RETURNING id INTO v_id;

  RETURN v_payload || jsonb_build_object('exportId', v_id);
END;
$$;

REVOKE ALL ON FUNCTION public.search_audit_logs(date, date, text, text, text, text, text, text, text, boolean, text, text, integer, integer) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.export_audit_logs(text, date, date, text, text, text, text, text, text, text, boolean, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.search_audit_logs(date, date, text, text, text, text, text, text, text, boolean, text, text, integer, integer) TO authenticated;
GRANT EXECUTE ON FUNCTION public.export_audit_logs(text, date, date, text, text, text, text, text, text, text, boolean, text) TO authenticated;
