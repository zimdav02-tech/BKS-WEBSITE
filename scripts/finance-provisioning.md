# Provision the designated Finance account

1. Apply Cloud migrations through `0036_administrative_finance_seed` with the project's migration tool. Do not replay the historical Supabase sources on Cloud. Migration 0035 reserved the profile UUID and `finance_admin` role; 0036 keeps them and removes the old claim RPCs.
2. Enable Supabase Auth email delivery and allow the exact recovery redirect `https://bks-website.lovable.app/reset-password?setup=finance`. For another environment, set the server's `BKS_SITE_URL` to its trusted site origin and allow the corresponding redirect there.
3. From the repository root on a trusted server with `SUPABASE_URL` and `SUPABASE_SERVICE_ROLE_KEY` configured for that environment, run `node scripts/seed-finance-admin.mjs`. Never use a client-side environment variable for the service key. The script creates a missing Auth user with the reserved UUID, without supplying a password or confirming the email. Rerunning preserves credentials. If IDs disagree, stop and reconcile the records rather than creating another user.
4. On `/auth`, choose **Register**, enter `zambiainfoaccessbankplc@gmail.com` and request the setup link. The mailbox owner follows the Supabase recovery link and creates a password. Confirm that the user reaches `/finance` both after setup and after signing out and signing in again.

For an already activated account, use **Sign in** or **Forgot password**. Neither registration nor login should reactivate a suspended account. Super Admin retains its existing oversight access.
