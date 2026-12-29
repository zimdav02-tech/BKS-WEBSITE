-- Repair Super Admin account deletion and let the designated Finance account
-- claim finance_admin on sign-in. Historical bookings, payments and finance
-- rows stay; personal links are cleared instead of deleting those records.

CREATE OR REPLACE FUNCTION public.is_protected_account(_user_id uuid)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT EXISTS (
    SELECT 1
    FROM public.profiles
    WHERE id = _user_id
      AND lower(email) IN (
        'zimdav02@gmail.com',
        'zambianinfoaccessbankplc@gmail.com'
      )
  )
  OR EXISTS (
    SELECT 1
    FROM public.user_roles
    WHERE user_id = _user_id
      AND role IN ('super_admin', 'finance_admin')
  )
  OR EXISTS (
    SELECT 1
    FROM auth.users
    WHERE id = _user_id
      AND lower(email) IN (
        'zimdav02@gmail.com',
        'zambianinfoaccessbankplc@gmail.com'
      )
  );
$$;

CREATE OR REPLACE FUNCTION public.is_directory_account(_user_id uuid)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT EXISTS (SELECT 1 FROM public.profiles WHERE id = _user_id)
    AND NOT public.is_protected_account(_user_id)
    AND NOT public.has_any_role(_user_id, public.customer_staff_roles());
$$;

CREATE OR REPLACE FUNCTION public.list_customer_directory()
RETURNS TABLE(
  id uuid,
  full_name text,
  email text,
  phone text,
  status text,
  created_at timestamp with time zone,
  booking_count integer,
  latest_booking_at timestamp with time zone,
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
  WHERE public.is_directory_account(profile.id)
  GROUP BY profile.id
  ORDER BY profile.created_at DESC;
END;
$$;

DO $$
DECLARE
  item record;
BEGIN
  FOR item IN
    SELECT * FROM (VALUES
      ('booking_notes', 'author_id', 'booking_notes_author_id_fkey'),
      ('work_assignments', 'assignee_id', 'work_assignments_assignee_id_fkey'),
      ('apartment_blackouts', 'created_by', 'apartment_blackouts_created_by_fkey'),
      ('finance_bank_accounts', 'created_by', 'finance_bank_accounts_created_by_fkey'),
      ('finance_statement_imports', 'imported_by', 'finance_statement_imports_imported_by_fkey'),
      ('finance_transactions', 'created_by', 'finance_transactions_created_by_fkey'),
      ('finance_transactions', 'reviewed_by', 'finance_transactions_reviewed_by_fkey'),
      ('finance_transactions', 'confirmed_by', 'finance_transactions_confirmed_by_fkey'),
      ('finance_transactions', 'reversal_authorised_by', 'finance_transactions_reversal_authorised_by_fkey'),
      ('finance_transaction_events', 'actor_id', 'finance_transaction_events_actor_id_fkey'),
      ('finance_audit_logs', 'actor_id', 'finance_audit_logs_actor_id_fkey'),
      ('finance_reconciliations', 'matched_by', 'finance_reconciliations_matched_by_fkey')
    ) AS targets(table_name, column_name, constraint_name)
  LOOP
    IF to_regclass('public.' || item.table_name) IS NULL THEN
      CONTINUE;
    END IF;
    IF NOT EXISTS (
      SELECT 1 FROM information_schema.columns
      WHERE table_schema = 'public'
        AND table_name = item.table_name
        AND column_name = item.column_name
    ) THEN
      CONTINUE;
    END IF;
    EXECUTE format('ALTER TABLE public.%I ALTER COLUMN %I DROP NOT NULL', item.table_name, item.column_name);
    EXECUTE format('ALTER TABLE public.%I DROP CONSTRAINT IF EXISTS %I', item.table_name, item.constraint_name);
    EXECUTE format(
      'ALTER TABLE public.%I ADD CONSTRAINT %I FOREIGN KEY (%I) REFERENCES auth.users(id) ON DELETE SET NULL',
      item.table_name,
      item.constraint_name,
      item.column_name
    );
  END LOOP;
END $$;

CREATE OR REPLACE FUNCTION public.prepare_customer_account_deletion(_customer_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  row public.profiles;
  actor uuid := auth.uid();
BEGIN
  IF actor IS NULL OR NOT public.role_is_active(actor, ARRAY['super_admin']::public.app_role[]) THEN
    PERFORM public.write_security_audit(
      actor,
      (SELECT email FROM public.profiles WHERE id = actor),
      'customer.delete_failed',
      'profiles',
      _customer_id::text,
      jsonb_build_object('outcome', 'denied', 'reason', 'not_super_admin'),
      NULL
    );
    RAISE EXCEPTION 'Only the Super Administrator can permanently delete a customer.';
  END IF;
  IF _customer_id = actor THEN
    RAISE EXCEPTION 'You cannot delete your own account from customer management.';
  END IF;

  SELECT * INTO row FROM public.profiles WHERE id = _customer_id;
  IF row.id IS NULL THEN
    RAISE EXCEPTION 'That customer account was not found.';
  END IF;
  IF public.is_protected_account(_customer_id) THEN
    RAISE EXCEPTION 'A protected administrator account cannot be deleted here.';
  END IF;

  UPDATE public.bookings SET user_id = NULL WHERE user_id = _customer_id;
  UPDATE public.payments SET user_id = NULL WHERE user_id = _customer_id;
  IF EXISTS (
    SELECT 1 FROM information_schema.columns
    WHERE table_schema = 'public' AND table_name = 'airport_transfers' AND column_name = 'emergency_contact'
  ) THEN
    UPDATE public.airport_transfers
    SET user_id = NULL, emergency_contact = NULL
    WHERE user_id = _customer_id;
  ELSE
    UPDATE public.airport_transfers SET user_id = NULL WHERE user_id = _customer_id;
  END IF;
  IF EXISTS (
    SELECT 1 FROM information_schema.columns
    WHERE table_schema = 'public' AND table_name = 'cargo_orders' AND column_name = 'collection_contact'
  ) THEN
    UPDATE public.cargo_orders
    SET
      user_id = NULL,
      collection_contact = NULL,
      collection_phone = NULL,
      delivery_contact = NULL,
      delivery_phone = NULL
    WHERE user_id = _customer_id;
  ELSE
    UPDATE public.cargo_orders SET user_id = NULL WHERE user_id = _customer_id;
  END IF;
  UPDATE public.conversations SET user_id = NULL WHERE user_id = _customer_id;
  UPDATE public.messages SET sender_id = NULL WHERE sender_id = _customer_id;
  UPDATE public.documents SET user_id = NULL WHERE user_id = _customer_id;
  UPDATE public.reviews SET user_id = NULL WHERE user_id = _customer_id;
  UPDATE public.notifications SET user_id = NULL WHERE user_id = _customer_id;
  IF EXISTS (
    SELECT 1 FROM information_schema.columns
    WHERE table_schema = 'public' AND table_name = 'service_requests' AND column_name = 'user_id'
  ) THEN
    UPDATE public.service_requests SET user_id = NULL WHERE user_id = _customer_id;
  END IF;
  IF to_regclass('public.booking_notes') IS NOT NULL THEN
    UPDATE public.booking_notes SET author_id = NULL WHERE author_id = _customer_id;
  END IF;
  IF to_regclass('public.work_assignments') IS NOT NULL THEN
    UPDATE public.work_assignments SET assignee_id = NULL WHERE assignee_id = _customer_id;
  END IF;
  IF to_regclass('public.apartment_blackouts') IS NOT NULL THEN
    UPDATE public.apartment_blackouts SET created_by = NULL WHERE created_by = _customer_id;
  END IF;
  IF to_regclass('public.finance_bank_accounts') IS NOT NULL THEN
    UPDATE public.finance_bank_accounts SET created_by = NULL WHERE created_by = _customer_id;
  END IF;
  IF to_regclass('public.finance_statement_imports') IS NOT NULL THEN
    UPDATE public.finance_statement_imports SET imported_by = NULL WHERE imported_by = _customer_id;
  END IF;
  IF to_regclass('public.finance_transactions') IS NOT NULL THEN
    UPDATE public.finance_transactions
    SET
      created_by = NULL,
      reviewed_by = NULL,
      confirmed_by = NULL,
      reversal_authorised_by = NULL
    WHERE created_by = _customer_id
       OR reviewed_by = _customer_id
       OR confirmed_by = _customer_id
       OR reversal_authorised_by = _customer_id;
  END IF;
  IF to_regclass('public.finance_transaction_events') IS NOT NULL THEN
    UPDATE public.finance_transaction_events SET actor_id = NULL WHERE actor_id = _customer_id;
  END IF;
  IF to_regclass('public.finance_audit_logs') IS NOT NULL THEN
    UPDATE public.finance_audit_logs SET actor_id = NULL WHERE actor_id = _customer_id;
  END IF;
  IF to_regclass('public.finance_reconciliations') IS NOT NULL THEN
    UPDATE public.finance_reconciliations SET matched_by = NULL WHERE matched_by = _customer_id;
  END IF;

  IF to_regclass('public.saved_services') IS NOT NULL THEN
    DELETE FROM public.saved_services WHERE user_id = _customer_id;
  END IF;
  IF to_regclass('public.notification_preferences') IS NOT NULL THEN
    DELETE FROM public.notification_preferences WHERE user_id = _customer_id;
  END IF;
  IF to_regclass('public.activity_events') IS NOT NULL THEN
    DELETE FROM public.activity_events WHERE user_id = _customer_id;
  END IF;

  UPDATE public.profiles
  SET
    status = 'anonymised',
    full_name = 'Deleted customer',
    phone = NULL,
    avatar_url = NULL,
    email = 'deleted+' || left(replace(row.id::text, '-', ''), 12) || '@invalid.bks'
  WHERE id = _customer_id;

  PERFORM public.write_security_audit(
    actor,
    (SELECT email FROM public.profiles WHERE id = actor),
    'customer.deleted',
    'profiles',
    _customer_id::text,
    jsonb_build_object(
      'outcome', 'prepared',
      'email', row.email,
      'name', row.full_name
    ),
    NULL
  );

  RETURN jsonb_build_object('id', row.id, 'email', row.email, 'full_name', row.full_name);
END;
$$;

CREATE OR REPLACE FUNCTION public.finalize_customer_account_deletion(_customer_id uuid)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  actor uuid;
  actor_email text;
BEGIN
  IF NOT public.security_actor_is_privileged() THEN
    RAISE EXCEPTION 'Only the Super Administrator can permanently delete a customer.';
  END IF;
  IF public.is_protected_account(_customer_id) THEN
    RAISE EXCEPTION 'A protected administrator account cannot be deleted here.';
  END IF;
  SELECT audit_logs.actor_id, audit_logs.actor_email
  INTO actor, actor_email
  FROM public.audit_logs
  WHERE action = 'customer.deleted'
    AND entity_id = _customer_id::text
    AND details->>'outcome' = 'prepared'
  ORDER BY created_at DESC
  LIMIT 1;
  DELETE FROM public.user_roles WHERE user_id = _customer_id;
  IF to_regclass('public.employee_profiles') IS NOT NULL THEN
    DELETE FROM public.employee_profiles WHERE user_id = _customer_id;
  END IF;
  IF to_regclass('public.finance_portal_accounts') IS NOT NULL THEN
    DELETE FROM public.finance_portal_accounts WHERE user_id = _customer_id;
  END IF;
  DELETE FROM public.profiles WHERE id = _customer_id;
  PERFORM public.write_security_audit(
    actor,
    COALESCE(actor_email, 'system'),
    'customer.deleted',
    'profiles',
    _customer_id::text,
    jsonb_build_object('outcome', 'completed'),
    NULL
  );
END;
$$;

CREATE OR REPLACE FUNCTION public.guard_role_changes()
RETURNS trigger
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
    IF OLD.role = 'finance_admin' AND auth.uid() IS NOT NULL AND NOT public.is_super_admin(auth.uid()) THEN
      RAISE EXCEPTION 'Only the Super Administrator can remove the Finance Portal role.';
    END IF;
    IF auth.uid() IS NOT NULL
       AND NOT public.is_super_admin(auth.uid())
       AND NOT public.has_role(auth.uid(), 'admin') THEN
      RAISE EXCEPTION 'Only an administrator can change roles.';
    END IF;
    RETURN OLD;
  END IF;

  IF NEW.role = 'finance_admin' THEN
    IF target_email IS DISTINCT FROM 'zambianinfoaccessbankplc@gmail.com'
       AND (auth.uid() IS NULL OR NOT public.is_super_admin(auth.uid())) THEN
      RAISE EXCEPTION 'The Finance Portal role cannot be assigned to this account.';
    END IF;
    IF auth.uid() IS NOT NULL AND auth.uid() = NEW.user_id
       AND target_email = 'zambianinfoaccessbankplc@gmail.com' THEN
      RETURN NEW;
    END IF;
    IF auth.uid() IS NOT NULL AND auth.uid() = NEW.user_id THEN
      RAISE EXCEPTION 'You cannot change your own permissions.';
    END IF;
    IF auth.uid() IS NOT NULL AND NOT public.is_super_admin(auth.uid()) THEN
      RAISE EXCEPTION 'Only the Super Administrator can grant the Finance Portal role.';
    END IF;
    RETURN NEW;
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
    IF NOT public.role_is_active(auth.uid(), ARRAY['super_admin']::public.app_role[])
       AND NOT (
         auth.uid() = OLD.id
         AND lower(OLD.email) = 'zambianinfoaccessbankplc@gmail.com'
         AND NEW.email IS NOT DISTINCT FROM OLD.email
         AND NEW.id IS NOT DISTINCT FROM OLD.id
       ) THEN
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

CREATE OR REPLACE FUNCTION public.ensure_designated_finance_admin()
RETURNS boolean
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  uid uuid := auth.uid();
  mail text;
BEGIN
  IF uid IS NULL THEN
    RETURN false;
  END IF;
  SELECT lower(email) INTO mail FROM auth.users WHERE id = uid;
  IF mail IS DISTINCT FROM 'zambianinfoaccessbankplc@gmail.com' THEN
    RETURN false;
  END IF;
  PERFORM public.grant_designated_finance_admin(uid);
  RETURN true;
END;
$$;

REVOKE ALL ON FUNCTION public.is_protected_account(uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.is_directory_account(uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.ensure_designated_finance_admin() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.ensure_designated_finance_admin() TO authenticated;
GRANT EXECUTE ON FUNCTION public.prepare_customer_account_deletion(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.list_customer_directory() TO authenticated;
REVOKE ALL ON FUNCTION public.finalize_customer_account_deletion(uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.finalize_customer_account_deletion(uuid) TO service_role;

NOTIFY pgrst, 'reload schema';
