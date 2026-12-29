\set ON_ERROR_STOP on

-- The migration seeds the Finance profile before any sign-in record exists.
DO $$
DECLARE
  finance_id uuid;
  profile_count integer;
BEGIN
  SELECT profile_id INTO finance_id
  FROM public.designated_finance_seed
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
  IF EXISTS (SELECT 1 FROM auth.users WHERE lower(email) = 'zambiainfoaccessbankplc@gmail.com') THEN
    RAISE EXCEPTION 'The seed must not create a Finance sign-in record before password creation.';
  END IF;
END $$;

-- Password creation links the new sign-in record to the existing Finance profile.
DO $$
DECLARE
  claim jsonb;
  finance_id uuid;
  profile_count integer;
BEGIN
  PERFORM set_config('request.jwt.claim.role', 'service_role', true);
  claim := public.begin_finance_password_claim('zambiainfoaccessbankplc@gmail.com', '127.0.0.1');
  finance_id := (claim->>'profile_id')::uuid;

  INSERT INTO auth.users (id, email, raw_user_meta_data)
  VALUES (finance_id, 'zambiainfoaccessbankplc@gmail.com', '{"full_name":"BKS Finance"}');

  claim := public.complete_finance_password_claim(finance_id);
  IF (claim->>'verified')::boolean THEN
    RAISE EXCEPTION 'Finance access must stay inactive until the email is verified.';
  END IF;
  IF NOT public.has_role(finance_id, 'finance_admin') THEN
    RAISE EXCEPTION 'Password creation dropped the finance_admin role.';
  END IF;
  IF public.has_role(finance_id, 'customer') THEN
    RAISE EXCEPTION 'Password creation assigned the customer role.';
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
    PERFORM public.begin_finance_password_claim('zambiainfoaccessbankplc@gmail.com', '127.0.0.1');
    RAISE EXCEPTION 'A second Finance password claim was allowed.';
  EXCEPTION WHEN others THEN
    IF SQLERRM NOT LIKE '%already registered%' THEN
      RAISE;
    END IF;
  END;
END $$;

-- Verification activates the same Finance account.
DO $$
DECLARE
  finance_id uuid;
BEGIN
  SELECT id INTO finance_id FROM auth.users WHERE email = 'zambiainfoaccessbankplc@gmail.com';
  UPDATE auth.users SET email_confirmed_at = now() WHERE id = finance_id;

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
END $$;

-- Other public emails cannot claim Finance access, and customers still register normally.
INSERT INTO auth.users (email, raw_user_meta_data, email_confirmed_at)
VALUES ('finance.other@example.com', '{"full_name":"Other Customer"}', now());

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

  BEGIN
    PERFORM public.begin_finance_password_claim('finance.other@example.com', '127.0.0.1');
    RAISE EXCEPTION 'A different email was allowed to claim the Finance account.';
  EXCEPTION WHEN others THEN
    IF SQLERRM NOT LIKE '%cannot be registered%' THEN
      RAISE;
    END IF;
  END;
END $$;
