\set ON_ERROR_STOP on

-- Recreate the live mistake: the confirmed Finance email was registered as a
-- customer because the designated address still used the earlier spelling.
INSERT INTO auth.users (email, raw_user_meta_data, email_confirmed_at)
VALUES
  ('zambiainfoaccessbankplc@gmail.com', '{"full_name":"BKS Finance"}', now()),
  ('zambianinfoaccessbankplc@gmail.com', '{"full_name":"Earlier spelling"}', now()),
  ('finance.other@example.com', '{"full_name":"Other Customer"}', now());

UPDATE auth.users SET encrypted_password = 'existing-fixture-hash'
WHERE email = 'zambiainfoaccessbankplc@gmail.com';

DO $$
DECLARE
  finance_id uuid;
  previous_id uuid;
  other_id uuid;
BEGIN
  SELECT id INTO finance_id FROM auth.users WHERE email = 'zambiainfoaccessbankplc@gmail.com';
  SELECT id INTO previous_id FROM auth.users WHERE email = 'zambianinfoaccessbankplc@gmail.com';
  SELECT id INTO other_id FROM auth.users WHERE email = 'finance.other@example.com';

  IF NOT public.has_role(finance_id, 'customer') THEN
    RAISE EXCEPTION 'Before the email correction, the registered Finance address should still be a customer.';
  END IF;
  IF public.has_role(finance_id, 'finance_admin') THEN
    RAISE EXCEPTION 'The registered Finance address must not already have finance_admin.';
  END IF;
  IF public.has_role(previous_id, 'finance_admin') THEN
    RAISE EXCEPTION 'The earlier spelling should not receive finance_admin.';
  END IF;
  IF NOT public.has_role(other_id, 'customer') THEN
    RAISE EXCEPTION 'Ordinary customers must keep the customer role.';
  END IF;
END $$;
