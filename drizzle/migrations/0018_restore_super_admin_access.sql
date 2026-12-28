-- Restore the seeded Super Admin account without changing its email or password.
-- Clears temporary sign-in counters when those tables exist.
-- Does not disable row-level security or remove audit records.

DO $$
DECLARE
  admin_id uuid;
BEGIN
  SELECT id INTO admin_id
  FROM auth.users
  WHERE lower(email) = 'zimdav02@gmail.com'
  LIMIT 1;

  IF admin_id IS NULL THEN
    RETURN;
  END IF;

  INSERT INTO public.profiles (id, email, full_name, is_verified, status)
  SELECT
    u.id,
    u.email,
    COALESCE(u.raw_user_meta_data->>'full_name', u.raw_user_meta_data->>'name', 'Super Admin'),
    true,
    'active'
  FROM auth.users u
  WHERE u.id = admin_id
  ON CONFLICT (id) DO UPDATE
  SET
    email = EXCLUDED.email,
    is_verified = true,
    status = 'active';

  INSERT INTO public.user_roles (user_id, role)
  VALUES (admin_id, 'super_admin')
  ON CONFLICT (user_id, role) DO NOTHING;

  IF to_regclass('public.employee_profiles') IS NOT NULL THEN
    INSERT INTO public.employee_profiles (user_id, department, requested_role, employment_status)
    VALUES (admin_id, 'administration', 'super_admin', 'approved')
    ON CONFLICT (user_id) DO UPDATE
    SET
      employment_status = 'approved',
      requested_role = 'super_admin';
  END IF;

  IF to_regclass('public.security_rate_buckets') IS NOT NULL THEN
    DELETE FROM public.security_rate_buckets
    WHERE bucket_key LIKE 'login-email:%'
       OR bucket_key LIKE 'login-ip:%';
  END IF;
END $$;
