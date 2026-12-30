\set ON_ERROR_STOP on

-- Simulate an installation that already ran the 0036 Admin seed script.
-- Supabase signup cannot replace that user's generated password.
BEGIN;
INSERT INTO auth.users (id, email, encrypted_password)
SELECT id, email, 'generated-hash' FROM public.profiles WHERE email = public.designated_finance_email();

\ir ../drizzle/migrations/0037_finance_standard_signup.sql

DO $$
DECLARE
  finance_id uuid;
BEGIN
  SELECT id INTO STRICT finance_id FROM auth.users WHERE email = public.designated_finance_email();
  BEGIN
    PERFORM public.issue_registration_ticket(public.designated_finance_email(), '192.0.2.55');
    RAISE EXCEPTION 'An Admin-created Auth account could register again.';
  EXCEPTION WHEN others THEN
    IF SQLERRM NOT LIKE '%already registered%' THEN RAISE; END IF;
  END;
  UPDATE auth.users SET email_confirmed_at = now() WHERE id = finance_id;
  IF public.finance_portal_allowed(finance_id) THEN
    RAISE EXCEPTION 'Confirmation activated the generated placeholder password.';
  END IF;
  UPDATE auth.users SET encrypted_password = 'normal-recovery-hash' WHERE id = finance_id;
  IF NOT public.finance_portal_allowed(finance_id) THEN
    RAISE EXCEPTION 'The pre-existing user could not use normal verified password recovery.';
  END IF;
END $$;
ROLLBACK;
