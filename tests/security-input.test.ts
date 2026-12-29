import assert from "node:assert/strict";
import test from "node:test";
import {
  captchaVerificationRequired,
  emailLooksValid,
  passwordLooksValid,
  sanitizeEmail,
  sanitizeName,
} from "../src/lib/security-input.ts";
import { canManageCustomerAccounts, navItemVisible } from "../src/lib/access.ts";

test("registration input is normalised", () => {
  assert.equal(sanitizeEmail("  Person@Example.COM "), "person@example.com");
  assert.equal(sanitizeName("  Ada   Lovelace\n"), "Ada Lovelace");
  assert.equal(emailLooksValid("person@example.com"), true);
  assert.equal(emailLooksValid("not-an-email"), false);
  assert.equal(passwordLooksValid("short"), false);
  assert.equal(passwordLooksValid("longenough"), true);
});

test("CAPTCHA is enforced only when the provider is configured", () => {
  assert.equal(captchaVerificationRequired(true, false), false);
  assert.equal(captchaVerificationRequired(true, true), true);
  assert.equal(captchaVerificationRequired(false, true), false);
  assert.equal(captchaVerificationRequired(false, false), false);
});

test("only the super admin can open security settings", () => {
  assert.equal(navItemVisible("/admin/settings", ["super_admin"]), true);
  assert.equal(navItemVisible("/admin/settings", ["manager"]), false);
  assert.equal(navItemVisible("/admin/security", ["admin"]), true);
  assert.equal(navItemVisible("/admin/security", ["manager"]), false);
  assert.equal(canManageCustomerAccounts(["manager"]), false);
});
