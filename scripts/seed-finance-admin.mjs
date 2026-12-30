#!/usr/bin/env node
/**
 * Run on a trusted server after the administrative seed migration. Use the
 * reserved profile ID; never rotate an existing password or confirm an email.
 */
import { createClient } from "@supabase/supabase-js";

const url = process.env.SUPABASE_URL;
const serviceKey = process.env.SUPABASE_SERVICE_ROLE_KEY;

if (!url || !serviceKey) {
  console.error("SUPABASE_URL and SUPABASE_SERVICE_ROLE_KEY are required.");
  process.exit(1);
}

const admin = createClient(url, serviceKey, {
  auth: { persistSession: false, autoRefreshToken: false },
});

const { data: email, error: addressError } = await admin.rpc("designated_finance_email");
if (addressError || email !== "zambiainfoaccessbankplc@gmail.com") {
  throw new Error("Apply the BKS Finance migrations before provisioning.");
}

const { data: profile, error } = await admin
  .from("profiles")
  .select("id, full_name, status")
  .ilike("email", email)
  .single();
if (error || !profile || !["active", "pending"].includes(profile.status)) {
  throw new Error("Expected one available Finance profile. No account was changed.");
}

const existing = await admin.auth.admin.getUserById(profile.id);
if (existing.error && existing.error.status !== 404) throw existing.error;
let user = existing.data.user;
if (!user) {
  if (profile.status !== "pending") throw new Error("Active profile has no matching Auth user.");
  const created = await admin.auth.admin.createUser({
    id: profile.id,
    email,
    email_confirm: false,
    user_metadata: { full_name: profile.full_name || "BKS Finance" },
  });
  if (created.error) throw created.error;
  user = created.data.user;
}
if (user?.id !== profile.id || user.email?.toLowerCase() !== email) {
  throw new Error("Finance Auth identity does not match the reserved profile.");
}

// The same private grant used by handle_new_user also repairs an existing seed.
const grant = await admin.rpc("grant_designated_finance_admin", { _user_id: user.id });
if (grant.error) throw grant.error;
console.log("Finance Auth user, profile and role are linked. Existing credentials were preserved.");
