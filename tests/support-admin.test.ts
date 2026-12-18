import assert from "node:assert/strict";
import test from "node:test";
import {
  canAssignSupport,
  canHandleSupport,
  canManageServiceRequests,
  navItemVisible,
} from "../src/lib/access.ts";
import { allowedSupportTargets, countSupport } from "../src/lib/support-admin.ts";

const ticket = {
  support_status: "open",
  category: "Complaint",
  assigned_to: null as string | null,
  due_at: "2020-01-01T00:00:00.000Z",
  user_id: "customer",
  last_public_sender: "customer",
};

test("support handling stays with support roles", () => {
  assert.equal(canHandleSupport(["support"]), true);
  assert.equal(canHandleSupport(["operations"]), false);
  assert.equal(canHandleSupport(["finance"]), false);
  assert.equal(canHandleSupport(["driver"]), false);
  assert.equal(canAssignSupport(["manager"]), true);
  assert.equal(canAssignSupport(["support"]), false);
  assert.equal(canManageServiceRequests(["operations"]), true);
  assert.equal(canManageServiceRequests(["support"]), false);
  assert.equal(canManageServiceRequests(["finance"]), false);
  assert.equal(navItemVisible("/admin/support", ["finance"]), true);
  assert.equal(navItemVisible("/admin/support", ["driver"]), false);
});

test("ticket counts come from the records", () => {
  const counts = countSupport(
    [
      ticket,
      { ...ticket, support_status: "new", category: "General Enquiry", due_at: null },
      {
        ...ticket,
        support_status: "awaiting_customer",
        assigned_to: "staff",
        last_public_sender: "staff",
        due_at: null,
      },
      { ...ticket, support_status: "resolved", category: "Complaint", due_at: null },
      { ...ticket, support_status: "closed", due_at: null },
      { ...ticket, support_status: "escalated", category: "Complaint", due_at: null },
    ],
    "staff",
  );
  assert.equal(counts.total, 6);
  assert.equal(counts.open, 4);
  assert.equal(counts.fresh, 1);
  assert.equal(counts.unassigned, 3);
  assert.equal(counts.mine, 1);
  assert.equal(counts.awaitingCustomer, 1);
  assert.equal(counts.resolved, 1);
  assert.equal(counts.closed, 1);
  assert.equal(counts.escalatedComplaints, 1);
  assert.equal(counts.overdue, 1);
});

test("status changes follow the allowed path", () => {
  assert.deepEqual(allowedSupportTargets("new"), ["open", "assigned", "closed"]);
  assert.equal(allowedSupportTargets("new").includes("resolved"), false);
  assert.equal(allowedSupportTargets("in_progress").includes("resolved"), true);
  assert.deepEqual(allowedSupportTargets("closed"), []);
});
