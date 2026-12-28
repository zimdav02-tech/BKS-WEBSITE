#!/usr/bin/env node
/**
 * Server-side seed for the designated Finance Portal account.
 * The password is read from FINANCE_ADMIN_INITIAL_PASSWORD and is never stored in git.
 */
import { createClient } from "@supabase/supabase-js";

const email = "zambianinfoaccessbankplc@gmail.com";
const url = process.env.SUPABASE_URL;
const serviceKey = process.env.SUPABASE_SERVICE_ROLE_KEY;
const password = process.env.FINANCE_ADMIN_INITIAL_PASSWORD;

if (!url || !serviceKey) {
  console.error("SUPABASE_URL and SUPABASE_SERVICE_ROLE_KEY are required.");
  process.exit(1);
}
if (!password || password.length < 8) {
  console.error("Set FINANCE_ADMIN_INITIAL_PASSWORD to the supplied initial password.");
  process.exit(1);
}

const admin = createClient(url, serviceKey, {
  auth: { persistSession: false, autoRefreshToken: false },
});

const listed = await admin.auth.admin.listUsers({ page: 1, perPage: 200 });
if (listed.error) {
  console.error(listed.error.message);
  process.exit(1);
}

let user = listed.data.users.find((item) => item.email?.toLowerCase() === email);
if (!user) {
  const created = await admin.auth.admin.createUser({
    email,
    password,
    email_confirm: true,
    user_metadata: { full_name: "BKS Finance" },
  });
  if (created.error || !created.data.user) {
    console.error(created.error?.message ?? "Could not create the Finance account.");
    process.exit(1);
  }
  user = created.data.user;
} else {
  const updated = await admin.auth.admin.updateUserById(user.id, {
    password,
    email_confirm: true,
  });
  if (updated.error) {
    console.error(updated.error.message);
    process.exit(1);
  }
}

const granted = await admin.rpc("grant_designated_finance_admin", { _user_id: user.id });
if (granted.error) {
  console.error(granted.error.message);
  process.exit(1);
}

console.log("Finance Portal account is ready. The first sign-in must change the password.");
