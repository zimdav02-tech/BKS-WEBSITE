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
  IF public.issue_registration_ticket(public.designated_finance_email(), '192.0.2.11')
     IS DISTINCT FROM '{"password_setup":false}'::jsonb THEN
    RAISE EXCEPTION 'Registration must wait for an administrator to provision Auth.';
  END IF;
  IF to_regprocedure('public.begin_finance_password_claim(text,text)') IS NOT NULL
     OR to_regprocedure('public.complete_finance_password_claim(uuid)') IS NOT NULL
     OR to_regclass('public.designated_finance_seed') IS NOT NULL
     OR has_function_privilege('authenticated','public.grant_designated_finance_admin(uuid)','execute')
     OR has_function_privilege('anon','public.issue_registration_ticket(text,text)','execute') THEN
    RAISE EXCEPTION 'A legacy claim path or public administrative grant is still present.';
  END IF;
END $$;

-- Simulate the Auth Admin API choosing the reserved ID. Signup metadata
-- cannot choose the ID, role or profile, even for the designated address.
DO $$
DECLARE
  claim jsonb;
  finance_id uuid;
  profile_count integer;
BEGIN
  SELECT id INTO STRICT finance_id FROM public.profiles WHERE email = public.designated_finance_email();
  BEGIN
    INSERT INTO auth.users (email, raw_user_meta_data)
    VALUES (public.designated_finance_email(), '{"role":"finance_admin"}');
    RAISE EXCEPTION 'An unrelated Auth ID was accepted.';
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM NOT LIKE '%requires the administrative seed%' THEN RAISE; END IF;
  END;

  INSERT INTO auth.users (id, email, raw_user_meta_data)
  VALUES (finance_id, 'zambiainfoaccessbankplc@gmail.com', '{"full_name":"Untrusted name"}');
  PERFORM public.grant_designated_finance_admin(finance_id);

  claim := public.issue_registration_ticket('zambiainfoaccessbankplc@gmail.com', '127.0.0.1');
  IF claim IS DISTINCT FROM '{"password_setup":true}'::jsonb THEN
    RAISE EXCEPTION 'Expected a setup email only, never a signup ticket.';
  END IF;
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

  UPDATE auth.users SET encrypted_password = 'unverified-fixture-hash' WHERE id = finance_id;
  IF public.finance_portal_allowed(finance_id) THEN RAISE EXCEPTION 'Unverified activation'; END IF;
END $$;

-- Recovery verifies ownership. Only the subsequent Auth password update activates.
DO $$
DECLARE
  finance_id uuid;
BEGIN
  SELECT id INTO finance_id FROM auth.users WHERE email = 'zambiainfoaccessbankplc@gmail.com';
  UPDATE auth.users SET email_confirmed_at = now() WHERE id = finance_id;
  IF public.finance_portal_allowed(finance_id) THEN
    RAISE EXCEPTION 'Confirmation alone activated an earlier password.';
  END IF;
END $$;

-- A deployment retry between link verification and password creation must
-- not treat a pre-existing Auth hash as proof that setup finished.
\ir ../drizzle/migrations/0036_administrative_finance_seed.sql
DO $$
DECLARE
  finance_id uuid;
  activated timestamptz;
BEGIN
  SELECT id INTO STRICT finance_id FROM auth.users WHERE email = public.designated_finance_email();
  IF public.finance_portal_allowed(finance_id)
     OR NOT (SELECT must_change_password FROM public.finance_portal_accounts WHERE user_id = finance_id) THEN
    RAISE EXCEPTION 'Migration retry bypassed the verified password change.';
  END IF;
  UPDATE auth.users SET encrypted_password = 'verified-fixture-hash' WHERE id = finance_id;
  SELECT password_changed_at INTO STRICT activated FROM public.finance_portal_accounts WHERE user_id = finance_id;
  IF activated IS NULL OR public.issue_registration_ticket(public.designated_finance_email(), '127.0.0.1')
     IS DISTINCT FROM '{"password_setup":false}'::jsonb THEN
    RAISE EXCEPTION 'A second setup was allowed.';
  END IF;
  PERFORM public.grant_designated_finance_admin(finance_id);
  UPDATE auth.users SET encrypted_password = 'later-change' WHERE id = finance_id;
  IF NOT EXISTS (SELECT 1 FROM public.finance_portal_accounts
                 WHERE user_id = finance_id AND password_changed_at = activated AND NOT must_change_password) THEN
    RAISE EXCEPTION 'Re-seeding reopened setup.';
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
