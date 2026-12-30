# Provision the designated Finance account

1. Apply Cloud migrations through `0037_finance_standard_signup` using the project's migration tool. Do not replay the historical Supabase sources on Cloud. Migration 0035 already reserved the profile and `finance_admin` role. **Do not pre-create an Auth user.**
2. Enable Supabase Auth email confirmation and allow `https://bks-website.lovable.app/auth` as a redirect. For another environment, set the server's `BKS_SITE_URL` to its trusted origin and allow its `/auth` redirect. Finance activation requires email verification even if automatic confirmation is configured.
3. At `/auth`, choose **Register**, enter `zambiainfoaccessbankplc@gmail.com`, enter and confirm the password, then select **Create account**. Standard Supabase signup creates the Auth ID; the database links the reserved profile and role in the same transaction. The mailbox owner confirms the normal signup email. Check that subsequent password sign-in opens `/finance`.

If Auth already contains the email, registration cannot replace that password. Use **Resend verification email** for a pending signup, **Sign in** for a verified user, or the existing **Forgot password** flow for a user previously created by the 0036 admin script with no known password. Do not delete the Auth user or create another profile. A suspended account remains suspended.
