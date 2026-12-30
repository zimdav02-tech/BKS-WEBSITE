\set ON_ERROR_STOP on

DO $$
DECLARE
  finance_id uuid;
  previous_id uuid;
  other_id uuid;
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

  IF public.finance_portal_allowed(other_id) OR public.has_role(other_id, 'finance_admin') THEN
    RAISE EXCEPTION 'A customer received finance_admin.';
  END IF;

  IF NOT public.finance_portal_allowed(finance_id)
     OR (SELECT encrypted_password FROM auth.users WHERE id = finance_id) <> 'existing-fixture-hash' THEN
    RAISE EXCEPTION 'Existing confirmed accounts must keep their password and cannot register again.';
  END IF;
  BEGIN
    PERFORM public.issue_registration_ticket(public.designated_finance_email(), '192.0.2.50');
    RAISE EXCEPTION 'A confirmed Finance account received another registration ticket.';
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM NOT LIKE '%already registered%' THEN RAISE; END IF;
  END;

  PERFORM set_config('request.jwt.claim.sub', finance_id::text, true);
  BEGIN
    PERFORM public.finance_dashboard();
  EXCEPTION WHEN others THEN
    RAISE EXCEPTION 'The Finance account could not open Finance Portal figures: %', SQLERRM;
  END;
END $$;
