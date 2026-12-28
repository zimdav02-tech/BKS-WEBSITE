-- Add the dedicated Finance Portal role. The new value is committed here
-- before later migrations use it in policies and grants.

ALTER TYPE public.app_role ADD VALUE IF NOT EXISTS 'finance_admin';
