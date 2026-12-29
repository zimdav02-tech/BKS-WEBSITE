\set ON_ERROR_STOP on

DO $$
DECLARE
  finance_id uuid;
  previous_id uuid;
  other_id uuid;
  claimed boolean;
BEGIN
  SELECT id INTO finance_id FROM auth.users WHERE email = 'zambiainfoaccessbankplc@gmail.com';
  SELECT id INTO previous_id FROM auth.users WHERE email = 'zambianinfoaccessbankplc@gmail.com';
  SELECT id INTO other_id FROM auth.users WHERE email = 'finance.other@example.com';

  IF NOT public.has_role(finance_id, 'finance_admin') THEN
    RAISE EXCEPTION 'The registered Finance email was not granted finance_admin.';
  END IF;
  IF public.has_role(finance_id, 'customer') THEN
    RAISE EXCEPTION 'The Finance account must not keep the customer role.';
  END IF;
  IF EXISTS (
    SELECT 1 FROM public.finance_portal_accounts
    WHERE user_id = finance_id AND must_change_password
  ) THEN
    RAISE EXCEPTION 'The already registered Finance account should keep the password it created.';
  END IF;
  IF public.has_role(previous_id, 'finance_admin') THEN
    RAISE EXCEPTION 'The earlier Finance spelling must not keep finance_admin.';
  END IF;
  IF NOT public.has_role(other_id, 'customer') THEN
    RAISE EXCEPTION 'Ordinary customers must keep the customer role.';
  END IF;

  PERFORM set_config('request.jwt.claim.sub', other_id::text, true);
  claimed := public.ensure_designated_finance_admin();
  IF claimed THEN
    RAISE EXCEPTION 'A customer must not claim the Finance Portal role.';
  END IF;
  IF public.has_role(other_id, 'finance_admin') THEN
    RAISE EXCEPTION 'A customer received finance_admin.';
  END IF;

  PERFORM set_config('request.jwt.claim.sub', finance_id::text, true);
  claimed := public.ensure_designated_finance_admin();
  IF NOT claimed THEN
    RAISE EXCEPTION 'The designated Finance account could not claim finance_admin on sign-in.';
  END IF;
  claimed := public.ensure_designated_finance_admin();
  IF NOT claimed THEN
    RAISE EXCEPTION 'A later Finance sign-in could not repeat the finance_admin claim.';
  END IF;
  IF NOT public.has_role(finance_id, 'finance_admin') THEN
    RAISE EXCEPTION 'Sign-in claim did not leave finance_admin in place.';
  END IF;

  PERFORM set_config('request.jwt.claim.sub', finance_id::text, true);
  BEGIN
    PERFORM public.finance_dashboard();
  EXCEPTION WHEN others THEN
    RAISE EXCEPTION 'The Finance account could not open Finance Portal figures: %', SQLERRM;
  END;
END $$;
