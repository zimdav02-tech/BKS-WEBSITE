import assert from "node:assert/strict";
import test from "node:test";
import {
  canAccessConsole,
  canManageBookings,
  canVerifyPayments,
  employmentBlocksStaff,
  navItemVisible,
} from "../src/lib/access.ts";
import { portalNav } from "../src/components/portal/nav.ts";

test("pending and suspended staff cannot open the console", () => {
  assert.equal(canAccessConsole(["finance", "customer"], "pending"), false);
  assert.equal(canAccessConsole(["operations"], "suspended"), false);
  assert.equal(canAccessConsole(["operations", "customer"], "approved"), true);
  assert.equal(canAccessConsole(["customer"], null), false);
  assert.equal(canAccessConsole(["driver"], "approved"), false);
});

test("payment review stays with finance, admin, and super admin", () => {
  assert.equal(canVerifyPayments(["finance", "customer"]), true);
  assert.equal(canVerifyPayments(["support"]), false);
  assert.equal(canVerifyPayments(["operations"]), false);
  assert.equal(canVerifyPayments(["manager"]), false);
});

test("booking management excludes finance and support", () => {
  assert.equal(canManageBookings(["finance"]), false);
  assert.equal(canManageBookings(["support"]), false);
  assert.equal(canManageBookings(["operations"]), true);
  assert.equal(canManageBookings(["manager", "customer"]), true);
});

test("navigation follows the department instead of one staff list", () => {
  assert.equal(navItemVisible("/admin/payments", ["support"]), false);
  assert.equal(navItemVisible("/admin/payments", ["finance"]), true);
  assert.equal(navItemVisible("/admin/apartments", ["finance"]), false);
  assert.equal(navItemVisible("/admin/employees", ["manager"]), true);
  assert.equal(navItemVisible("/admin/settings", ["manager"]), false);
  assert.equal(navItemVisible("/admin/settings", ["super_admin"]), true);
  assert.equal(employmentBlocksStaff("rejected"), true);
});

test("customer portal navigation no longer offers employment applications", () => {
  assert.equal(
    portalNav.some((item) => item.to === "/portal/employment" || item.title === "Employment"),
    false,
  );
});
