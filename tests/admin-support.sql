\set ON_ERROR_STOP on

INSERT INTO auth.users (email, raw_user_meta_data) VALUES
  ('sup.customer@example.com', '{"full_name":"Support Customer"}'),
  ('sup.support@example.com', '{"full_name":"Support Agent"}'),
  ('sup.manager@example.com', '{"full_name":"Support Manager"}'),
  ('sup.ops@example.com', '{"full_name":"Ops Agent"}'),
  ('sup.finance@example.com', '{"full_name":"Finance Agent"}'),
  ('sup.driver@example.com', '{"full_name":"Driver Agent"}');

CREATE TEMP TABLE people AS
SELECT email, id FROM auth.users WHERE email LIKE 'sup.%@example.com';

INSERT INTO public.user_roles (user_id, role)
SELECT id, 'support'::public.app_role FROM people WHERE email = 'sup.support@example.com'
UNION ALL SELECT id, 'manager'::public.app_role FROM people WHERE email = 'sup.manager@example.com'
UNION ALL SELECT id, 'operations'::public.app_role FROM people WHERE email = 'sup.ops@example.com'
UNION ALL SELECT id, 'finance'::public.app_role FROM people WHERE email = 'sup.finance@example.com'
UNION ALL SELECT id, 'driver'::public.app_role FROM people WHERE email = 'sup.driver@example.com';

INSERT INTO public.employee_profiles (user_id, department, requested_role, employment_status)
SELECT id, 'support'::public.staff_department, 'support'::public.app_role, 'approved' FROM people WHERE email = 'sup.support@example.com'
UNION ALL SELECT id, 'support'::public.staff_department, 'manager'::public.app_role, 'approved' FROM people WHERE email = 'sup.manager@example.com'
UNION ALL SELECT id, 'operations'::public.staff_department, 'operations'::public.app_role, 'approved' FROM people WHERE email = 'sup.ops@example.com'
UNION ALL SELECT id, 'finance'::public.staff_department, 'finance'::public.app_role, 'approved' FROM people WHERE email = 'sup.finance@example.com'
UNION ALL SELECT id, 'operations'::public.staff_department, 'driver'::public.app_role, 'approved' FROM people WHERE email = 'sup.driver@example.com';

CREATE OR REPLACE FUNCTION public._expect_fail(sql text, hint text)
RETURNS void LANGUAGE plpgsql AS $$
BEGIN
  EXECUTE sql;
  RAISE EXCEPTION 'Expected failure containing "%", but the statement succeeded', hint;
EXCEPTION WHEN OTHERS THEN
  IF SQLERRM ILIKE '%' || hint || '%'
     OR SQLERRM ILIKE '%row-level security%'
     OR SQLERRM ILIKE '%permission denied%' THEN
    RETURN;
  END IF;
  RAISE;
END;
$$;

DO $$
DECLARE
  customer uuid;
  agent uuid;
  manager uuid;
  ops uuid;
  finance uuid;
  driver uuid;
  ticket uuid;
  payment_ticket uuid;
  again uuid;
  request_id uuid := gen_random_uuid();
  service_id uuid;
  note_id uuid;
  customer_message uuid;
  refs integer;
BEGIN
  SELECT id INTO customer FROM people WHERE email = 'sup.customer@example.com';
  SELECT id INTO agent FROM people WHERE email = 'sup.support@example.com';
  SELECT id INTO manager FROM people WHERE email = 'sup.manager@example.com';
  SELECT id INTO ops FROM people WHERE email = 'sup.ops@example.com';
  SELECT id INTO finance FROM people WHERE email = 'sup.finance@example.com';
  SELECT id INTO driver FROM people WHERE email = 'sup.driver@example.com';

  EXECUTE 'SET LOCAL ROLE authenticated';
  PERFORM set_config('request.jwt.claim.sub', customer::text, true);
  INSERT INTO public.conversations (user_id, subject) VALUES (customer, 'Need a hand');
  SELECT id INTO ticket FROM public.conversations WHERE user_id = customer;
  IF (SELECT reference FROM public.conversations WHERE id = ticket) IS NULL THEN
    RAISE EXCEPTION 'A customer ticket did not receive a reference';
  END IF;
  IF (SELECT support_status FROM public.conversations WHERE id = ticket) <> 'new' THEN
    RAISE EXCEPTION 'A customer ticket should start as new';
  END IF;
  INSERT INTO public.messages (conversation_id, sender_id, body)
  VALUES (ticket, customer, 'The transfer time changed')
  RETURNING id INTO customer_message;
  PERFORM public._expect_fail(
    format('INSERT INTO public.messages (conversation_id, sender_id, body, is_internal) VALUES (%L, %L, ''secret'', true)', ticket, customer),
    'Internal notes'
  );

  PERFORM set_config('request.jwt.claim.sub', agent::text, true);
  PERFORM public._expect_fail(
    format('UPDATE public.messages SET body = ''rewritten'' WHERE id = %L', customer_message),
    'only mark'
  );
  UPDATE public.messages SET read_at = now() WHERE id = customer_message;
  INSERT INTO public.messages (conversation_id, sender_id, body, is_internal)
  VALUES (ticket, agent, 'Check the booking privately', true)
  RETURNING id INTO note_id;

  PERFORM set_config('request.jwt.claim.sub', customer::text, true);
  IF (SELECT count(*) FROM public.messages WHERE id = note_id) <> 0 THEN
    RAISE EXCEPTION 'A customer could read an internal note';
  END IF;
  PERFORM public._expect_fail(
    format('UPDATE public.conversations SET support_status = ''closed'' WHERE id = %L', ticket),
    'cannot change'
  );

  PERFORM set_config('request.jwt.claim.sub', agent::text, true);
  SELECT (public.create_support_ticket(
    customer, 'Payment question', 'Payment Enquiry', 'normal', 'finance',
    'The receipt does not match.', NULL, NULL, request_id
  )->>'id')::uuid INTO payment_ticket;
  SELECT (public.create_support_ticket(
    customer, 'Payment question', 'Payment Enquiry', 'normal', 'finance',
    'The receipt does not match.', NULL, NULL, request_id
  )->>'id')::uuid INTO again;
  IF again IS DISTINCT FROM payment_ticket THEN
    RAISE EXCEPTION 'A repeated request created a second ticket';
  END IF;
  SELECT count(DISTINCT reference) INTO refs FROM public.conversations;
  IF refs <> (SELECT count(*) FROM public.conversations) THEN
    RAISE EXCEPTION 'Support references are not unique';
  END IF;
  PERFORM public._expect_fail(
    format('SELECT public.update_support_ticket(%L, ''assigned'', ''normal'', ''Payment Enquiry'', ''finance'', %L, NULL, NULL)', payment_ticket, ops),
    'claim'
  );
  PERFORM public.update_support_ticket(ticket, 'assigned', 'high', 'General Enquiry', 'support', agent, NULL, NULL);

  PERFORM set_config('request.jwt.claim.sub', manager::text, true);
  PERFORM public.update_support_ticket(ticket, 'in_progress', 'high', 'Complaint', 'support', agent, NULL, NULL);
  PERFORM public._expect_fail(
    format('SELECT public.update_support_ticket(%L, ''in_progress'', ''urgent'', ''Complaint'', ''finance'', %L, NULL, NULL)', ticket, agent),
    'own department'
  );
  PERFORM public._expect_fail(
    format('SELECT public.update_support_ticket(%L, ''in_progress'', ''urgent'', ''Complaint'', ''support'', %L, NULL, NULL)', ticket, ops),
    'own department'
  );
  PERFORM public._expect_fail(
    format('SELECT public.update_support_ticket(%L, ''resolved'', ''urgent'', ''Complaint'', ''support'', %L, '''', NULL)', ticket, agent),
    'resolved'
  );
  PERFORM public.update_support_ticket(ticket, 'escalated', 'low', 'Complaint', 'support', agent, NULL, NULL);
  IF (SELECT priority FROM public.conversations WHERE id = ticket) <> 'high' THEN
    RAISE EXCEPTION 'An escalation should raise a low priority';
  END IF;
  PERFORM public.update_support_ticket(
    ticket, 'resolved', 'high', 'Complaint', 'support', agent, 'Refunded the difference.', NULL
  );
  IF (SELECT count(*) FROM public.audit_logs WHERE entity_id = ticket::text AND action = 'conversations.resolved') <> 1 THEN
    RAISE EXCEPTION 'Resolving a ticket did not write an audit record';
  END IF;
  IF (SELECT count(*) FROM public.messages WHERE conversation_id = ticket) < 2 THEN
    RAISE EXCEPTION 'Resolving a ticket removed its messages';
  END IF;
  PERFORM set_config('request.jwt.claim.sub', customer::text, true);
  IF (SELECT count(*) FROM public.notifications WHERE title = 'Support ticket resolved') <> 1 THEN
    RAISE EXCEPTION 'The customer was not told the ticket was resolved';
  END IF;
  IF (SELECT count(*) FROM public.notifications WHERE description ILIKE '%privately%') <> 0 THEN
    RAISE EXCEPTION 'An internal note was sent to the customer';
  END IF;
  PERFORM set_config('request.jwt.claim.sub', manager::text, true);

  PERFORM set_config('request.jwt.claim.sub', finance::text, true);
  IF (SELECT count(*) FROM public.conversations WHERE id = payment_ticket) <> 1 THEN
    RAISE EXCEPTION 'Finance could not read a payment enquiry';
  END IF;
  IF (SELECT count(*) FROM public.conversations WHERE id = ticket) <> 0 THEN
    RAISE EXCEPTION 'Finance could read a complaint';
  END IF;
  IF (SELECT count(*) FROM public.messages WHERE id = note_id) <> 0 THEN
    RAISE EXCEPTION 'Finance could read an internal note';
  END IF;
  PERFORM public._expect_fail(
    format('SELECT public.update_support_ticket(%L, ''closed'', ''normal'', ''Payment Enquiry'', ''finance'', NULL, NULL, NULL)', payment_ticket),
    'cannot change'
  );

  PERFORM set_config('request.jwt.claim.sub', ops::text, true);
  IF (SELECT count(*) FROM public.conversations WHERE id = ticket) <> 1 THEN
    RAISE EXCEPTION 'Operations could not read a support ticket';
  END IF;
  UPDATE public.conversations SET priority = 'urgent' WHERE id = ticket;
  IF (SELECT priority FROM public.conversations WHERE id = ticket) = 'urgent' THEN
    RAISE EXCEPTION 'Operations changed a support ticket';
  END IF;

  PERFORM set_config('request.jwt.claim.sub', customer::text, true);
  INSERT INTO public.service_requests (user_id, subject, type) VALUES (customer, 'Collect a parcel', 'cargo')
  RETURNING id INTO service_id;

  PERFORM set_config('request.jwt.claim.sub', agent::text, true);
  UPDATE public.service_requests SET status = 'in_review' WHERE id = service_id;
  IF (SELECT status FROM public.service_requests WHERE id = service_id) = 'in_review' THEN
    RAISE EXCEPTION 'Support changed an operational service request';
  END IF;

  PERFORM set_config('request.jwt.claim.sub', ops::text, true);
  UPDATE public.service_requests SET status = 'in_review', staff_notes = 'Scheduled' WHERE id = service_id;
  IF (SELECT status FROM public.service_requests WHERE id = service_id) <> 'in_review' THEN
    RAISE EXCEPTION 'Operations could not update a service request';
  END IF;
  DELETE FROM public.service_requests WHERE id = service_id;
  IF (SELECT count(*) FROM public.service_requests WHERE id = service_id) <> 1 THEN
    RAISE EXCEPTION 'Operations deleted a service request';
  END IF;

  PERFORM set_config('request.jwt.claim.sub', manager::text, true);
  PERFORM public._expect_fail(
    format('UPDATE public.service_requests SET assigned_to = %L WHERE id = %L', ops, service_id),
    'own department'
  );
  UPDATE public.service_requests SET assigned_to = agent WHERE id = service_id;

  PERFORM set_config('request.jwt.claim.sub', driver::text, true);
  UPDATE public.conversations SET subject = 'taken' WHERE id = ticket;
  PERFORM set_config('request.jwt.claim.sub', agent::text, true);
  IF (SELECT subject FROM public.conversations WHERE id = ticket) = 'taken' THEN
    RAISE EXCEPTION 'A driver changed a support ticket';
  END IF;
  PERFORM public._expect_fail(
    'INSERT INTO public.audit_logs (action, entity_type, entity_id) VALUES (''forged'', ''conversations'', ''x'')',
    'row-level security'
  );

  PERFORM set_config('request.jwt.claim.sub', agent::text, true);
  IF (SELECT count(*) FROM public.audit_logs WHERE entity_type = 'messages' AND entity_id = note_id::text) <> 1 THEN
    RAISE EXCEPTION 'An internal note did not write an audit record';
  END IF;
END;
$$;

RESET ROLE;
SELECT 'Admin support checks passed' AS result;
