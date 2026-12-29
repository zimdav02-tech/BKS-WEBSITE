-- Finance Portal operations. Every write checks the Finance role on the server.
-- Confirming a transaction requires matching bank evidence. Reversals keep the
-- original row and add a compensating transaction.

CREATE SEQUENCE IF NOT EXISTS public.finance_tx_ref_seq START 1;

CREATE OR REPLACE FUNCTION public.finance_next_reference()
RETURNS text
LANGUAGE sql
AS $$
  SELECT 'BKS-FIN-' || lpad(nextval('public.finance_tx_ref_seq')::text, 6, '0');
$$;

CREATE OR REPLACE FUNCTION public.finance_write_audit(
  _action text,
  _reference text,
  _entity_type text,
  _entity_id text,
  _previous text,
  _new text,
  _details jsonb DEFAULT '{}'::jsonb
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  actor uuid := auth.uid();
  mail text;
BEGIN
  SELECT email INTO mail FROM public.profiles WHERE id = actor;
  INSERT INTO public.finance_audit_logs (
    actor_id, actor_email, action, transaction_reference, entity_type, entity_id,
    previous_status, new_status, details
  ) VALUES (
    actor, mail, _action, _reference, _entity_type, _entity_id, _previous, _new, COALESCE(_details, '{}'::jsonb)
  );
  INSERT INTO public.audit_logs (actor_id, actor_email, action, entity_type, entity_id, details)
  VALUES (
    actor,
    mail,
    _action,
    _entity_type,
    _entity_id,
    COALESCE(_details, '{}'::jsonb) || jsonb_build_object(
      'transaction_reference', _reference,
      'previous_status', _previous,
      'new_status', _new
    )
  );
END;
$$;

CREATE OR REPLACE FUNCTION public.finance_notify(
  _title text,
  _description text,
  _reference text,
  _priority text DEFAULT 'normal'
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  INSERT INTO public.notifications (
    user_id, title, description, category, action_url, priority, reference, kind
  )
  SELECT DISTINCT ur.user_id, _title, _description, 'payment', '/finance/notifications',
         COALESCE(_priority, 'normal'), _reference, 'event'
  FROM public.user_roles ur
  WHERE ur.role IN ('finance_admin', 'super_admin');
END;
$$;

CREATE OR REPLACE FUNCTION public.finance_account_balance(_account_id uuid)
RETURNS numeric
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT COALESCE(a.opening_balance, 0)
    + COALESCE((
        SELECT SUM(CASE WHEN t.direction = 'credit' THEN t.amount ELSE -t.amount END)
        FROM public.finance_transactions t
        WHERE t.bank_account_id = a.id
          AND t.status = 'confirmed'
      ), 0)
  FROM public.finance_bank_accounts a
  WHERE a.id = _account_id;
$$;

CREATE OR REPLACE FUNCTION public.finance_division_for_payment(_payment_id uuid)
RETURNS text
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  booking uuid;
  kinds text[];
BEGIN
  SELECT booking_id INTO booking FROM public.payments WHERE id = _payment_id;
  IF booking IS NULL THEN
    RETURN 'payments';
  END IF;
  SELECT array_agg(DISTINCT kind::text) INTO kinds
  FROM public.booking_services
  WHERE booking_id = booking;
  IF kinds IS NULL OR array_length(kinds, 1) IS NULL THEN
    RETURN 'customer_bookings';
  END IF;
  IF array_length(kinds, 1) > 1 THEN
    RETURN 'customer_bookings';
  END IF;
  RETURN CASE kinds[1]
    WHEN 'airport_transfer' THEN 'airport_transfers'
    WHEN 'cargo' THEN 'cargo_logistics'
    WHEN 'logistics' THEN 'cargo_logistics'
    WHEN 'vehicle' THEN 'vehicle_hire'
    WHEN 'apartment' THEN 'apartments'
    WHEN 'property' THEN 'real_estate'
    ELSE 'customer_bookings'
  END;
END;
$$;

CREATE OR REPLACE FUNCTION public.finance_portal_state()
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  actor uuid := public.require_finance_portal();
  must_change boolean := false;
BEGIN
  SELECT COALESCE(must_change_password, false) INTO must_change
  FROM public.finance_portal_accounts
  WHERE user_id = actor;
  RETURN jsonb_build_object(
    'allowed', true,
    'must_change_password', COALESCE(must_change, false) AND public.is_finance_admin(actor),
    'is_finance_admin', public.is_finance_admin(actor),
    'is_super_admin', public.is_super_admin(actor)
  );
END;
$$;

CREATE OR REPLACE FUNCTION public.finance_complete_password_change()
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  actor uuid := public.require_finance_portal();
BEGIN
  UPDATE public.finance_portal_accounts
  SET must_change_password = false,
      password_changed_at = now()
  WHERE user_id = actor;
  PERFORM public.finance_write_audit(
    'finance.password_changed', NULL, 'finance_portal_account', actor::text, NULL, NULL, '{}'::jsonb
  );
END;
$$;

CREATE OR REPLACE FUNCTION public.finance_list_accounts()
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  PERFORM public.require_finance_portal();
  RETURN COALESCE((
    SELECT jsonb_agg(jsonb_build_object(
      'id', a.id,
      'bank_name', a.bank_name,
      'account_name', a.account_name,
      'account_number_masked', public.mask_account_number(a.account_number),
      'branch', a.branch,
      'currency', a.currency,
      'opening_balance', a.opening_balance,
      'current_balance', public.finance_account_balance(a.id),
      'available_funds', public.finance_account_balance(a.id) - COALESCE((
        SELECT SUM(t.amount) FROM public.finance_transactions t
        WHERE t.bank_account_id = a.id
          AND t.direction = 'debit'
          AND t.status IN ('pending', 'approved', 'reversal_requested')
      ), 0),
      'low_balance_threshold', a.low_balance_threshold,
      'status', a.status,
      'notes', a.notes,
      'created_at', a.created_at
    ) ORDER BY a.bank_name, a.account_name)
    FROM public.finance_bank_accounts a
  ), '[]'::jsonb);
END;
$$;

CREATE OR REPLACE FUNCTION public.finance_register_account(
  _bank_name text,
  _account_name text,
  _account_number text,
  _branch text,
  _currency text,
  _opening_balance numeric,
  _low_balance_threshold numeric
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  actor uuid := public.require_finance_portal();
  created public.finance_bank_accounts;
BEGIN
  IF public.is_finance_admin(actor) AND EXISTS (
    SELECT 1 FROM public.finance_portal_accounts WHERE user_id = actor AND must_change_password
  ) THEN
    RAISE EXCEPTION 'Change the initial password before using the Finance Portal.';
  END IF;
  INSERT INTO public.finance_bank_accounts (
    bank_name, account_name, account_number, branch, currency,
    opening_balance, low_balance_threshold, created_by
  ) VALUES (
    btrim(_bank_name), btrim(_account_name), regexp_replace(btrim(_account_number), '\s', '', 'g'),
    NULLIF(btrim(COALESCE(_branch, '')), ''), upper(COALESCE(NULLIF(btrim(_currency), ''), 'ZMW')),
    COALESCE(_opening_balance, 0), COALESCE(_low_balance_threshold, 5000), actor
  )
  RETURNING * INTO created;
  PERFORM public.finance_write_audit(
    'finance.account_registered', NULL, 'finance_bank_account', created.id::text, NULL, created.status,
    jsonb_build_object('bank_name', created.bank_name, 'account_number_masked', public.mask_account_number(created.account_number))
  );
  RETURN jsonb_build_object(
    'id', created.id,
    'account_number_masked', public.mask_account_number(created.account_number)
  );
END;
$$;

CREATE OR REPLACE FUNCTION public.finance_account_activity(_account_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  PERFORM public.require_finance_portal();
  RETURN jsonb_build_object(
    'account', (
      SELECT jsonb_build_object(
        'id', a.id,
        'bank_name', a.bank_name,
        'account_name', a.account_name,
        'account_number_masked', public.mask_account_number(a.account_number),
        'branch', a.branch,
        'currency', a.currency,
        'current_balance', public.finance_account_balance(a.id),
        'status', a.status
      )
      FROM public.finance_bank_accounts a WHERE a.id = _account_id
    ),
    'transactions', COALESCE((
      SELECT jsonb_agg(public.finance_transaction_json(t) ORDER BY t.occurred_at DESC)
      FROM public.finance_transactions t
      WHERE t.bank_account_id = _account_id
    ), '[]'::jsonb)
  );
END;
$$;

CREATE OR REPLACE FUNCTION public.finance_transaction_json(_row public.finance_transactions)
RETURNS jsonb
LANGUAGE sql
STABLE
AS $$
  SELECT jsonb_build_object(
    'id', _row.id,
    'reference', _row.reference,
    'bank_account_id', _row.bank_account_id,
    'occurred_at', _row.occurred_at,
    'direction', _row.direction,
    'amount', _row.amount,
    'currency', _row.currency,
    'description', _row.description,
    'counterparty', _row.counterparty,
    'status', _row.status,
    'bank_reference', _row.bank_reference,
    'evidence_source', _row.evidence_source,
    'evidence_note', _row.evidence_note,
    'supporting_document_path', _row.supporting_document_path,
    'division', _row.division,
    'payment_id', _row.payment_id,
    'booking_id', _row.booking_id,
    'original_transaction_id', _row.original_transaction_id,
    'rejection_reason', _row.rejection_reason,
    'reversal_reason', _row.reversal_reason,
    'created_at', _row.created_at,
    'reviewed_at', _row.reviewed_at,
    'confirmed_at', _row.confirmed_at
  );
$$;

CREATE OR REPLACE FUNCTION public.finance_list_transactions(
  _status text DEFAULT NULL,
  _account_id uuid DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  PERFORM public.require_finance_portal();
  RETURN COALESCE((
    SELECT jsonb_agg(public.finance_transaction_json(t) || jsonb_build_object(
      'bank_name', a.bank_name,
      'account_name', a.account_name,
      'account_number_masked', public.mask_account_number(a.account_number)
    ) ORDER BY t.occurred_at DESC)
    FROM public.finance_transactions t
    JOIN public.finance_bank_accounts a ON a.id = t.bank_account_id
    WHERE (_status IS NULL OR _status = '' OR _status = 'all' OR t.status = _status)
      AND (_account_id IS NULL OR t.bank_account_id = _account_id)
  ), '[]'::jsonb);
END;
$$;

CREATE OR REPLACE FUNCTION public.finance_transaction_detail(_transaction_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  tx public.finance_transactions;
BEGIN
  PERFORM public.require_finance_portal();
  SELECT * INTO tx FROM public.finance_transactions WHERE id = _transaction_id;
  IF tx.id IS NULL THEN
    RAISE EXCEPTION 'Transaction not found.';
  END IF;
  RETURN jsonb_build_object(
    'transaction', public.finance_transaction_json(tx),
    'history', COALESCE((
      SELECT jsonb_agg(jsonb_build_object(
        'id', e.id,
        'action', e.action,
        'previous_status', e.previous_status,
        'new_status', e.new_status,
        'details', e.details,
        'created_at', e.created_at,
        'actor_id', e.actor_id
      ) ORDER BY e.created_at)
      FROM public.finance_transaction_events e
      WHERE e.transaction_id = tx.id
    ), '[]'::jsonb)
  );
END;
$$;

CREATE OR REPLACE FUNCTION public.finance_record_event(
  _tx public.finance_transactions,
  _action text,
  _previous text,
  _new text,
  _details jsonb DEFAULT '{}'::jsonb
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  INSERT INTO public.finance_transaction_events (
    transaction_id, actor_id, action, previous_status, new_status, details
  ) VALUES (
    _tx.id, auth.uid(), _action, _previous, _new, COALESCE(_details, '{}'::jsonb)
  );
  PERFORM public.finance_write_audit(
    _action, _tx.reference, 'finance_transaction', _tx.id::text, _previous, _new, _details
  );
END;
$$;

CREATE OR REPLACE FUNCTION public.finance_record_transaction(
  _account_id uuid,
  _occurred_at timestamptz,
  _direction text,
  _amount numeric,
  _description text,
  _counterparty text,
  _bank_reference text,
  _division text,
  _document_path text
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  actor uuid := public.require_finance_portal();
  account public.finance_bank_accounts;
  created public.finance_transactions;
BEGIN
  SELECT * INTO account FROM public.finance_bank_accounts WHERE id = _account_id AND status = 'active';
  IF account.id IS NULL THEN
    RAISE EXCEPTION 'Choose an active bank account.';
  END IF;
  INSERT INTO public.finance_transactions (
    reference, bank_account_id, occurred_at, direction, amount, currency, description,
    counterparty, status, bank_reference, evidence_source, division, supporting_document_path, created_by
  ) VALUES (
    public.finance_next_reference(), account.id, COALESCE(_occurred_at, now()), _direction, _amount,
    account.currency, btrim(_description), NULLIF(btrim(COALESCE(_counterparty, '')), ''),
    'pending', NULLIF(btrim(COALESCE(_bank_reference, '')), ''),
    CASE WHEN NULLIF(btrim(COALESCE(_bank_reference, '')), '') IS NULL THEN 'manual_record' ELSE 'bank_reference' END,
    NULLIF(_division, ''), NULLIF(_document_path, ''), actor
  )
  RETURNING * INTO created;
  PERFORM public.finance_record_event(created, 'finance.transaction_recorded', NULL, 'pending', '{}'::jsonb);
  PERFORM public.finance_notify(
    CASE WHEN created.direction = 'credit' THEN 'Incoming payment recorded' ELSE 'Outgoing payment recorded' END,
    created.reference || ' is waiting for review.',
    created.reference,
    'high'
  );
  RETURN public.finance_transaction_json(created);
END;
$$;

CREATE OR REPLACE FUNCTION public.finance_import_statement(
  _account_id uuid,
  _filename text,
  _rows jsonb
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  actor uuid := public.require_finance_portal();
  account public.finance_bank_accounts;
  imported public.finance_statement_imports;
  item jsonb;
  created public.finance_transactions;
  inserted integer := 0;
  skipped integer := 0;
  amount numeric;
  direction text;
  bank_ref text;
BEGIN
  SELECT * INTO account FROM public.finance_bank_accounts WHERE id = _account_id;
  IF account.id IS NULL THEN
    RAISE EXCEPTION 'Choose a bank account before importing a statement.';
  END IF;
  INSERT INTO public.finance_statement_imports (bank_account_id, filename, imported_by)
  VALUES (_account_id, _filename, actor)
  RETURNING * INTO imported;

  FOR item IN SELECT value FROM jsonb_array_elements(COALESCE(_rows, '[]'::jsonb))
  LOOP
    amount := abs(COALESCE((item->>'amount')::numeric, 0));
    direction := lower(COALESCE(item->>'direction', CASE WHEN COALESCE((item->>'amount')::numeric, 0) < 0 THEN 'debit' ELSE 'credit' END));
    bank_ref := NULLIF(btrim(COALESCE(item->>'bank_reference', item->>'reference', '')), '');
    IF amount <= 0 OR direction NOT IN ('credit', 'debit') THEN
      skipped := skipped + 1;
      CONTINUE;
    END IF;
    IF bank_ref IS NOT NULL AND EXISTS (
      SELECT 1 FROM public.finance_transactions
      WHERE bank_account_id = _account_id AND bank_reference = bank_ref
    ) THEN
      skipped := skipped + 1;
      CONTINUE;
    END IF;
    INSERT INTO public.finance_transactions (
      reference, bank_account_id, occurred_at, direction, amount, currency, description,
      counterparty, status, bank_reference, evidence_source, evidence_note, import_id, created_by
    ) VALUES (
      public.finance_next_reference(),
      account.id,
      COALESCE((item->>'occurred_at')::timestamptz, now()),
      direction,
      amount,
      account.currency,
      COALESCE(NULLIF(btrim(item->>'description'), ''), 'Imported bank statement line'),
      NULLIF(btrim(COALESCE(item->>'counterparty', '')), ''),
      'pending',
      bank_ref,
      'statement_import',
      'Imported from a bank statement. Confirmation still requires this evidence to match.',
      imported.id,
      actor
    )
    RETURNING * INTO created;
    PERFORM public.finance_record_event(created, 'finance.statement_imported', NULL, 'pending', jsonb_build_object('import_id', imported.id));
    inserted := inserted + 1;
    PERFORM public.finance_notify(
      CASE WHEN direction = 'credit' THEN 'Incoming bank payment imported' ELSE 'Outgoing bank payment imported' END,
      created.reference || ' was imported and is waiting for review.',
      created.reference,
      'normal'
    );
  END LOOP;

  UPDATE public.finance_statement_imports SET row_count = inserted WHERE id = imported.id;
  PERFORM public.finance_write_audit(
    'finance.statement_imported', NULL, 'finance_statement_import', imported.id::text, NULL, NULL,
    jsonb_build_object('inserted', inserted, 'skipped', skipped, 'filename', _filename)
  );
  RETURN jsonb_build_object('import_id', imported.id, 'inserted', inserted, 'skipped', skipped);
END;
$$;

CREATE OR REPLACE FUNCTION public.finance_has_bank_evidence(_tx public.finance_transactions)
RETURNS boolean
LANGUAGE sql
STABLE
AS $$
  SELECT _tx.evidence_source IN ('statement_import', 'bank_reference')
    AND NULLIF(btrim(COALESCE(_tx.bank_reference, '')), '') IS NOT NULL;
$$;

CREATE OR REPLACE FUNCTION public.finance_approve_transaction(_transaction_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  actor uuid := public.require_finance_portal();
  tx public.finance_transactions;
BEGIN
  SELECT * INTO tx FROM public.finance_transactions WHERE id = _transaction_id FOR UPDATE;
  IF tx.id IS NULL THEN RAISE EXCEPTION 'Transaction not found.'; END IF;
  IF tx.status <> 'pending' THEN RAISE EXCEPTION 'Only pending transactions can be approved.'; END IF;
  UPDATE public.finance_transactions
  SET status = 'approved', reviewed_by = actor, reviewed_at = now()
  WHERE id = tx.id
  RETURNING * INTO tx;
  PERFORM public.finance_record_event(tx, 'finance.transaction_approved', 'pending', 'approved', '{}'::jsonb);
  PERFORM public.finance_notify('Transaction approved', tx.reference || ' was approved and still needs bank confirmation.', tx.reference, 'normal');
  RETURN public.finance_transaction_json(tx);
END;
$$;

CREATE OR REPLACE FUNCTION public.finance_reject_transaction(_transaction_id uuid, _reason text)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  actor uuid := public.require_finance_portal();
  tx public.finance_transactions;
  previous text;
BEGIN
  IF char_length(btrim(COALESCE(_reason, ''))) < 3 THEN
    RAISE EXCEPTION 'Enter a rejection reason.';
  END IF;
  SELECT * INTO tx FROM public.finance_transactions WHERE id = _transaction_id FOR UPDATE;
  IF tx.id IS NULL THEN RAISE EXCEPTION 'Transaction not found.'; END IF;
  IF tx.status NOT IN ('pending', 'approved') THEN
    RAISE EXCEPTION 'Only pending or approved transactions can be rejected.';
  END IF;
  previous := tx.status;
  UPDATE public.finance_transactions
  SET status = 'rejected', rejection_reason = btrim(_reason), reviewed_by = actor, reviewed_at = now()
  WHERE id = tx.id
  RETURNING * INTO tx;
  PERFORM public.finance_record_event(tx, 'finance.transaction_rejected', previous, 'rejected', jsonb_build_object('reason', tx.rejection_reason));
  PERFORM public.finance_notify('Transaction rejected', tx.reference || ' was rejected.', tx.reference, 'high');
  RETURN public.finance_transaction_json(tx);
END;
$$;

CREATE OR REPLACE FUNCTION public.finance_confirm_transaction(_transaction_id uuid, _bank_reference text)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  actor uuid := public.require_finance_portal();
  tx public.finance_transactions;
  previous text;
  supplied text := NULLIF(btrim(COALESCE(_bank_reference, '')), '');
  matched boolean := false;
BEGIN
  SELECT * INTO tx FROM public.finance_transactions WHERE id = _transaction_id FOR UPDATE;
  IF tx.id IS NULL THEN RAISE EXCEPTION 'Transaction not found.'; END IF;
  IF tx.status NOT IN ('pending', 'approved') THEN
    RAISE EXCEPTION 'Only pending or approved transactions can be confirmed.';
  END IF;

  IF supplied IS NOT NULL THEN
    UPDATE public.finance_transactions
    SET bank_reference = supplied,
        evidence_source = COALESCE(evidence_source, 'bank_reference')
    WHERE id = tx.id
    RETURNING * INTO tx;
  END IF;

  matched := public.finance_has_bank_evidence(tx)
    OR EXISTS (
      SELECT 1 FROM public.finance_transactions other
      WHERE other.bank_account_id = tx.bank_account_id
        AND other.id <> tx.id
        AND other.evidence_source = 'statement_import'
        AND other.bank_reference IS NOT NULL
        AND other.bank_reference = COALESCE(supplied, tx.bank_reference)
        AND other.amount = tx.amount
        AND other.direction = tx.direction
    );

  IF NOT matched THEN
    RAISE EXCEPTION 'Confirmation needs a verified bank reference or imported statement line.';
  END IF;

  previous := tx.status;
  UPDATE public.finance_transactions
  SET status = 'confirmed', confirmed_by = actor, confirmed_at = now()
  WHERE id = tx.id
  RETURNING * INTO tx;
  PERFORM public.finance_record_event(tx, 'finance.transaction_confirmed', previous, 'confirmed', jsonb_build_object('bank_reference', tx.bank_reference));
  PERFORM public.finance_notify(
    CASE WHEN tx.direction = 'credit' THEN 'Incoming payment confirmed' ELSE 'Outgoing payment confirmed' END,
    tx.reference || ' was confirmed against bank evidence.',
    tx.reference,
    'normal'
  );
  PERFORM public.finance_check_account_alerts(tx.bank_account_id);
  RETURN public.finance_transaction_json(tx);
END;
$$;

CREATE OR REPLACE FUNCTION public.finance_check_account_alerts(_account_id uuid)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  account public.finance_bank_accounts;
  balance numeric;
  avg_amount numeric;
  latest public.finance_transactions;
BEGIN
  SELECT * INTO account FROM public.finance_bank_accounts WHERE id = _account_id;
  balance := public.finance_account_balance(_account_id);
  IF balance < account.low_balance_threshold THEN
    PERFORM public.finance_notify(
      'Low account balance',
      account.bank_name || ' ' || public.mask_account_number(account.account_number) || ' is below the low-balance threshold.',
      account.id::text,
      'urgent'
    );
  END IF;
  SELECT * INTO latest
  FROM public.finance_transactions
  WHERE bank_account_id = _account_id AND status = 'confirmed'
  ORDER BY confirmed_at DESC NULLS LAST
  LIMIT 1;
  SELECT AVG(amount) INTO avg_amount
  FROM public.finance_transactions
  WHERE bank_account_id = _account_id
    AND status = 'confirmed'
    AND confirmed_at > now() - interval '30 days';
  IF latest.id IS NOT NULL AND avg_amount IS NOT NULL AND latest.amount > avg_amount * (SELECT unusual_amount_multiplier FROM public.finance_settings WHERE id) THEN
    PERFORM public.finance_notify(
      'Unusual financial activity',
      latest.reference || ' is larger than recent confirmed activity on this account.',
      latest.reference,
      'urgent'
    );
  END IF;
END;
$$;

CREATE OR REPLACE FUNCTION public.finance_request_reversal(_transaction_id uuid, _reason text)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  actor uuid := public.require_finance_portal();
  tx public.finance_transactions;
  threshold numeric;
BEGIN
  IF char_length(btrim(COALESCE(_reason, ''))) < 3 THEN
    RAISE EXCEPTION 'Enter a reversal reason.';
  END IF;
  SELECT * INTO tx FROM public.finance_transactions WHERE id = _transaction_id FOR UPDATE;
  IF tx.id IS NULL THEN RAISE EXCEPTION 'Transaction not found.'; END IF;
  IF tx.status <> 'confirmed' THEN
    RAISE EXCEPTION 'Only confirmed transactions can be reversed.';
  END IF;
  SELECT high_value_reversal_amount INTO threshold FROM public.finance_settings WHERE id;
  UPDATE public.finance_transactions
  SET status = 'reversal_requested', reversal_reason = btrim(_reason), reviewed_by = actor, reviewed_at = now()
  WHERE id = tx.id
  RETURNING * INTO tx;
  PERFORM public.finance_record_event(tx, 'finance.reversal_requested', 'confirmed', 'reversal_requested', jsonb_build_object('reason', tx.reversal_reason, 'needs_extra_authorisation', tx.amount >= threshold));
  PERFORM public.finance_notify('Reversal requested', tx.reference || ' has a reversal request.', tx.reference, 'urgent');
  RETURN public.finance_transaction_json(tx);
END;
$$;

CREATE OR REPLACE FUNCTION public.finance_authorise_reversal(_transaction_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  actor uuid := public.require_finance_portal();
  tx public.finance_transactions;
  compensating public.finance_transactions;
  threshold numeric;
BEGIN
  SELECT * INTO tx FROM public.finance_transactions WHERE id = _transaction_id FOR UPDATE;
  IF tx.id IS NULL THEN RAISE EXCEPTION 'Transaction not found.'; END IF;
  IF tx.status <> 'reversal_requested' THEN
    RAISE EXCEPTION 'There is no reversal request to authorise.';
  END IF;
  SELECT high_value_reversal_amount INTO threshold FROM public.finance_settings WHERE id;
  IF tx.amount >= threshold AND NOT public.is_super_admin(actor) THEN
    RAISE EXCEPTION 'High-value reversals need Super Administrator authorisation.';
  END IF;

  -- No live bank reversal API is configured. Record a compensating transaction.
  INSERT INTO public.finance_transactions (
    reference, bank_account_id, occurred_at, direction, amount, currency, description,
    counterparty, status, bank_reference, evidence_source, evidence_note, division,
    original_transaction_id, created_by, confirmed_by, confirmed_at
  ) VALUES (
    public.finance_next_reference(),
    tx.bank_account_id,
    now(),
    CASE WHEN tx.direction = 'credit' THEN 'debit' ELSE 'credit' END,
    tx.amount,
    tx.currency,
    'Compensating reversal of ' || tx.reference,
    tx.counterparty,
    'confirmed',
    tx.bank_reference,
    'compensating',
    'Recorded because no authorised bank reversal API is configured.',
    tx.division,
    tx.id,
    actor,
    actor,
    now()
  )
  RETURNING * INTO compensating;

  UPDATE public.finance_transactions
  SET status = 'reversed', reversal_authorised_by = actor
  WHERE id = tx.id
  RETURNING * INTO tx;

  PERFORM public.finance_record_event(tx, 'finance.transaction_reversed', 'reversal_requested', 'reversed', jsonb_build_object('compensating_reference', compensating.reference));
  PERFORM public.finance_record_event(compensating, 'finance.compensating_transaction', NULL, 'confirmed', jsonb_build_object('original_reference', tx.reference));
  PERFORM public.finance_notify('Transaction reversed', tx.reference || ' was reversed with compensating entry ' || compensating.reference || '.', tx.reference, 'high');
  RETURN jsonb_build_object('original', public.finance_transaction_json(tx), 'compensating', public.finance_transaction_json(compensating));
END;
$$;

CREATE OR REPLACE FUNCTION public.finance_unreconciled_payments()
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  PERFORM public.require_finance_portal();
  RETURN COALESCE((
    SELECT jsonb_agg(jsonb_build_object(
      'id', p.id,
      'reference', p.reference,
      'amount', p.amount,
      'currency', p.currency,
      'status', p.status,
      'method', p.method,
      'booking_id', p.booking_id,
      'created_at', p.created_at,
      'division', public.finance_division_for_payment(p.id),
      'received_in_bank', false
    ) ORDER BY p.created_at DESC)
    FROM public.payments p
    WHERE NOT EXISTS (
      SELECT 1 FROM public.finance_reconciliations r WHERE r.payment_id = p.id
    )
  ), '[]'::jsonb);
END;
$$;

CREATE OR REPLACE FUNCTION public.finance_reconcile_payment(_payment_id uuid, _transaction_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  actor uuid := public.require_finance_portal();
  pay public.payments;
  tx public.finance_transactions;
BEGIN
  SELECT * INTO pay FROM public.payments WHERE id = _payment_id;
  SELECT * INTO tx FROM public.finance_transactions WHERE id = _transaction_id FOR UPDATE;
  IF pay.id IS NULL OR tx.id IS NULL THEN
    RAISE EXCEPTION 'Choose a payment and a bank transaction.';
  END IF;
  IF tx.status <> 'confirmed' OR tx.direction <> 'credit' THEN
    RAISE EXCEPTION 'Reconcile against a confirmed incoming bank transaction.';
  END IF;
  IF pay.amount <> tx.amount OR pay.currency <> tx.currency THEN
    RAISE EXCEPTION 'The payment amount and currency must match the bank transaction.';
  END IF;
  INSERT INTO public.finance_reconciliations (payment_id, transaction_id, matched_by)
  VALUES (pay.id, tx.id, actor);
  UPDATE public.finance_transactions
  SET payment_id = pay.id,
      booking_id = pay.booking_id,
      division = public.finance_division_for_payment(pay.id)
  WHERE id = tx.id
  RETURNING * INTO tx;
  PERFORM public.finance_record_event(tx, 'finance.payment_reconciled', tx.status, tx.status, jsonb_build_object('payment_id', pay.id, 'payment_reference', pay.reference));
  RETURN public.finance_transaction_json(tx);
END;
$$;

CREATE OR REPLACE FUNCTION public.finance_dashboard()
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  today date := (now() AT TIME ZONE 'Africa/Lusaka')::date;
BEGIN
  PERFORM public.require_finance_portal();
  RETURN jsonb_build_object(
    'bank_balances', COALESCE((SELECT SUM(public.finance_account_balance(id)) FROM public.finance_bank_accounts WHERE status = 'active'), 0),
    'available_funds', COALESCE((
      SELECT SUM(
        public.finance_account_balance(a.id) - COALESCE((
          SELECT SUM(t.amount) FROM public.finance_transactions t
          WHERE t.bank_account_id = a.id AND t.direction = 'debit' AND t.status IN ('pending', 'approved', 'reversal_requested')
        ), 0)
      )
      FROM public.finance_bank_accounts a WHERE a.status = 'active'
    ), 0),
    'incoming', COALESCE((SELECT SUM(amount) FROM public.finance_transactions WHERE direction = 'credit' AND status = 'confirmed'), 0),
    'outgoing', COALESCE((SELECT SUM(amount) FROM public.finance_transactions WHERE direction = 'debit' AND status = 'confirmed'), 0),
    'pending', COALESCE((SELECT COUNT(*) FROM public.finance_transactions WHERE status IN ('pending', 'approved', 'reversal_requested')), 0),
    'pending_amount', COALESCE((SELECT SUM(amount) FROM public.finance_transactions WHERE status IN ('pending', 'approved', 'reversal_requested')), 0),
    'daily', public.finance_period_summary(today, today),
    'weekly', public.finance_period_summary(today - 6, today),
    'monthly', public.finance_period_summary(date_trunc('month', today)::date, today),
    'accounts', public.finance_list_accounts(),
    'chart', COALESCE((
      SELECT jsonb_agg(jsonb_build_object(
        'day', day,
        'income', income,
        'expenditure', expenditure
      ) ORDER BY day)
      FROM (
        SELECT (occurred_at AT TIME ZONE 'Africa/Lusaka')::date AS day,
               COALESCE(SUM(amount) FILTER (WHERE direction = 'credit' AND status = 'confirmed'), 0) AS income,
               COALESCE(SUM(amount) FILTER (WHERE direction = 'debit' AND status = 'confirmed'), 0) AS expenditure
        FROM public.finance_transactions
        WHERE occurred_at >= (today - 13)
        GROUP BY 1
      ) series
    ), '[]'::jsonb),
    'integration', jsonb_build_object(
      'live_bank_api', false,
      'note', 'Live bank connectivity is not configured. Balances use registered accounts and verified bank records.'
    )
  );
END;
$$;

CREATE OR REPLACE FUNCTION public.finance_period_summary(_from date, _to date)
RETURNS jsonb
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT jsonb_build_object(
    'from', _from,
    'to', _to,
    'income', COALESCE(SUM(amount) FILTER (WHERE direction = 'credit' AND status = 'confirmed'), 0),
    'expenditure', COALESCE(SUM(amount) FILTER (WHERE direction = 'debit' AND status = 'confirmed'), 0),
    'pending', COALESCE(COUNT(*) FILTER (WHERE status IN ('pending', 'approved', 'reversal_requested')), 0),
    'confirmed', COALESCE(COUNT(*) FILTER (WHERE status = 'confirmed'), 0)
  )
  FROM public.finance_transactions
  WHERE (occurred_at AT TIME ZONE 'Africa/Lusaka')::date BETWEEN _from AND _to;
$$;

CREATE OR REPLACE FUNCTION public.finance_division_activity()
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  PERFORM public.require_finance_portal();
  RETURN jsonb_build_object(
    'verified_bank', COALESCE((
      SELECT jsonb_agg(jsonb_build_object(
        'division', COALESCE(division, 'other'),
        'incoming', incoming,
        'outgoing', outgoing
      ))
      FROM (
        SELECT COALESCE(division, 'other') AS division,
               COALESCE(SUM(amount) FILTER (WHERE direction = 'credit' AND status = 'confirmed'), 0) AS incoming,
               COALESCE(SUM(amount) FILTER (WHERE direction = 'debit' AND status = 'confirmed'), 0) AS outgoing
        FROM public.finance_transactions
        GROUP BY 1
      ) bank
    ), '[]'::jsonb),
    'submitted_payments', COALESCE((
      SELECT jsonb_agg(jsonb_build_object(
        'division', division,
        'submitted', submitted,
        'approved_internally', approved_internally,
        'reconciled_to_bank', reconciled
      ))
      FROM (
        SELECT public.finance_division_for_payment(p.id) AS division,
               COALESCE(SUM(p.amount), 0) AS submitted,
               COALESCE(SUM(p.amount) FILTER (WHERE p.status = 'approved'), 0) AS approved_internally,
               COALESCE(SUM(p.amount) FILTER (WHERE r.id IS NOT NULL), 0) AS reconciled
        FROM public.payments p
        LEFT JOIN public.finance_reconciliations r ON r.payment_id = p.id
        GROUP BY 1
      ) pays
    ), '[]'::jsonb)
  );
END;
$$;

CREATE OR REPLACE FUNCTION public.finance_report(_kind text, _from date, _to date)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  PERFORM public.require_finance_portal();
  RETURN jsonb_build_object(
    'kind', _kind,
    'from', _from,
    'to', _to,
    'generated_at', now(),
    'accounts', public.finance_list_accounts(),
    'divisions', public.finance_division_activity(),
    'rows', COALESCE((
      SELECT jsonb_agg(public.finance_transaction_json(t) ORDER BY t.occurred_at)
      FROM public.finance_transactions t
      WHERE (_from IS NULL OR (t.occurred_at AT TIME ZONE 'Africa/Lusaka')::date >= _from)
        AND (_to IS NULL OR (t.occurred_at AT TIME ZONE 'Africa/Lusaka')::date <= _to)
        AND (
          _kind IN ('daily', 'monthly', 'income_expenditure', 'activity')
          OR (_kind = 'balances')
          OR (_kind = 'pending' AND t.status IN ('pending', 'approved', 'reversal_requested'))
          OR (_kind = 'completed' AND t.status = 'confirmed')
          OR (_kind = 'reversed' AND t.status IN ('reversed', 'reversal_requested'))
        )
    ), '[]'::jsonb)
  );
END;
$$;

CREATE OR REPLACE FUNCTION public.finance_audit_log(_limit integer DEFAULT 100)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  PERFORM public.require_finance_portal();
  RETURN COALESCE((
    SELECT jsonb_agg(jsonb_build_object(
      'id', l.id,
      'actor_email', l.actor_email,
      'action', l.action,
      'transaction_reference', l.transaction_reference,
      'previous_status', l.previous_status,
      'new_status', l.new_status,
      'details', l.details,
      'created_at', l.created_at
    ) ORDER BY l.created_at DESC)
    FROM (
      SELECT * FROM public.finance_audit_logs ORDER BY created_at DESC LIMIT GREATEST(COALESCE(_limit, 100), 1)
    ) l
  ), '[]'::jsonb);
END;
$$;

CREATE OR REPLACE FUNCTION public.finance_integration_status()
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  PERFORM public.require_finance_portal();
  RETURN COALESCE((
    SELECT jsonb_agg(jsonb_build_object(
      'id', i.id,
      'provider_name', i.provider_name,
      'integration_kind', i.integration_kind,
      'status', i.status,
      'notes', i.notes,
      'last_tested_at', i.last_tested_at
    ))
    FROM public.finance_bank_integrations i
  ), '[]'::jsonb);
END;
$$;

-- Function grants
DO $$
DECLARE
  fn text;
BEGIN
  FOREACH fn IN ARRAY ARRAY[
    'finance_next_reference()',
    'finance_write_audit(text,text,text,text,text,text,jsonb)',
    'finance_notify(text,text,text,text)',
    'finance_account_balance(uuid)',
    'finance_division_for_payment(uuid)',
    'finance_portal_state()',
    'finance_complete_password_change()',
    'finance_list_accounts()',
    'finance_register_account(text,text,text,text,text,numeric,numeric)',
    'finance_account_activity(uuid)',
    'finance_transaction_json(public.finance_transactions)',
    'finance_list_transactions(text,uuid)',
    'finance_transaction_detail(uuid)',
    'finance_record_event(public.finance_transactions,text,text,text,jsonb)',
    'finance_record_transaction(uuid,timestamptz,text,numeric,text,text,text,text,text)',
    'finance_import_statement(uuid,text,jsonb)',
    'finance_has_bank_evidence(public.finance_transactions)',
    'finance_approve_transaction(uuid)',
    'finance_reject_transaction(uuid,text)',
    'finance_confirm_transaction(uuid,text)',
    'finance_check_account_alerts(uuid)',
    'finance_request_reversal(uuid,text)',
    'finance_authorise_reversal(uuid)',
    'finance_unreconciled_payments()',
    'finance_reconcile_payment(uuid,uuid)',
    'finance_dashboard()',
    'finance_period_summary(date,date)',
    'finance_division_activity()',
    'finance_report(text,date,date)',
    'finance_audit_log(integer)',
    'finance_integration_status()'
  ]
  LOOP
    EXECUTE format('REVOKE ALL ON FUNCTION public.%s FROM PUBLIC, anon', fn);
    EXECUTE format('GRANT EXECUTE ON FUNCTION public.%s TO authenticated, service_role', fn);
  END LOOP;
END $$;

REVOKE ALL ON FUNCTION public.finance_write_audit(text,text,text,text,text,text,jsonb) FROM authenticated;
REVOKE ALL ON FUNCTION public.finance_notify(text,text,text,text) FROM authenticated;
REVOKE ALL ON FUNCTION public.finance_record_event(public.finance_transactions,text,text,text,jsonb) FROM authenticated;
REVOKE ALL ON FUNCTION public.finance_next_reference() FROM authenticated;
REVOKE ALL ON FUNCTION public.finance_check_account_alerts(uuid) FROM authenticated;
REVOKE ALL ON FUNCTION public.finance_has_bank_evidence(public.finance_transactions) FROM authenticated;
REVOKE ALL ON FUNCTION public.finance_transaction_json(public.finance_transactions) FROM authenticated;
REVOKE ALL ON FUNCTION public.finance_account_balance(uuid) FROM authenticated;
REVOKE ALL ON FUNCTION public.finance_division_for_payment(uuid) FROM authenticated;
REVOKE ALL ON FUNCTION public.finance_period_summary(date,date) FROM authenticated;
