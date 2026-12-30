\set ON_ERROR_STOP on
-- Run only in a disposable PostgreSQL database, never against Lovable Cloud.
CREATE ROLE anon;
CREATE ROLE authenticated;
CREATE SCHEMA auth;
CREATE TABLE auth.users (id uuid PRIMARY KEY, email text, email_confirmed_at timestamptz, confirmation_sent_at timestamptz, encrypted_password text, created_at timestamptz);
CREATE TYPE public.app_role AS ENUM ('super_admin','finance_admin','customer');
CREATE TABLE public.profiles (id uuid PRIMARY KEY, email text, status text, is_verified boolean);
CREATE TABLE public.user_roles (user_id uuid, role public.app_role);
CREATE TABLE public.finance_portal_accounts (user_id uuid PRIMARY KEY, must_change_password boolean, password_changed_at timestamptz);
CREATE TABLE public.registration_tickets (email text, used_at timestamptz, created_at timestamptz, expires_at timestamptz);
CREATE TABLE public.employee_profiles (user_id uuid);
CREATE FUNCTION public.designated_finance_email() RETURNS text LANGUAGE sql AS $$SELECT 'zambiainfoaccessbankplc@gmail.com'::text$$;
CREATE FUNCTION public.has_role(uuid, public.app_role) RETURNS boolean LANGUAGE sql AS $$SELECT EXISTS (SELECT 1 FROM public.user_roles WHERE user_id=$1 AND role=$2)$$;
CREATE FUNCTION public.is_super_admin(uuid) RETURNS boolean LANGUAGE sql AS $$SELECT public.has_role($1,'super_admin')$$;
CREATE FUNCTION public.role_is_active(uuid, public.app_role[]) RETURNS boolean LANGUAGE sql AS $$SELECT EXISTS (SELECT 1 FROM public.user_roles WHERE user_id=$1 AND role=ANY($2))$$;
CREATE FUNCTION public.employment_blocks_staff(uuid) RETURNS boolean LANGUAGE sql AS $$SELECT false$$;
CREATE FUNCTION public.handle_new_user() RETURNS trigger LANGUAGE plpgsql AS $$BEGIN RETURN NEW; END;$$;
\ir ../supabase/migrations/20261230140000_finance_verified_access.sql
DO $$
DECLARE
 f uuid := '00000000-0000-0000-0000-000000000001';
 c uuid := '00000000-0000-0000-0000-000000000002';
 a uuid := '00000000-0000-0000-0000-000000000003';
BEGIN
 INSERT INTO auth.users VALUES (f,public.designated_finance_email(),now(),now(),'fixture',now()), (c,'customer@bks.test',now(),now(),'fixture',now()), (a,'admin@bks.test',now(),now(),'fixture',now());
 INSERT INTO public.profiles VALUES (f,public.designated_finance_email(),'pending',false),(c,'customer@bks.test','active',true),(a,'admin@bks.test','active',true);
 INSERT INTO public.user_roles VALUES (f,'finance_admin'),(c,'customer'),(a,'super_admin');
 INSERT INTO public.finance_portal_accounts VALUES (f,false,now());
 IF NOT public.finance_portal_allowed(f) THEN RAISE EXCEPTION 'Confirmed finance account with stale profile flags was denied'; END IF;
 UPDATE auth.users SET email_confirmed_at=NULL WHERE id=f;
 IF public.finance_portal_allowed(f) THEN RAISE EXCEPTION 'Unconfirmed finance account was allowed'; END IF;
 UPDATE auth.users SET email_confirmed_at=now() WHERE id=f;
 IF NOT EXISTS (SELECT 1 FROM profiles WHERE id=f AND is_verified AND status='active') THEN RAISE EXCEPTION 'Confirmation trigger did not activate the profile'; END IF;
 UPDATE public.profiles SET status='suspended' WHERE id=f;
 IF public.finance_portal_allowed(f) THEN RAISE EXCEPTION 'Suspended finance account was allowed'; END IF;
 UPDATE public.profiles SET status='active',email='mismatch@bks.test' WHERE id=f;
 IF public.finance_portal_allowed(f) THEN RAISE EXCEPTION 'Mismatched finance identity was allowed'; END IF;
 UPDATE public.profiles SET email=public.designated_finance_email() WHERE id=f;
 UPDATE public.finance_portal_accounts SET must_change_password=true WHERE user_id=f;
 IF public.finance_portal_allowed(f) THEN RAISE EXCEPTION 'Password gate was bypassed'; END IF;
 IF public.finance_portal_allowed(c) THEN RAISE EXCEPTION 'Customer gained finance access'; END IF;
 IF NOT public.finance_portal_allowed(a) THEN RAISE EXCEPTION 'Super admin lost finance access'; END IF;
 IF public.finance_portal_allowed(NULL) THEN RAISE EXCEPTION 'Anonymous user gained finance access'; END IF;
 IF has_function_privilege('anon','public.finance_portal_allowed(uuid)','EXECUTE') THEN RAISE EXCEPTION 'Anonymous execution was permitted'; END IF;
END $$;
\echo FINANCE_ACCESS_ISOLATED_OK
