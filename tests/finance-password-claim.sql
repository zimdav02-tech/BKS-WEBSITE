\set ON_ERROR_STOP on

-- 0035's reserved profile is preserved, not re-created.
DO $$
DECLARE
  finance_id uuid;
  profile_count integer;
BEGIN
  SELECT id INTO finance_id
  FROM public.profiles
  WHERE email = 'zambiainfoaccessbankplc@gmail.com';

  IF finance_id IS NULL THEN
    RAISE EXCEPTION 'The Finance profile was not pre-seeded.';
  END IF;
  IF NOT public.has_role(finance_id, 'finance_admin') THEN
    RAISE EXCEPTION 'The pre-seeded Finance profile is missing finance_admin.';
  END IF;
  IF public.has_role(finance_id, 'customer') THEN
    RAISE EXCEPTION 'The pre-seeded Finance profile must not have the customer role.';
  END IF;
  SELECT count(*) INTO profile_count
  FROM public.profiles
  WHERE lower(email) = 'zambiainfoaccessbankplc@gmail.com';
  IF profile_count <> 1 THEN
    RAISE EXCEPTION 'The Finance email must have exactly one profile.';
  END IF;
  IF to_regprocedure('public.begin_finance_password_claim(text,text)') IS NOT NULL
     OR to_regprocedure('public.complete_finance_password_claim(uuid)') IS NOT NULL
     OR to_regclass('public.designated_finance_seed') IS NOT NULL
     OR to_regprocedure('public.grant_designated_finance_admin(uuid)') IS NOT NULL
     OR to_regprocedure('public.sync_finance_password_setup()') IS NOT NULL
     OR has_function_privilege('anon','public.issue_registration_ticket(text,text)','execute') THEN
    RAISE EXCEPTION 'A legacy claim path or public administrative grant is still present.';
  END IF;
END $$;

-- Simulate GoTrue generating a new Auth ID. The existing profile and role
-- should move together, preserving the name, other fields and role row ID.
DO $$
DECLARE
  ticket text;
  reserved_id uuid;
  role_id uuid;
  finance_id uuid;
  profile_count integer;
BEGIN
  SELECT id INTO STRICT reserved_id FROM public.profiles WHERE email = public.designated_finance_email();
  SELECT id INTO STRICT role_id FROM public.user_roles WHERE user_id = reserved_id;
  UPDATE public.profiles SET phone = 'saved-field' WHERE id = reserved_id;
  BEGIN
    INSERT INTO auth.users (email, encrypted_password, raw_user_meta_data)
    VALUES (public.designated_finance_email(), 'fixture-hash', '{"role":"finance_admin"}');
    RAISE EXCEPTION 'Signup without a registration ticket was accepted.';
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM NOT LIKE '%must pass the account checks%' THEN RAISE; END IF;
  END;

  ticket := public.issue_registration_ticket(public.designated_finance_email(), '127.0.0.1')->>'ticket';
  INSERT INTO auth.users (email, encrypted_password, raw_user_meta_data)
  VALUES (public.designated_finance_email(), 'signup-hash',
          jsonb_build_object('registration_ticket', ticket, 'role', 'super_admin', 'full_name', 'Ignored'))
  RETURNING id INTO finance_id;
  IF finance_id = reserved_id OR EXISTS (SELECT 1 FROM public.profiles WHERE id = reserved_id)
     OR NOT EXISTS (SELECT 1 FROM public.profiles WHERE id = finance_id AND phone = 'saved-field')
     OR NOT EXISTS (SELECT 1 FROM public.user_roles WHERE id = role_id AND user_id = finance_id)
     OR EXISTS (SELECT 1 FROM auth.users WHERE id = finance_id AND raw_user_meta_data ? 'registration_ticket') THEN
    RAISE EXCEPTION 'The signup did not preserve the original rows or consume the ticket.';
  END IF;
  BEGIN
    INSERT INTO auth.users (email, encrypted_password, raw_user_meta_data)
    VALUES (public.designated_finance_email(), 'other-hash', jsonb_build_object('registration_ticket', ticket));
    RAISE EXCEPTION 'A registration ticket was accepted twice.';
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM NOT LIKE '%must pass the account checks%' THEN RAISE; END IF;
  END;
  IF NOT public.has_role(finance_id, 'finance_admin') THEN
    RAISE EXCEPTION 'Password creation dropped the finance_admin role.';
  END IF;
  IF EXISTS (SELECT 1 FROM public.user_roles WHERE user_id = finance_id AND role <> 'finance_admin')
     OR EXISTS (SELECT 1 FROM public.employee_profiles WHERE user_id = finance_id)
     OR (SELECT full_name FROM public.profiles WHERE id = finance_id) <> 'BKS Finance' THEN
    RAISE EXCEPTION 'The administrative seed changed the reserved identity or added another role.';
  END IF;
  SELECT count(*) INTO profile_count
  FROM public.profiles
  WHERE lower(email) = 'zambiainfoaccessbankplc@gmail.com';
  IF profile_count <> 1 THEN
    RAISE EXCEPTION 'Password creation created a second Finance profile.';
  END IF;
  IF public.finance_portal_allowed(finance_id) THEN
    RAISE EXCEPTION 'Finance Portal access opened before email verification.';
  END IF;

  BEGIN
    UPDATE auth.users SET email_confirmed_at = now() WHERE id = finance_id;
    RAISE EXCEPTION 'Auto-confirmation without a message was accepted.';
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM NOT LIKE '%requires email confirmation%' THEN RAISE; END IF;
  END;
END $$;

-- Verification, not a second password change, activates the existing profile.
\ir ../drizzle/migrations/0037_finance_standard_signup.sql
DO $$
DECLARE
  finance_id uuid;
BEGIN
  SELECT id INTO STRICT finance_id FROM auth.users WHERE email = public.designated_finance_email();
  UPDATE auth.users SET confirmation_sent_at = now() WHERE id = finance_id;
  IF public.finance_portal_allowed(finance_id) THEN RAISE EXCEPTION 'Unverified activation'; END IF;
  BEGIN
    PERFORM public.issue_registration_ticket(public.designated_finance_email(), '127.0.0.1');
    RAISE EXCEPTION 'Registration was repeated before confirmation.';
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM NOT LIKE '%already registered%' THEN RAISE; END IF;
  END;
  UPDATE auth.users SET email_confirmed_at = now() WHERE id = finance_id;
  IF (SELECT encrypted_password FROM auth.users WHERE id = finance_id) <> 'signup-hash' THEN
    RAISE EXCEPTION 'Verification replaced the signup password.';
  END IF;

  IF NOT public.finance_portal_allowed(finance_id) THEN
    RAISE EXCEPTION 'Verified Finance account could not open the Finance Portal.';
  END IF;
  IF NOT public.has_role(finance_id, 'finance_admin') THEN
    RAISE EXCEPTION 'Verification dropped finance_admin.';
  END IF;
  IF public.has_role(finance_id, 'customer') THEN
    RAISE EXCEPTION 'Verification assigned the customer role.';
  END IF;
  IF EXISTS (
    SELECT 1 FROM public.profiles
    WHERE id = finance_id AND (is_verified IS NOT TRUE OR status <> 'active')
  ) THEN
    RAISE EXCEPTION 'Verified Finance account was not activated.';
  END IF;
  PERFORM set_config('request.jwt.claim.sub', finance_id::text, true);
  BEGIN
    PERFORM public.submit_employee_application('support', 'support', 'Not an employee');
    RAISE EXCEPTION 'The designated Finance account submitted an employee application.';
  EXCEPTION WHEN others THEN
    IF SQLERRM NOT LIKE '%cannot register as an employee%' THEN RAISE; END IF;
  END;
  BEGIN
    INSERT INTO public.user_roles(user_id, role) VALUES (finance_id, 'super_admin');
    RAISE EXCEPTION 'Finance assigned itself super_admin.';
  EXCEPTION WHEN others THEN
    IF SQLERRM NOT LIKE '%own permissions%' AND SQLERRM NOT LIKE '%Only the Super Administrator%' THEN RAISE; END IF;
  END;
  PERFORM set_config('request.jwt.claim.sub', '', true);
  UPDATE public.profiles SET status = 'suspended' WHERE id = finance_id;
  PERFORM set_config('request.jwt.claim.sub', finance_id::text, true);
  BEGIN
    UPDATE public.profiles SET status = 'active' WHERE id = finance_id;
    RAISE EXCEPTION 'Finance unsuspended itself.';
  EXCEPTION WHEN others THEN
    IF SQLERRM NOT LIKE '%cannot change account status%' THEN RAISE; END IF;
  END;
  IF public.finance_portal_allowed(finance_id) THEN RAISE EXCEPTION 'Suspension bypassed'; END IF;
END $$;

-- Other public emails cannot claim Finance access, and customers still register normally.
INSERT INTO auth.users (email, raw_user_meta_data, email_confirmed_at)
VALUES ('finance.other@example.com', '{"full_name":"Other Customer","role":"finance_admin"}', now());

DO $$
DECLARE
  other_id uuid;
BEGIN
  SELECT id INTO other_id FROM auth.users WHERE email = 'finance.other@example.com';
  IF NOT public.has_role(other_id, 'customer') THEN
    RAISE EXCEPTION 'Ordinary registration must still assign the customer role.';
  END IF;
  IF public.has_role(other_id, 'finance_admin') THEN
    RAISE EXCEPTION 'A public customer received finance_admin.';
  END IF;

  IF NOT (public.issue_registration_ticket('zambianinfoaccessbankplc@gmail.com','192.0.2.20') ? 'ticket')
     THEN RAISE EXCEPTION 'A near match received special treatment.'; END IF;
  PERFORM set_config('request.jwt.claim.sub', other_id::text, true);
  PERFORM public.submit_employee_application('support', 'support', 'Test application');
  IF NOT EXISTS (SELECT 1 FROM public.employee_profiles
                 WHERE user_id = other_id AND employment_status = 'pending')
     OR public.finance_portal_allowed(other_id) THEN
    RAISE EXCEPTION 'Employee registration no longer follows normal approval.';
  END IF;
END $$;
