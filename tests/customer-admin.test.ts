import assert from "node:assert/strict";
import test from "node:test";
import {
  canManageCustomerAccounts,
  canSeeCustomerPayments,
  canSeeCustomerSupport,
  navItemVisible,
} from "../src/lib/access.ts";
import {
  countCustomers,
  verifiedPaymentTotal,
  type CustomerRow,
} from "../src/lib/customer-admin.ts";

const row = (patch: Partial<CustomerRow>): CustomerRow => ({
  id: "1",
  full_name: "A",
  email: "a@example.com",
  phone: null,
  status: "active",
  created_at: new Date().toISOString(),
  booking_count: 0,
  latest_booking_at: null,
  active_bookings: 0,
  completed_bookings: 0,
  pending_bookings: 0,
  ...patch,
});

test("customer counts use the stored rows", () => {
  const counts = countCustomers([
    row({ status: "active", active_bookings: 1 }),
    row({
      id: "2",
      status: "suspended",
      completed_bookings: 1,
      created_at: "2020-01-01T00:00:00.000Z",
    }),
    row({ id: "3", pending_bookings: 2 }),
  ]);
  assert.equal(counts.total, 3);
  assert.equal(counts.active, 2);
  assert.equal(counts.suspended, 1);
  assert.equal(counts.recent, 2);
  assert.equal(counts.withActive, 1);
  assert.equal(counts.withCompleted, 1);
  assert.equal(counts.withPending, 1);
  assert.equal(
    verifiedPaymentTotal([
      { amount: 10, status: "pending" },
      { amount: 40, status: "approved" },
    ]),
    40,
  );
});

test("customer account changes stay with the super administrator", () => {
  assert.equal(navItemVisible("/admin/customers", ["operations"]), true);
  assert.equal(navItemVisible("/admin/customers", ["driver"]), false);
  assert.equal(navItemVisible("/admin/customers", ["housekeeping"]), false);
  assert.equal(canManageCustomerAccounts(["super_admin"]), true);
  assert.equal(canManageCustomerAccounts(["admin"]), false);
  assert.equal(canSeeCustomerPayments(["finance"]), true);
  assert.equal(canSeeCustomerPayments(["operations"]), false);
  assert.equal(canSeeCustomerPayments(["support"]), false);
  assert.equal(canSeeCustomerSupport(["support"]), true);
  assert.equal(canSeeCustomerSupport(["finance"]), false);
});
