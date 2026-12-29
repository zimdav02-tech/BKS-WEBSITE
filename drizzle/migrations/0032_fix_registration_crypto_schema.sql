ALTER FUNCTION public.issue_registration_ticket(text, text) SET search_path = public, extensions;
ALTER FUNCTION public.guard_auth_user_registration() SET search_path = public, extensions;
NOTIFY pgrst, 'reload schema';