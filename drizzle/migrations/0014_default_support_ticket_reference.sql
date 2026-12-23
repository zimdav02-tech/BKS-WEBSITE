ALTER TABLE public.conversations
  ALTER COLUMN reference SET DEFAULT ('BKS-SUP-' || lpad(nextval('public.support_ref_seq')::text, 6, '0'));