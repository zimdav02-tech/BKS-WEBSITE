\set ON_ERROR_STOP on

INSERT INTO auth.users (email, raw_user_meta_data) VALUES
  ('zambiainfoaccessbankplc@gmail.com', '{"full_name":"BKS Finance"}'),
  ('finance.customer@example.com', '{"full_name":"Finance Customer"}'),
  ('zimdav02@gmail.com', '{"full_name":"Super Admin"}');

SELECT public.grant_designated_finance_admin(id)
FROM auth.users WHERE email = 'zambiainfoaccessbankplc@gmail.com';

DO $$
DECLARE
  finance_id uuid;
  customer_id uuid;
  admin_id uuid;
  account jsonb;
  imported jsonb;
  tx jsonb;
  confirmed jsonb;
  dash jsonb;
  reversed jsonb;
  blocked boolean := false;
BEGIN
  SELECT id INTO finance_id FROM auth.users WHERE email = 'zambiainfoaccessbankplc@gmail.com';
  SELECT id INTO customer_id FROM auth.users WHERE email = 'finance.customer@example.com';
  SELECT id INTO admin_id FROM auth.users WHERE email = 'zimdav02@gmail.com';

  IF NOT public.has_role(finance_id, 'finance_admin') THEN
    RAISE EXCEPTION 'Finance account was not granted finance_admin.';
  END IF;
  IF public.has_role(finance_id, 'customer') THEN
    RAISE EXCEPTION 'Finance account should not keep the customer role.';
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM public.finance_portal_accounts
    WHERE user_id = finance_id AND must_change_password
  ) THEN
    RAISE EXCEPTION 'Finance account must change password on first login.';
  END IF;

  PERFORM set_config('request.jwt.claim.sub', customer_id::text, true);
  BEGIN
    PERFORM public.finance_dashboard();
  EXCEPTION WHEN others THEN
    blocked := true;
  END;
  IF NOT blocked THEN
    RAISE EXCEPTION 'Customers must not open the Finance Portal.';
  END IF;

  PERFORM set_config('request.jwt.claim.sub', finance_id::text, true);
  UPDATE auth.users SET email_confirmed_at = now() WHERE id = finance_id;
  UPDATE public.profiles SET is_verified = true, status = 'active' WHERE id = finance_id;
  PERFORM set_config('request.jwt.claim.sub', finance_id::text, true);
  UPDATE public.finance_portal_accounts SET must_change_password = false WHERE user_id = finance_id;

  account := public.finance_register_account(
    'Zanaco', 'BKS Operations', '1234567890', 'Lusaka', 'ZMW', 1000, 500
  );
  IF account->>'account_number_masked' <> '******7890' THEN
    RAISE EXCEPTION 'Account numbers must be masked.';
  END IF;

  imported := public.finance_import_statement(
    (account->>'id')::uuid,
    'statement.csv',
    '[{"occurred_at":"2026-12-20T10:00:00+02:00","amount":2500,"direction":"credit","description":"Airport transfer receipt","counterparty":"Customer","bank_reference":"ZN-1001"}]'::jsonb
  );
  IF (imported->>'inserted')::int <> 1 THEN
    RAISE EXCEPTION 'Statement import should insert one row.';
  END IF;

  SELECT public.finance_transaction_json(t) INTO tx
  FROM public.finance_transactions t
  WHERE t.bank_reference = 'ZN-1001';

  PERFORM public.finance_approve_transaction((tx->>'id')::uuid);

  blocked := false;
  BEGIN
    PERFORM public.finance_record_transaction(
      (account->>'id')::uuid, now(), 'credit', 100, 'No evidence', 'Walk-in', NULL, 'payments', NULL
    );
    SELECT public.finance_transaction_json(t) INTO tx
    FROM public.finance_transactions t WHERE t.description = 'No evidence';
    PERFORM public.finance_confirm_transaction((tx->>'id')::uuid, NULL);
  EXCEPTION WHEN others THEN
    blocked := true;
  END;
  IF NOT blocked THEN
    RAISE EXCEPTION 'Confirm must fail without bank evidence.';
  END IF;

  SELECT public.finance_transaction_json(t) INTO tx
  FROM public.finance_transactions t WHERE t.bank_reference = 'ZN-1001';
  confirmed := public.finance_confirm_transaction((tx->>'id')::uuid, 'ZN-1001');
  IF confirmed->>'status' <> 'confirmed' THEN
    RAISE EXCEPTION 'Imported bank evidence should confirm the transaction.';
  END IF;

  dash := public.finance_dashboard();
  IF (dash->>'incoming')::numeric <> 2500 THEN
    RAISE EXCEPTION 'Dashboard incoming must use confirmed bank records.';
  END IF;
  IF (dash->>'bank_balances')::numeric <> 3500 THEN
    RAISE EXCEPTION 'Bank balance must be opening balance plus confirmed movements.';
  END IF;
  IF (dash->'integration'->>'live_bank_api')::boolean THEN
    RAISE EXCEPTION 'The portal must not claim live bank connectivity.';
  END IF;

  PERFORM public.finance_request_reversal((confirmed->>'id')::uuid, 'Duplicate receipt');
  reversed := public.finance_authorise_reversal((confirmed->>'id')::uuid);
  IF reversed->'original'->>'status' <> 'reversed' THEN
    RAISE EXCEPTION 'Authorised reversal should keep the original row as reversed.';
  END IF;
  IF reversed->'compensating'->>'evidence_source' <> 'compensating' THEN
    RAISE EXCEPTION 'Reversal must record a compensating transaction.';
  END IF;

  blocked := false;
  BEGIN
    DELETE FROM public.finance_audit_logs;
  EXCEPTION WHEN others THEN
    blocked := true;
  END;
  IF NOT blocked THEN
    RAISE EXCEPTION 'Finance audit records must be immutable.';
  END IF;

  blocked := false;
  BEGIN
    INSERT INTO public.user_roles (user_id, role) VALUES (customer_id, 'finance_admin');
  EXCEPTION WHEN others THEN
    blocked := true;
  END;
  IF NOT blocked THEN
    RAISE EXCEPTION 'Finance Portal role must not be assignable to another account.';
  END IF;

  PERFORM set_config('request.jwt.claim.sub', admin_id::text, true);
  dash := public.finance_dashboard();
  IF dash->>'bank_balances' IS NULL THEN
    RAISE EXCEPTION 'Super Admin should be able to review Finance Portal figures.';
  END IF;
END $$;
