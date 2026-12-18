-- Support tickets stay on conversations and service_requests.
-- This adds the workflow fields, keeps internal notes private, and stops a
-- participant from editing another person's message.

CREATE SEQUENCE IF NOT EXISTS public.support_ref_seq START 1;

ALTER TABLE public.conversations
  ADD COLUMN IF NOT EXISTS reference TEXT,
  ADD COLUMN IF NOT EXISTS category TEXT NOT NULL DEFAULT 'General Enquiry',
  ADD COLUMN IF NOT EXISTS priority TEXT NOT NULL DEFAULT 'normal',
  ADD COLUMN IF NOT EXISTS support_status TEXT NOT NULL DEFAULT 'open',
  ADD COLUMN IF NOT EXISTS department public.staff_department,
  ADD COLUMN IF NOT EXISTS assigned_to UUID REFERENCES auth.users(id) ON DELETE SET NULL,
  ADD COLUMN IF NOT EXISTS due_at TIMESTAMPTZ,
  ADD COLUMN IF NOT EXISTS resolution_note TEXT,
  ADD COLUMN IF NOT EXISTS booking_id UUID REFERENCES public.bookings(id) ON DELETE SET NULL,
  ADD COLUMN IF NOT EXISTS cargo_order_id UUID REFERENCES public.cargo_orders(id) ON DELETE SET NULL,
  ADD COLUMN IF NOT EXISTS client_request_id UUID;

UPDATE public.conversations
SET reference = 'BKS-SUP-' || lpad(nextval('public.support_ref_seq')::text, 6, '0')
WHERE reference IS NULL;

ALTER TABLE public.conversations ALTER COLUMN reference SET NOT NULL;

CREATE UNIQUE INDEX IF NOT EXISTS conversations_reference_key ON public.conversations (reference);
CREATE UNIQUE INDEX IF NOT EXISTS conversations_client_request_once
  ON public.conversations (client_request_id)
  WHERE client_request_id IS NOT NULL;

ALTER TABLE public.conversations DROP CONSTRAINT IF EXISTS conversations_priority_check;
ALTER TABLE public.conversations
  ADD CONSTRAINT conversations_priority_check
  CHECK (priority IN ('low', 'normal', 'high', 'urgent'));

ALTER TABLE public.conversations DROP CONSTRAINT IF EXISTS conversations_status_check;
ALTER TABLE public.conversations
  ADD CONSTRAINT conversations_status_check
  CHECK (support_status IN (
    'new', 'open', 'assigned', 'in_progress', 'awaiting_customer',
    'awaiting_department', 'escalated', 'resolved', 'closed'
  ));

ALTER TABLE public.conversations DROP CONSTRAINT IF EXISTS conversations_category_check;
ALTER TABLE public.conversations
  ADD CONSTRAINT conversations_category_check
  CHECK (category IN (
    'General Enquiry', 'Booking Assistance', 'Airport Transfer', 'Cargo & Logistics',
    'Furnished Apartments', 'Vehicle Hire', 'Payment Enquiry', 'Complaint',
    'Technical Support', 'Other'
  ));

ALTER TABLE public.messages
  ADD COLUMN IF NOT EXISTS is_internal BOOLEAN NOT NULL DEFAULT false;

CREATE OR REPLACE FUNCTION public.support_transition_allowed(_from text, _to text)
RETURNS boolean
LANGUAGE sql
IMMUTABLE
AS $$
  SELECT _from = _to
    OR (_from = 'new' AND _to IN ('open', 'assigned', 'closed'))
    OR (_from = 'open' AND _to IN ('assigned', 'in_progress', 'escalated', 'closed'))
    OR (_from = 'assigned' AND _to IN ('in_progress', 'awaiting_customer', 'awaiting_department', 'escalated', 'closed'))
    OR (_from = 'in_progress' AND _to IN ('awaiting_customer', 'awaiting_department', 'escalated', 'resolved', 'closed'))
    OR (_from = 'awaiting_customer' AND _to IN ('in_progress', 'escalated', 'closed'))
    OR (_from = 'awaiting_department' AND _to IN ('in_progress', 'escalated', 'closed'))
    OR (_from = 'escalated' AND _to IN ('in_progress', 'resolved', 'closed'))
    OR (_from = 'resolved' AND _to = 'closed');
$$;

CREATE OR REPLACE FUNCTION public.support_can_handle()
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT public.role_is_active(auth.uid(), ARRAY['super_admin', 'admin', 'manager', 'support']::public.app_role[]);
$$;

CREATE OR REPLACE FUNCTION public.guard_support_ticket()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  actor uuid := auth.uid();
  manager_only boolean;
BEGIN
  IF TG_OP = 'INSERT' AND NEW.reference IS NULL THEN
    NEW.reference := 'BKS-SUP-' || lpad(nextval('public.support_ref_seq')::text, 6, '0');
  END IF;
  IF TG_OP = 'INSERT' AND actor IS NOT NULL AND actor = NEW.user_id
     AND NOT public.has_any_role(actor, ARRAY['super_admin', 'admin', 'manager', 'support', 'operations', 'finance']::public.app_role[]) THEN
    NEW.support_status := 'new';
    NEW.assigned_to := NULL;
  END IF;
  manager_only := actor IS NOT NULL
    AND public.has_role(actor, 'manager')
    AND NOT public.is_super_admin(actor)
    AND NOT public.has_role(actor, 'admin');
  IF manager_only AND NEW.department IS NOT NULL THEN
    IF (SELECT department FROM public.employee_profiles WHERE user_id = actor) IS DISTINCT FROM NEW.department THEN
      RAISE EXCEPTION 'Managers can manage support only in their own department.';
    END IF;
  END IF;
  IF actor IS NULL OR TG_OP = 'INSERT' THEN
    RETURN NEW;
  END IF;
  IF actor = OLD.user_id AND NOT public.support_can_handle() THEN
    IF NEW.support_status IS DISTINCT FROM OLD.support_status
       OR NEW.priority IS DISTINCT FROM OLD.priority
       OR NEW.category IS DISTINCT FROM OLD.category
       OR NEW.department IS DISTINCT FROM OLD.department
       OR NEW.assigned_to IS DISTINCT FROM OLD.assigned_to
       OR NEW.resolution_note IS DISTINCT FROM OLD.resolution_note
       OR NEW.due_at IS DISTINCT FROM OLD.due_at
       OR NEW.booking_id IS DISTINCT FROM OLD.booking_id
       OR NEW.cargo_order_id IS DISTINCT FROM OLD.cargo_order_id
       OR NEW.reference IS DISTINCT FROM OLD.reference
       OR NEW.user_id IS DISTINCT FROM OLD.user_id THEN
      RAISE EXCEPTION 'You cannot change this support ticket.';
    END IF;
    RETURN NEW;
  END IF;
  IF NOT public.support_can_handle() THEN
    RAISE EXCEPTION 'You cannot change this support ticket.';
  END IF;
  IF manager_only AND NEW.department IS NOT NULL THEN
    IF (SELECT department FROM public.employee_profiles WHERE user_id = actor) IS DISTINCT FROM NEW.department THEN
      RAISE EXCEPTION 'Managers can manage support only in their own department.';
    END IF;
  END IF;
  IF manager_only AND NEW.assigned_to IS NOT NULL AND NOT public.same_department(actor, NEW.assigned_to) THEN
    RAISE EXCEPTION 'Managers can assign only within their own department.';
  END IF;
  IF public.has_role(actor, 'support')
     AND NOT public.is_super_admin(actor)
     AND NOT public.has_role(actor, 'admin')
     AND NOT public.has_role(actor, 'manager')
     AND NEW.assigned_to IS DISTINCT FROM OLD.assigned_to
     AND NEW.assigned_to IS DISTINCT FROM actor THEN
    RAISE EXCEPTION 'Support staff can claim a ticket, not reassign it.';
  END IF;
  IF NEW.support_status IS DISTINCT FROM OLD.support_status
     AND NOT public.support_transition_allowed(OLD.support_status, NEW.support_status) THEN
    RAISE EXCEPTION 'That ticket status change is not allowed.';
  END IF;
  IF NEW.support_status = 'resolved' AND NULLIF(btrim(COALESCE(NEW.resolution_note, '')), '') IS NULL THEN
    RAISE EXCEPTION 'Record how this ticket was resolved.';
  END IF;
  IF NEW.support_status = 'escalated' AND NEW.priority NOT IN ('high', 'urgent') THEN
    NEW.priority := 'high';
  END IF;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS guard_support_ticket_trg ON public.conversations;
CREATE TRIGGER guard_support_ticket_trg
  BEFORE INSERT OR UPDATE ON public.conversations
  FOR EACH ROW EXECUTE FUNCTION public.guard_support_ticket();

CREATE OR REPLACE FUNCTION public.audit_support_ticket()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_action text;
BEGIN
  IF TG_OP = 'INSERT' THEN
    v_action := 'conversations.created';
  ELSIF NEW.support_status IS DISTINCT FROM OLD.support_status AND NEW.support_status = 'escalated' THEN
    v_action := 'conversations.escalated';
  ELSIF NEW.support_status IS DISTINCT FROM OLD.support_status AND NEW.support_status = 'resolved' THEN
    v_action := 'conversations.resolved';
  ELSIF NEW.support_status IS DISTINCT FROM OLD.support_status AND NEW.support_status = 'closed' THEN
    v_action := 'conversations.closed';
  ELSIF NEW.support_status IS DISTINCT FROM OLD.support_status THEN
    v_action := 'conversations.status_changed';
  ELSIF NEW.assigned_to IS DISTINCT FROM OLD.assigned_to THEN
    v_action := 'conversations.assigned';
  ELSIF NEW.priority IS DISTINCT FROM OLD.priority THEN
    v_action := 'conversations.priority_changed';
  ELSE
    RETURN NEW;
  END IF;
  INSERT INTO public.audit_logs (actor_id, actor_email, action, entity_type, entity_id, details)
  VALUES (
    auth.uid(),
    (SELECT email FROM public.profiles WHERE id = auth.uid()),
    v_action,
    'conversations',
    NEW.id::text,
    jsonb_build_object('before', CASE WHEN TG_OP = 'INSERT' THEN NULL ELSE to_jsonb(OLD) END, 'after', to_jsonb(NEW))
  );
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS audit_support_ticket_trg ON public.conversations;
CREATE TRIGGER audit_support_ticket_trg
  AFTER INSERT OR UPDATE ON public.conversations
  FOR EACH ROW EXECUTE FUNCTION public.audit_support_ticket();

CREATE OR REPLACE FUNCTION public.notify_support_ticket()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  IF TG_OP = 'INSERT' THEN
    PERFORM public.notify_roles(
      ARRAY['super_admin', 'admin', 'support']::public.app_role[],
      'New support ticket',
      COALESCE(NEW.reference, NEW.subject),
      'support',
      '/admin/support'
    );
  END IF;
  IF TG_OP = 'UPDATE' AND NEW.assigned_to IS DISTINCT FROM OLD.assigned_to AND NEW.assigned_to IS NOT NULL THEN
    INSERT INTO public.notifications (user_id, title, description, category, action_url)
    VALUES (NEW.assigned_to, 'Support ticket assigned', COALESCE(NEW.reference, NEW.subject), 'support', '/admin/support');
  END IF;
  IF TG_OP = 'UPDATE' AND NEW.support_status IS DISTINCT FROM OLD.support_status
     AND NEW.support_status IN ('escalated', 'resolved', 'closed') THEN
    PERFORM public.notify_roles(
      ARRAY['super_admin', 'admin', 'manager', 'support']::public.app_role[],
      'Support ticket ' || replace(NEW.support_status, '_', ' '),
      COALESCE(NEW.reference, NEW.subject),
      'support',
      '/admin/support'
    );
    IF NEW.user_id IS NOT NULL AND NEW.support_status IN ('resolved', 'closed') THEN
      INSERT INTO public.notifications (user_id, title, description, category, action_url)
      VALUES (NEW.user_id, 'Support ticket ' || NEW.support_status, COALESCE(NEW.reference, NEW.subject), 'support', '/portal');
    END IF;
  END IF;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS notify_support_ticket_trg ON public.conversations;
CREATE TRIGGER notify_support_ticket_trg
  AFTER INSERT OR UPDATE OF assigned_to, support_status ON public.conversations
  FOR EACH ROW EXECUTE FUNCTION public.notify_support_ticket();

CREATE OR REPLACE FUNCTION public.guard_message_write()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  IF auth.uid() IS NOT NULL AND NEW.sender_id IS DISTINCT FROM auth.uid() THEN
    RAISE EXCEPTION 'You can only send a message as yourself.';
  END IF;
  IF NEW.is_internal AND NOT public.support_can_handle() THEN
    RAISE EXCEPTION 'Internal notes are for support staff.';
  END IF;
  IF NULLIF(btrim(COALESCE(NEW.body, '')), '') IS NULL AND NEW.attachment_path IS NULL THEN
    RAISE EXCEPTION 'Write a message before sending.';
  END IF;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS guard_message_write_trg ON public.messages;
CREATE TRIGGER guard_message_write_trg
  BEFORE INSERT ON public.messages
  FOR EACH ROW EXECUTE FUNCTION public.guard_message_write();

CREATE OR REPLACE FUNCTION public.protect_message_author()
RETURNS TRIGGER
LANGUAGE plpgsql
SET search_path = public
AS $$
BEGIN
  IF NEW.sender_id IS DISTINCT FROM OLD.sender_id
     OR NEW.conversation_id IS DISTINCT FROM OLD.conversation_id
     OR NEW.is_internal IS DISTINCT FROM OLD.is_internal THEN
    RAISE EXCEPTION 'A message cannot be moved or reassigned.';
  END IF;
  IF auth.uid() IS NOT NULL AND auth.uid() IS DISTINCT FROM OLD.sender_id THEN
    IF NEW.body IS DISTINCT FROM OLD.body
       OR NEW.attachment_path IS DISTINCT FROM OLD.attachment_path
       OR NEW.attachment_name IS DISTINCT FROM OLD.attachment_name THEN
      RAISE EXCEPTION 'You can only mark another person''s message as read.';
    END IF;
  END IF;
  RETURN NEW;
END;
$$;

CREATE OR REPLACE FUNCTION public.audit_support_message()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  INSERT INTO public.audit_logs (actor_id, actor_email, action, entity_type, entity_id, details)
  VALUES (
    auth.uid(),
    (SELECT email FROM public.profiles WHERE id = auth.uid()),
    CASE WHEN NEW.is_internal THEN 'messages.internal_note' ELSE 'messages.created' END,
    'messages',
    NEW.id::text,
    jsonb_build_object('conversation_id', NEW.conversation_id, 'internal', NEW.is_internal)
  );
  IF NOT NEW.is_internal THEN
    IF NEW.sender_id = (SELECT user_id FROM public.conversations WHERE id = NEW.conversation_id) THEN
      PERFORM public.notify_roles(
        ARRAY['super_admin', 'admin', 'support']::public.app_role[],
        'New customer message',
        left(COALESCE(NEW.body, 'Attachment'), 140),
        'support',
        '/admin/support'
      );
    ELSIF EXISTS (
      SELECT 1 FROM public.messages older
      WHERE older.conversation_id = NEW.conversation_id AND older.id <> NEW.id
    ) THEN
      INSERT INTO public.notifications (user_id, title, description, category, action_url)
      SELECT c.user_id, 'Support reply', left(COALESCE(NEW.body, 'Attachment'), 140), 'support', '/portal'
      FROM public.conversations c
      WHERE c.id = NEW.conversation_id AND c.user_id IS NOT NULL;
    END IF;
  END IF;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS audit_support_message_trg ON public.messages;
CREATE TRIGGER audit_support_message_trg
  AFTER INSERT ON public.messages
  FOR EACH ROW EXECUTE FUNCTION public.audit_support_message();

CREATE OR REPLACE FUNCTION public.guard_service_request_assignment()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  IF auth.uid() IS NULL THEN
    RETURN NEW;
  END IF;
  IF public.has_role(auth.uid(), 'manager')
     AND NOT public.is_super_admin(auth.uid())
     AND NOT public.has_role(auth.uid(), 'admin')
     AND NEW.assigned_to IS NOT NULL
     AND NOT public.same_department(auth.uid(), NEW.assigned_to) THEN
    RAISE EXCEPTION 'Managers can assign only within their own department.';
  END IF;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS guard_service_request_assignment_trg ON public.service_requests;
CREATE TRIGGER guard_service_request_assignment_trg
  BEFORE UPDATE ON public.service_requests
  FOR EACH ROW EXECUTE FUNCTION public.guard_service_request_assignment();

CREATE OR REPLACE FUNCTION public.create_support_ticket(
  _customer_id uuid,
  _subject text,
  _category text,
  _priority text,
  _department public.staff_department,
  _body text,
  _booking_id uuid,
  _cargo_order_id uuid,
  _request_id uuid
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  existing public.conversations;
  created public.conversations;
BEGIN
  IF auth.uid() IS NULL OR NOT public.support_can_handle() THEN
    RAISE EXCEPTION 'You cannot create a support ticket.';
  END IF;
  IF _request_id IS NOT NULL THEN
    SELECT * INTO existing FROM public.conversations WHERE client_request_id = _request_id;
    IF existing.id IS NOT NULL THEN
      RETURN jsonb_build_object('id', existing.id, 'reference', existing.reference, 'status', existing.support_status);
    END IF;
  END IF;
  IF NOT EXISTS (SELECT 1 FROM public.profiles WHERE id = _customer_id) THEN
    RAISE EXCEPTION 'Choose an existing customer.';
  END IF;
  IF public.has_any_role(_customer_id, ARRAY['super_admin', 'admin', 'manager', 'driver', 'housekeeping', 'support', 'finance', 'operations']::public.app_role[]) THEN
    RAISE EXCEPTION 'Choose a customer account.';
  END IF;
  IF NULLIF(btrim(COALESCE(_subject, '')), '') IS NULL OR NULLIF(btrim(COALESCE(_body, '')), '') IS NULL THEN
    RAISE EXCEPTION 'A subject and a description are required.';
  END IF;
  IF _booking_id IS NOT NULL AND NOT EXISTS (
    SELECT 1 FROM public.bookings WHERE id = _booking_id AND user_id = _customer_id
  ) THEN
    RAISE EXCEPTION 'That booking belongs to a different customer.';
  END IF;
  IF _cargo_order_id IS NOT NULL AND NOT EXISTS (
    SELECT 1 FROM public.cargo_orders WHERE id = _cargo_order_id AND user_id = _customer_id
  ) THEN
    RAISE EXCEPTION 'That cargo order belongs to a different customer.';
  END IF;
  INSERT INTO public.conversations (
    user_id, subject, category, priority, support_status, department,
    booking_id, cargo_order_id, client_request_id
  ) VALUES (
    _customer_id, btrim(_subject), COALESCE(NULLIF(btrim(_category), ''), 'General Enquiry'),
    COALESCE(NULLIF(_priority, ''), 'normal'), 'new', _department,
    _booking_id, _cargo_order_id, _request_id
  )
  RETURNING * INTO created;
  INSERT INTO public.messages (conversation_id, sender_id, body, is_internal)
  VALUES (created.id, auth.uid(), btrim(_body), false);
  RETURN jsonb_build_object('id', created.id, 'reference', created.reference, 'status', created.support_status);
END;
$$;

CREATE OR REPLACE FUNCTION public.update_support_ticket(
  _conversation_id uuid,
  _status text,
  _priority text,
  _category text,
  _department public.staff_department,
  _assignee uuid,
  _resolution text,
  _due_at timestamp
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  row public.conversations;
BEGIN
  IF auth.uid() IS NULL OR NOT public.support_can_handle() THEN
    RAISE EXCEPTION 'You cannot change this support ticket.';
  END IF;
  UPDATE public.conversations
  SET
    support_status = _status,
    priority = _priority,
    category = _category,
    department = _department,
    assigned_to = _assignee,
    resolution_note = NULLIF(btrim(COALESCE(_resolution, '')), ''),
    due_at = CASE WHEN _due_at IS NULL THEN NULL ELSE _due_at AT TIME ZONE 'Africa/Lusaka' END
  WHERE id = _conversation_id
  RETURNING * INTO row;
  IF row.id IS NULL THEN
    RAISE EXCEPTION 'That support ticket was not found.';
  END IF;
  RETURN jsonb_build_object('id', row.id, 'reference', row.reference, 'status', row.support_status);
END;
$$;

REVOKE ALL ON FUNCTION public.support_transition_allowed(text, text) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.support_can_handle() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.guard_support_ticket() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.audit_support_ticket() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.notify_support_ticket() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.guard_message_write() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.audit_support_message() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.guard_service_request_assignment() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.create_support_ticket(uuid, text, text, text, public.staff_department, text, uuid, uuid, uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.update_support_ticket(uuid, text, text, text, public.staff_department, uuid, text, timestamp) FROM PUBLIC, anon;

GRANT EXECUTE ON FUNCTION public.create_support_ticket(uuid, text, text, text, public.staff_department, text, uuid, uuid, uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.update_support_ticket(uuid, text, text, text, public.staff_department, uuid, text, timestamp) TO authenticated;
GRANT USAGE, SELECT ON SEQUENCE public.support_ref_seq TO authenticated, service_role;

DROP POLICY IF EXISTS "Participants update conversations" ON public.conversations;
CREATE POLICY "Participants update conversations" ON public.conversations
  FOR UPDATE TO authenticated
  USING (
    user_id = auth.uid()
    OR public.role_is_active(auth.uid(), ARRAY['super_admin', 'admin', 'manager', 'support']::public.app_role[])
  )
  WITH CHECK (
    user_id = auth.uid()
    OR public.role_is_active(auth.uid(), ARRAY['super_admin', 'admin', 'manager', 'support']::public.app_role[])
  );

DROP POLICY IF EXISTS "Users read own conversations" ON public.conversations;
CREATE POLICY "Users read own conversations" ON public.conversations
  FOR SELECT TO authenticated
  USING (
    user_id = auth.uid()
    OR public.role_is_active(auth.uid(), ARRAY['super_admin', 'admin', 'support', 'operations', 'manager']::public.app_role[])
    OR (
      category = 'Payment Enquiry'
      AND public.role_is_active(auth.uid(), ARRAY['finance']::public.app_role[])
    )
  );

DROP POLICY IF EXISTS "Participants read messages" ON public.messages;
CREATE POLICY "Participants read messages" ON public.messages
  FOR SELECT TO authenticated
  USING (
    EXISTS (
      SELECT 1 FROM public.conversations c
      WHERE c.id = messages.conversation_id
        AND (
          (c.user_id = auth.uid() AND messages.is_internal = false)
          OR public.role_is_active(auth.uid(), ARRAY['super_admin', 'admin', 'support', 'operations', 'manager']::public.app_role[])
          OR (
            c.category = 'Payment Enquiry'
            AND messages.is_internal = false
            AND public.role_is_active(auth.uid(), ARRAY['finance']::public.app_role[])
          )
        )
    )
  );

DROP POLICY IF EXISTS "Participants send messages" ON public.messages;
CREATE POLICY "Participants send messages" ON public.messages
  FOR INSERT TO authenticated
  WITH CHECK (
    sender_id = auth.uid()
    AND EXISTS (
      SELECT 1 FROM public.conversations c
      WHERE c.id = conversation_id
        AND (
          (c.user_id = auth.uid() AND is_internal = false)
          OR public.role_is_active(auth.uid(), ARRAY['super_admin', 'admin', 'manager', 'support']::public.app_role[])
        )
    )
  );

DROP POLICY IF EXISTS "Support read ticket audit" ON public.audit_logs;
CREATE POLICY "Support read ticket audit" ON public.audit_logs
  FOR SELECT TO authenticated
  USING (
    entity_type IN ('conversations', 'messages')
    AND public.role_is_active(auth.uid(), ARRAY['manager', 'support', 'operations']::public.app_role[])
  );
