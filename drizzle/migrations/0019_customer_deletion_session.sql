-- Let an authenticated Super Admin delete a customer from the existing session.
-- Does not require the administrator to enter a password again.
-- Keeps bookings, payments, transfers, cargo and other operational records.

CREATE OR REPLACE FUNCTION public.write_security_audit(
  _actor_id uuid,
  _actor_email text,
  _action text,
  _entity_type text,
  _entity_id text,
  _details jsonb,
  _ip text
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  INSERT INTO public.audit_logs (actor_id, actor_email, action, entity_type, entity_id, details, ip_address)
  VALUES (_actor_id, _actor_email, _action, _entity_type, _entity_id, COALESCE(_details, '{}'::jsonb), _ip);
END;
$$;

CREATE OR REPLACE FUNCTION public.security_actor_is_privileged()
RETURNS boolean
LANGUAGE sql
STABLE
AS $$
  SELECT session_user IN ('postgres', 'supabase_admin', 'service_role')
    OR current_user IN ('postgres', 'supabase_admin', 'service_role')
    OR COALESCE(auth.role(), '') = 'service_role'
    OR COALESCE(current_setting('request.jwt.claim.role', true), '') = 'service_role'
    OR COALESCE(current_setting('role', true), '') = 'service_role';
$$;

ALTER TABLE public.bookings ALTER COLUMN user_id DROP NOT NULL;
ALTER TABLE public.payments ALTER COLUMN user_id DROP NOT NULL;
ALTER TABLE public.airport_transfers ALTER COLUMN user_id DROP NOT NULL;
ALTER TABLE public.cargo_orders ALTER COLUMN user_id DROP NOT NULL;
ALTER TABLE public.conversations ALTER COLUMN user_id DROP NOT NULL;
ALTER TABLE public.messages ALTER COLUMN sender_id DROP NOT NULL;
ALTER TABLE public.documents ALTER COLUMN user_id DROP NOT NULL;
ALTER TABLE public.reviews ALTER COLUMN user_id DROP NOT NULL;
ALTER TABLE public.notifications ALTER COLUMN user_id DROP NOT NULL;

ALTER TABLE public.bookings DROP CONSTRAINT IF EXISTS bookings_user_id_fkey;
ALTER TABLE public.bookings
  ADD CONSTRAINT bookings_user_id_fkey FOREIGN KEY (user_id) REFERENCES auth.users(id) ON DELETE SET NULL;
ALTER TABLE public.payments DROP CONSTRAINT IF EXISTS payments_user_id_fkey;
ALTER TABLE public.payments
  ADD CONSTRAINT payments_user_id_fkey FOREIGN KEY (user_id) REFERENCES auth.users(id) ON DELETE SET NULL;
ALTER TABLE public.airport_transfers DROP CONSTRAINT IF EXISTS airport_transfers_user_id_fkey;
ALTER TABLE public.airport_transfers
  ADD CONSTRAINT airport_transfers_user_id_fkey FOREIGN KEY (user_id) REFERENCES auth.users(id) ON DELETE SET NULL;
ALTER TABLE public.cargo_orders DROP CONSTRAINT IF EXISTS cargo_orders_user_id_fkey;
ALTER TABLE public.cargo_orders
  ADD CONSTRAINT cargo_orders_user_id_fkey FOREIGN KEY (user_id) REFERENCES auth.users(id) ON DELETE SET NULL;
ALTER TABLE public.conversations DROP CONSTRAINT IF EXISTS conversations_user_id_fkey;
ALTER TABLE public.conversations
  ADD CONSTRAINT conversations_user_id_fkey FOREIGN KEY (user_id) REFERENCES auth.users(id) ON DELETE SET NULL;
ALTER TABLE public.messages DROP CONSTRAINT IF EXISTS messages_sender_id_fkey;
ALTER TABLE public.messages
  ADD CONSTRAINT messages_sender_id_fkey FOREIGN KEY (sender_id) REFERENCES auth.users(id) ON DELETE SET NULL;
ALTER TABLE public.documents DROP CONSTRAINT IF EXISTS documents_user_id_fkey;
ALTER TABLE public.documents
  ADD CONSTRAINT documents_user_id_fkey FOREIGN KEY (user_id) REFERENCES auth.users(id) ON DELETE SET NULL;
ALTER TABLE public.reviews DROP CONSTRAINT IF EXISTS reviews_user_id_fkey;
ALTER TABLE public.reviews
  ADD CONSTRAINT reviews_user_id_fkey FOREIGN KEY (user_id) REFERENCES auth.users(id) ON DELETE SET NULL;
ALTER TABLE public.notifications DROP CONSTRAINT IF EXISTS notifications_user_id_fkey;
ALTER TABLE public.notifications
  ADD CONSTRAINT notifications_user_id_fkey FOREIGN KEY (user_id) REFERENCES auth.users(id) ON DELETE SET NULL;

DO $$
BEGIN
  IF EXISTS (
    SELECT 1 FROM information_schema.columns
    WHERE table_schema = 'public' AND table_name = 'service_requests' AND column_name = 'user_id'
  ) THEN
    ALTER TABLE public.service_requests ALTER COLUMN user_id DROP NOT NULL;
    ALTER TABLE public.service_requests DROP CONSTRAINT IF EXISTS service_requests_user_id_fkey;
    ALTER TABLE public.service_requests
      ADD CONSTRAINT service_requests_user_id_fkey FOREIGN KEY (user_id) REFERENCES auth.users(id) ON DELETE SET NULL;
  END IF;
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
  IF row.id IS NULL OR NOT public.is_customer_record(_customer_id) THEN
    RAISE EXCEPTION 'That customer account was not found.';
  END IF;
  IF EXISTS (
    SELECT 1 FROM public.user_roles
    WHERE user_id = _customer_id AND role = 'super_admin'
  ) OR lower(row.email) = 'zimdav02@gmail.com' THEN
    RAISE EXCEPTION 'A Super Administrator account cannot be deleted here.';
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
  SELECT audit_logs.actor_id, audit_logs.actor_email
  INTO actor, actor_email
  FROM public.audit_logs
  WHERE action = 'customer.deleted'
    AND entity_id = _customer_id::text
    AND details->>'outcome' = 'prepared'
  ORDER BY created_at DESC
  LIMIT 1;
  DELETE FROM public.user_roles WHERE user_id = _customer_id;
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

CREATE OR REPLACE FUNCTION public.note_customer_deletion_failure(_customer_id uuid, _reason text)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  IF auth.uid() IS NULL OR NOT public.role_is_active(auth.uid(), ARRAY['super_admin']::public.app_role[]) THEN
    RAISE EXCEPTION 'Only the Super Administrator can permanently delete a customer.';
  END IF;
  PERFORM public.write_security_audit(
    auth.uid(),
    (SELECT email FROM public.profiles WHERE id = auth.uid()),
    'customer.delete_failed',
    'profiles',
    _customer_id::text,
    jsonb_build_object('outcome', 'failed', 'reason', left(COALESCE(_reason, ''), 180)),
    NULL
  );
END;
$$;

REVOKE ALL ON FUNCTION public.prepare_customer_account_deletion(uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.note_customer_deletion_failure(uuid, text) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.finalize_customer_account_deletion(uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.prepare_customer_account_deletion(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.note_customer_deletion_failure(uuid, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.finalize_customer_account_deletion(uuid) TO service_role;
REVOKE ALL ON FUNCTION public.write_security_audit(uuid, text, text, text, text, jsonb, text) FROM PUBLIC, anon, authenticated;
