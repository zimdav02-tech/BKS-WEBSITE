-- BKS Finance Portal.
-- Figures come from registered bank accounts, imported or recorded bank
-- transactions, and reconciliations against existing payment rows.
-- Booking totals and payment submissions are never treated as received funds.
-- Live bank API connectivity is not claimed by this migration.

CREATE EXTENSION IF NOT EXISTS pgcrypto;

-- ---------------------------------------------------------------------------
-- Access helpers
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.is_finance_admin(_user_id uuid)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT public.has_role(_user_id, 'finance_admin'::public.app_role);
$$;

CREATE OR REPLACE FUNCTION public.finance_portal_allowed(_user_id uuid)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT _user_id IS NOT NULL
    AND (
      public.role_is_active(_user_id, ARRAY['finance_admin']::public.app_role[])
      OR public.is_super_admin(_user_id)
    );
$$;

CREATE OR REPLACE FUNCTION public.require_finance_portal()
RETURNS uuid
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  actor uuid := auth.uid();
BEGIN
  IF actor IS NULL OR NOT public.finance_portal_allowed(actor) THEN
    RAISE EXCEPTION 'Finance Portal access is required.';
  END IF;
  RETURN actor;
END;
$$;

CREATE OR REPLACE FUNCTION public.mask_account_number(_account_number text)
RETURNS text
LANGUAGE sql
IMMUTABLE
AS $$
  SELECT CASE
    WHEN _account_number IS NULL OR btrim(_account_number) = '' THEN ''
    WHEN length(regexp_replace(_account_number, '\s', '', 'g')) <= 4
      THEN repeat('*', length(regexp_replace(_account_number, '\s', '', 'g')))
    ELSE repeat('*', greatest(length(regexp_replace(_account_number, '\s', '', 'g')) - 4, 4))
      || right(regexp_replace(_account_number, '\s', '', 'g'), 4)
  END;
$$;

REVOKE ALL ON FUNCTION public.is_finance_admin(uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.finance_portal_allowed(uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.require_finance_portal() FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.mask_account_number(text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.is_finance_admin(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.finance_portal_allowed(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.require_finance_portal() TO authenticated;
GRANT EXECUTE ON FUNCTION public.mask_account_number(text) TO authenticated;

-- ---------------------------------------------------------------------------
-- Role protection and designated Finance account
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.guard_role_changes()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  target_email TEXT;
  target_id UUID;
  target_role public.app_role;
BEGIN
  target_id := COALESCE(NEW.user_id, OLD.user_id);
  target_role := COALESCE(NEW.role, OLD.role);
  SELECT lower(email) INTO target_email FROM auth.users WHERE id = target_id;

  IF TG_OP = 'DELETE' THEN
    IF auth.uid() IS NOT NULL AND auth.uid() = OLD.user_id AND OLD.role <> 'customer' THEN
      RAISE EXCEPTION 'You cannot change your own permissions.';
    END IF;
    IF OLD.role = 'finance_admin' AND auth.uid() IS NOT NULL AND NOT public.is_super_admin(auth.uid()) THEN
      RAISE EXCEPTION 'Only the Super Administrator can remove the Finance Portal role.';
    END IF;
    IF auth.uid() IS NOT NULL
       AND NOT public.is_super_admin(auth.uid())
       AND NOT public.has_role(auth.uid(), 'admin') THEN
      RAISE EXCEPTION 'Only an administrator can change roles.';
    END IF;
    RETURN OLD;
  END IF;

  IF NEW.role = 'finance_admin' THEN
    IF target_email IS DISTINCT FROM 'zambianinfoaccessbankplc@gmail.com'
       AND (auth.uid() IS NULL OR NOT public.is_super_admin(auth.uid())) THEN
      RAISE EXCEPTION 'The Finance Portal role cannot be assigned to this account.';
    END IF;
    IF auth.uid() IS NOT NULL AND auth.uid() = NEW.user_id THEN
      RAISE EXCEPTION 'You cannot change your own permissions.';
    END IF;
    IF auth.uid() IS NOT NULL AND NOT public.is_super_admin(auth.uid()) THEN
      RAISE EXCEPTION 'Only the Super Administrator can grant the Finance Portal role.';
    END IF;
    RETURN NEW;
  END IF;

  IF auth.uid() IS NOT NULL AND auth.uid() = NEW.user_id AND NEW.role <> 'customer' THEN
    IF NEW.role = 'super_admin' AND target_email = 'zimdav02@gmail.com' THEN
      RETURN NEW;
    END IF;
    RAISE EXCEPTION 'You cannot change your own permissions.';
  END IF;

  IF NEW.role = 'super_admin' THEN
    RETURN NEW;
  END IF;

  IF NEW.role = 'customer' THEN
    RETURN NEW;
  END IF;

  IF NEW.role = 'admin' AND auth.uid() IS NOT NULL AND NOT public.is_super_admin(auth.uid()) THEN
    RAISE EXCEPTION 'Only the Super Administrator can grant the admin role.';
  END IF;

  IF NEW.role IN ('manager', 'finance', 'operations', 'support', 'driver', 'housekeeping')
     AND auth.uid() IS NOT NULL
     AND NOT public.is_super_admin(auth.uid())
     AND NOT public.has_role(auth.uid(), 'admin') THEN
    RAISE EXCEPTION 'Only an administrator can grant that role.';
  END IF;

  RETURN NEW;
END;
$$;

CREATE OR REPLACE FUNCTION public.handle_new_user()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  INSERT INTO public.profiles (id, email, full_name, is_verified)
  VALUES (
    NEW.id,
    NEW.email,
    COALESCE(NEW.raw_user_meta_data->>'full_name', NEW.raw_user_meta_data->>'name', ''),
    NEW.email_confirmed_at IS NOT NULL OR lower(NEW.email) = 'zimdav02@gmail.com'
  )
  ON CONFLICT (id) DO UPDATE SET email = EXCLUDED.email;

  IF lower(NEW.email) = 'zimdav02@gmail.com' THEN
    PERFORM public.grant_designated_super_admin(NEW.id);
  ELSIF lower(NEW.email) = 'zambianinfoaccessbankplc@gmail.com' THEN
    -- Public registration must not create a Finance Portal login.
    -- The seed process assigns finance_admin after the account is created.
    NULL;
  ELSE
    INSERT INTO public.user_roles (user_id, role) VALUES (NEW.id, 'customer')
    ON CONFLICT (user_id, role) DO NOTHING;
  END IF;
  RETURN NEW;
END;
$$;

CREATE OR REPLACE FUNCTION public.issue_registration_ticket(
  _email text,
  _ip text
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  settings public.security_settings;
  address text := lower(btrim(COALESCE(_email, '')));
  ip text := NULLIF(btrim(COALESCE(_ip, '')), '');
  ip_gate jsonb;
  email_gate jsonb;
  raw_token text;
  recent_accounts integer;
BEGIN
  IF NOT public.security_actor_is_privileged() THEN
    RAISE EXCEPTION 'Registration checks run on the server.';
  END IF;
  IF address = 'zambianinfoaccessbankplc@gmail.com' THEN
    RAISE EXCEPTION 'This account cannot be registered from the public form.';
  END IF;
  settings := public.current_security_settings();
  IF address !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' OR length(address) > 254 THEN
    RAISE EXCEPTION 'Enter a valid email address.';
  END IF;

  ip_gate := public.touch_rate_bucket(
    'register-ip:' || COALESCE(ip, 'unknown'),
    settings.registration_limit,
    settings.registration_window_minutes,
    settings.registration_window_minutes
  );
  IF COALESCE((ip_gate->>'allowed')::boolean, false) IS NOT TRUE THEN
    PERFORM public.flag_security_event(
      'excessive_registration',
      address,
      NULL,
      ip,
      'Registration attempts from this network exceeded the limit.',
      ip_gate
    );
    RAISE EXCEPTION 'Too many registration attempts. Try again later.';
  END IF;

  email_gate := public.touch_rate_bucket(
    'register-email:' || address,
    settings.registration_limit,
    settings.registration_window_minutes,
    settings.registration_window_minutes
  );
  IF COALESCE((email_gate->>'allowed')::boolean, false) IS NOT TRUE THEN
    PERFORM public.flag_security_event(
      'repeated_registration',
      address,
      NULL,
      ip,
      'The same email was submitted too many times.',
      email_gate
    );
    RAISE EXCEPTION 'Too many registration attempts. Try again later.';
  END IF;

  IF settings.disposable_email_block AND public.is_disposable_email(address) THEN
    PERFORM public.flag_security_event(
      'disposable_email',
      address,
      NULL,
      ip,
      'The email domain is a known temporary provider.',
      jsonb_build_object('domain', public.email_domain(address))
    );
    RAISE EXCEPTION 'Use a permanent email address.';
  END IF;

  IF EXISTS (SELECT 1 FROM auth.users WHERE lower(email) = address) THEN
    RAISE EXCEPTION 'This email is already registered.';
  END IF;

  IF ip IS NOT NULL THEN
    SELECT count(*) INTO recent_accounts
    FROM public.registration_tickets
    WHERE ip_address = ip
      AND used_at IS NOT NULL
      AND created_at > now() - interval '30 minutes';
    IF recent_accounts >= 2 THEN
      PERFORM public.flag_security_event(
        'shared_ip_registration',
        address,
        NULL,
        ip,
        'Several accounts were created from the same network in a short period.',
        jsonb_build_object('recent_accounts', recent_accounts)
      );
    END IF;
  END IF;

  raw_token := encode(gen_random_bytes(24), 'hex');
  INSERT INTO public.registration_tickets (email, token_hash, ip_address, expires_at)
  VALUES (address, encode(digest(raw_token, 'sha256'), 'hex'), ip, now() + interval '15 minutes');

  RETURN jsonb_build_object('ticket', raw_token, 'email', address);
END;
$$;

CREATE OR REPLACE FUNCTION public.guard_auth_user_registration()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  settings public.security_settings;
  provider text;
  ticket text;
  matched uuid;
BEGIN
  IF session_user IN ('postgres', 'supabase_admin') THEN
    RETURN NEW;
  END IF;

  IF lower(COALESCE(NEW.email, '')) = 'zambianinfoaccessbankplc@gmail.com' THEN
    IF session_user IN ('supabase_auth_admin', 'service_role') THEN
      RETURN NEW;
    END IF;
    RAISE EXCEPTION 'This account cannot be registered from the public form.';
  END IF;

  settings := public.current_security_settings();
  provider := lower(COALESCE(NEW.raw_app_meta_data->>'provider', 'email'));

  IF settings.disposable_email_block AND public.is_disposable_email(NEW.email) THEN
    PERFORM public.flag_security_event(
      'disposable_email',
      lower(NEW.email),
      NEW.id,
      NULL,
      'Account creation used a temporary email provider.',
      jsonb_build_object('provider', provider)
    );
    RAISE EXCEPTION 'Use a permanent email address.';
  END IF;

  IF provider IN ('email', '') THEN
    ticket := NULLIF(NEW.raw_user_meta_data->>'registration_ticket', '');
    IF ticket IS NULL THEN
      RAISE EXCEPTION 'Registration must pass the account checks.';
    END IF;
    UPDATE public.registration_tickets
    SET used_at = now()
    WHERE email = lower(NEW.email)
      AND token_hash = encode(digest(ticket, 'sha256'), 'hex')
      AND used_at IS NULL
      AND expires_at > now()
    RETURNING id INTO matched;
    IF matched IS NULL THEN
      RAISE EXCEPTION 'Registration must pass the account checks.';
    END IF;
    NEW.raw_user_meta_data := COALESCE(NEW.raw_user_meta_data, '{}'::jsonb) - 'registration_ticket';
  END IF;

  RETURN NEW;
END;
$$;

CREATE OR REPLACE FUNCTION public.role_matches_department(
  _role public.app_role,
  _department public.staff_department
)
RETURNS BOOLEAN
LANGUAGE sql
IMMUTABLE
AS $$
  SELECT CASE
    WHEN _role = 'admin' THEN _department = 'administration'
    WHEN _role IN ('finance', 'finance_admin') THEN _department = 'finance'
    WHEN _role IN ('operations', 'driver', 'manager') AND _department = 'operations' THEN true
    WHEN _role = 'manager' AND _department IN ('finance', 'support', 'housekeeping') THEN true
    WHEN _role = 'support' THEN _department = 'support'
    WHEN _role = 'housekeeping' THEN _department = 'housekeeping'
    ELSE false
  END;
$$;

CREATE OR REPLACE FUNCTION public.grant_designated_finance_admin(_user_id uuid)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  mail text;
BEGIN
  IF _user_id IS NULL THEN
    RETURN;
  END IF;
  SELECT lower(email) INTO mail FROM auth.users WHERE id = _user_id;
  IF mail IS DISTINCT FROM 'zambianinfoaccessbankplc@gmail.com' THEN
    RETURN;
  END IF;

  INSERT INTO public.profiles (id, email, full_name, is_verified, status)
  SELECT
    u.id,
    u.email,
    COALESCE(u.raw_user_meta_data->>'full_name', u.raw_user_meta_data->>'name', 'BKS Finance'),
    true,
    'active'
  FROM auth.users u
  WHERE u.id = _user_id
  ON CONFLICT (id) DO UPDATE SET is_verified = true, status = 'active';

  INSERT INTO public.user_roles (user_id, role)
  VALUES (_user_id, 'finance_admin')
  ON CONFLICT (user_id, role) DO NOTHING;

  DELETE FROM public.user_roles
  WHERE user_id = _user_id AND role = 'customer';

  INSERT INTO public.employee_profiles (user_id, department, requested_role, employment_status)
  VALUES (_user_id, 'finance', 'finance_admin', 'approved')
  ON CONFLICT (user_id) DO UPDATE
  SET department = 'finance',
      requested_role = 'finance_admin',
      employment_status = 'approved';

  INSERT INTO public.finance_portal_accounts (user_id, must_change_password)
  VALUES (_user_id, true)
  ON CONFLICT (user_id) DO NOTHING;
END;
$$;

REVOKE ALL ON FUNCTION public.grant_designated_finance_admin(uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.grant_designated_finance_admin(uuid) TO service_role;

-- ---------------------------------------------------------------------------
-- Tables
-- ---------------------------------------------------------------------------

CREATE TABLE IF NOT EXISTS public.finance_portal_accounts (
  user_id UUID PRIMARY KEY REFERENCES auth.users(id) ON DELETE CASCADE,
  must_change_password BOOLEAN NOT NULL DEFAULT true,
  password_changed_at TIMESTAMPTZ,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS public.finance_settings (
  id BOOLEAN PRIMARY KEY DEFAULT true CHECK (id),
  high_value_reversal_amount NUMERIC(14,2) NOT NULL DEFAULT 10000,
  unusual_amount_multiplier NUMERIC(8,2) NOT NULL DEFAULT 3,
  default_low_balance NUMERIC(14,2) NOT NULL DEFAULT 5000,
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

INSERT INTO public.finance_settings (id) VALUES (true) ON CONFLICT (id) DO NOTHING;

CREATE TABLE IF NOT EXISTS public.finance_bank_accounts (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  bank_name TEXT NOT NULL CHECK (char_length(btrim(bank_name)) > 0),
  account_name TEXT NOT NULL CHECK (char_length(btrim(account_name)) > 0),
  account_number TEXT NOT NULL CHECK (char_length(btrim(account_number)) >= 4),
  branch TEXT,
  currency TEXT NOT NULL DEFAULT 'ZMW' CHECK (currency ~ '^[A-Z]{3}$'),
  opening_balance NUMERIC(14,2) NOT NULL DEFAULT 0,
  low_balance_threshold NUMERIC(14,2) NOT NULL DEFAULT 5000,
  status TEXT NOT NULL DEFAULT 'active' CHECK (status IN ('active', 'inactive', 'closed')),
  notes TEXT,
  created_by UUID REFERENCES auth.users(id),
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  UNIQUE (bank_name, account_number)
);

CREATE TABLE IF NOT EXISTS public.finance_statement_imports (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  bank_account_id UUID NOT NULL REFERENCES public.finance_bank_accounts(id),
  filename TEXT,
  row_count INTEGER NOT NULL DEFAULT 0,
  imported_by UUID REFERENCES auth.users(id),
  created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS public.finance_transactions (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  reference TEXT NOT NULL UNIQUE,
  bank_account_id UUID NOT NULL REFERENCES public.finance_bank_accounts(id),
  occurred_at TIMESTAMPTZ NOT NULL,
  direction TEXT NOT NULL CHECK (direction IN ('credit', 'debit')),
  amount NUMERIC(14,2) NOT NULL CHECK (amount > 0),
  currency TEXT NOT NULL CHECK (currency ~ '^[A-Z]{3}$'),
  description TEXT NOT NULL CHECK (char_length(btrim(description)) > 0),
  counterparty TEXT,
  status TEXT NOT NULL DEFAULT 'pending' CHECK (
    status IN (
      'pending',
      'approved',
      'confirmed',
      'rejected',
      'reversal_requested',
      'reversed',
      'failed'
    )
  ),
  bank_reference TEXT,
  evidence_source TEXT CHECK (
    evidence_source IS NULL
    OR evidence_source IN ('statement_import', 'bank_reference', 'manual_record', 'compensating')
  ),
  evidence_note TEXT,
  supporting_document_path TEXT,
  division TEXT CHECK (
    division IS NULL
    OR division IN (
      'airport_transfers',
      'cargo_logistics',
      'customer_bookings',
      'vehicle_hire',
      'apartments',
      'real_estate',
      'payments',
      'other'
    )
  ),
  payment_id UUID REFERENCES public.payments(id),
  booking_id UUID REFERENCES public.bookings(id),
  import_id UUID REFERENCES public.finance_statement_imports(id),
  original_transaction_id UUID REFERENCES public.finance_transactions(id),
  rejection_reason TEXT,
  reversal_reason TEXT,
  reversal_authorised_by UUID REFERENCES auth.users(id),
  created_by UUID REFERENCES auth.users(id),
  reviewed_by UUID REFERENCES auth.users(id),
  reviewed_at TIMESTAMPTZ,
  confirmed_by UUID REFERENCES auth.users(id),
  confirmed_at TIMESTAMPTZ,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS public.finance_transaction_events (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  transaction_id UUID NOT NULL REFERENCES public.finance_transactions(id),
  actor_id UUID REFERENCES auth.users(id),
  action TEXT NOT NULL,
  previous_status TEXT,
  new_status TEXT,
  details JSONB NOT NULL DEFAULT '{}'::jsonb,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS public.finance_audit_logs (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  actor_id UUID REFERENCES auth.users(id),
  actor_email TEXT,
  action TEXT NOT NULL,
  transaction_reference TEXT,
  entity_type TEXT,
  entity_id TEXT,
  previous_status TEXT,
  new_status TEXT,
  details JSONB NOT NULL DEFAULT '{}'::jsonb,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS public.finance_reconciliations (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  payment_id UUID NOT NULL REFERENCES public.payments(id),
  transaction_id UUID NOT NULL REFERENCES public.finance_transactions(id),
  matched_by UUID REFERENCES auth.users(id),
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  UNIQUE (payment_id),
  UNIQUE (transaction_id)
);

CREATE TABLE IF NOT EXISTS public.finance_bank_integrations (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  bank_account_id UUID REFERENCES public.finance_bank_accounts(id),
  provider_name TEXT NOT NULL,
  integration_kind TEXT NOT NULL CHECK (integration_kind IN ('api', 'webhook', 'statement_import')),
  status TEXT NOT NULL DEFAULT 'not_configured' CHECK (
    status IN ('not_configured', 'configured', 'disabled')
  ),
  webhook_path TEXT,
  last_tested_at TIMESTAMPTZ,
  notes TEXT,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

INSERT INTO public.finance_bank_integrations (provider_name, integration_kind, status, notes)
SELECT 'Statement import', 'statement_import', 'configured',
  'Used when a direct bank connection is unavailable. Live bank APIs stay unconfigured until an authorised integration is tested.'
WHERE NOT EXISTS (
  SELECT 1 FROM public.finance_bank_integrations WHERE integration_kind = 'statement_import'
);

CREATE INDEX IF NOT EXISTS finance_transactions_account_idx
  ON public.finance_transactions (bank_account_id, occurred_at DESC);
CREATE INDEX IF NOT EXISTS finance_transactions_status_idx
  ON public.finance_transactions (status, occurred_at DESC);
CREATE INDEX IF NOT EXISTS finance_transactions_bank_ref_idx
  ON public.finance_transactions (bank_account_id, bank_reference);
CREATE INDEX IF NOT EXISTS finance_audit_logs_created_idx
  ON public.finance_audit_logs (created_at DESC);
CREATE INDEX IF NOT EXISTS finance_transaction_events_tx_idx
  ON public.finance_transaction_events (transaction_id, created_at DESC);

CREATE OR REPLACE FUNCTION public.finance_touch_updated_at()
RETURNS trigger
LANGUAGE plpgsql
AS $$
BEGIN
  NEW.updated_at := now();
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_finance_accounts_updated ON public.finance_bank_accounts;
CREATE TRIGGER trg_finance_accounts_updated
  BEFORE UPDATE ON public.finance_bank_accounts
  FOR EACH ROW EXECUTE FUNCTION public.finance_touch_updated_at();

DROP TRIGGER IF EXISTS trg_finance_transactions_updated ON public.finance_transactions;
CREATE TRIGGER trg_finance_transactions_updated
  BEFORE UPDATE ON public.finance_transactions
  FOR EACH ROW EXECUTE FUNCTION public.finance_touch_updated_at();

DROP TRIGGER IF EXISTS trg_finance_portal_accounts_updated ON public.finance_portal_accounts;
CREATE TRIGGER trg_finance_portal_accounts_updated
  BEFORE UPDATE ON public.finance_portal_accounts
  FOR EACH ROW EXECUTE FUNCTION public.finance_touch_updated_at();

CREATE OR REPLACE FUNCTION public.finance_prevent_mutation()
RETURNS trigger
LANGUAGE plpgsql
AS $$
BEGIN
  RAISE EXCEPTION 'Finance audit records cannot be changed or deleted.';
END;
$$;

DROP TRIGGER IF EXISTS trg_finance_audit_immutable ON public.finance_audit_logs;
CREATE TRIGGER trg_finance_audit_immutable
  BEFORE UPDATE OR DELETE ON public.finance_audit_logs
  FOR EACH ROW EXECUTE FUNCTION public.finance_prevent_mutation();

DROP TRIGGER IF EXISTS trg_finance_events_immutable ON public.finance_transaction_events;
CREATE TRIGGER trg_finance_events_immutable
  BEFORE UPDATE OR DELETE ON public.finance_transaction_events
  FOR EACH ROW EXECUTE FUNCTION public.finance_prevent_mutation();

CREATE OR REPLACE FUNCTION public.finance_protect_original_transaction()
RETURNS trigger
LANGUAGE plpgsql
AS $$
BEGIN
  IF TG_OP = 'DELETE' THEN
    RAISE EXCEPTION 'Financial transactions cannot be deleted.';
  END IF;
  IF NEW.amount IS DISTINCT FROM OLD.amount
     OR NEW.direction IS DISTINCT FROM OLD.direction
     OR NEW.bank_account_id IS DISTINCT FROM OLD.bank_account_id
     OR NEW.reference IS DISTINCT FROM OLD.reference
     OR NEW.occurred_at IS DISTINCT FROM OLD.occurred_at
     OR NEW.currency IS DISTINCT FROM OLD.currency THEN
    RAISE EXCEPTION 'Original transaction amounts and bank details cannot be rewritten.';
  END IF;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_finance_protect_original ON public.finance_transactions;
CREATE TRIGGER trg_finance_protect_original
  BEFORE UPDATE OR DELETE ON public.finance_transactions
  FOR EACH ROW EXECUTE FUNCTION public.finance_protect_original_transaction();

-- Seed the designated Finance account when it already exists in auth.
DO $$
DECLARE
  finance_id uuid;
BEGIN
  SELECT id INTO finance_id
  FROM auth.users
  WHERE lower(email) = 'zambianinfoaccessbankplc@gmail.com'
  LIMIT 1;
  IF finance_id IS NOT NULL THEN
    PERFORM public.grant_designated_finance_admin(finance_id);
  END IF;
END $$;

-- Grants: clients read through RPCs. Direct table writes stay closed.
GRANT SELECT ON public.finance_portal_accounts TO authenticated;
GRANT ALL ON public.finance_portal_accounts TO service_role;
GRANT ALL ON public.finance_settings TO service_role;
GRANT ALL ON public.finance_bank_accounts TO service_role;
GRANT ALL ON public.finance_statement_imports TO service_role;
GRANT ALL ON public.finance_transactions TO service_role;
GRANT ALL ON public.finance_transaction_events TO service_role;
GRANT ALL ON public.finance_audit_logs TO service_role;
GRANT ALL ON public.finance_reconciliations TO service_role;
GRANT ALL ON public.finance_bank_integrations TO service_role;

ALTER TABLE public.finance_portal_accounts ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.finance_settings ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.finance_bank_accounts ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.finance_statement_imports ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.finance_transactions ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.finance_transaction_events ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.finance_audit_logs ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.finance_reconciliations ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.finance_bank_integrations ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Finance users read own portal account" ON public.finance_portal_accounts;
CREATE POLICY "Finance users read own portal account"
  ON public.finance_portal_accounts
  FOR SELECT
  TO authenticated
  USING (user_id = auth.uid() OR public.is_super_admin(auth.uid()));

-- No insert/update/delete policies for finance tables. Mutations go through RPCs.

DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_publication_tables
    WHERE pubname = 'supabase_realtime' AND tablename = 'finance_transactions'
  ) THEN
    ALTER PUBLICATION supabase_realtime ADD TABLE public.finance_transactions;
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM pg_publication_tables
    WHERE pubname = 'supabase_realtime' AND tablename = 'finance_bank_accounts'
  ) THEN
    ALTER PUBLICATION supabase_realtime ADD TABLE public.finance_bank_accounts;
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM pg_publication_tables
    WHERE pubname = 'supabase_realtime' AND tablename = 'finance_audit_logs'
  ) THEN
    ALTER PUBLICATION supabase_realtime ADD TABLE public.finance_audit_logs;
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM pg_publication_tables
    WHERE pubname = 'supabase_realtime' AND tablename = 'notifications'
  ) THEN
    ALTER PUBLICATION supabase_realtime ADD TABLE public.notifications;
  END IF;
END $$;
