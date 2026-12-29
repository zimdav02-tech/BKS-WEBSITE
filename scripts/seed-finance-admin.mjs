#!/usr/bin/env node
/**
 * Server-side seed for the designated Finance Portal profile.
 * The Finance user creates the password later from the public Register form.
 * This script never stores a password in git.
 */
import { createClient } from "@supabase/supabase-js";

const email = "zambiainfoaccessbankplc@gmail.com";
const url = process.env.SUPABASE_URL;
const serviceKey = process.env.SUPABASE_SERVICE_ROLE_KEY;

if (!url || !serviceKey) {
  console.error("SUPABASE_URL and SUPABASE_SERVICE_ROLE_KEY are required.");
  process.exit(1);
}

const admin = createClient(url, serviceKey, {
  auth: { persistSession: false, autoRefreshToken: false },
});

const seeded = await admin.rpc("seed_designated_finance_profile");
if (seeded.error || !seeded.data) {
  console.error(seeded.error?.message ?? "Could not seed the Finance profile.");
  process.exit(1);
}

console.log(
  "Finance profile is ready. The Finance user can create a password from Register, then verify the email.",
);
