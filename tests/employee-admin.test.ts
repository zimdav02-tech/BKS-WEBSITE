import assert from "node:assert/strict";
import test from "node:test";
import { canReviewEmployees, canViewEmployeeDirectory, navItemVisible } from "../src/lib/access.ts";
import { countEmployees, roleFitsDepartment } from "../src/lib/employee-admin.ts";

test("employee pages stay with administrators and managers", () => {
  assert.equal(canViewEmployeeDirectory(["manager"]), true);
  assert.equal(canViewEmployeeDirectory(["operations"]), false);
  assert.equal(canViewEmployeeDirectory(["finance"]), false);
  assert.equal(canViewEmployeeDirectory(["support"]), false);
  assert.equal(canViewEmployeeDirectory(["driver"]), false);
  assert.equal(canReviewEmployees(["admin"]), true);
  assert.equal(canReviewEmployees(["manager"]), false);
  assert.equal(navItemVisible("/admin/employees", ["manager"]), true);
  assert.equal(navItemVisible("/admin/employees", ["operations"]), false);
});

test("one person with two roles counts as one employee", () => {
  const counts = countEmployees([
    {
      user_id: "staff",
      employment_status: "approved",
      department: "operations",
      roles: ["customer", "operations", "driver"],
      requested_role: "operations",
    },
    {
      user_id: "pending",
      employment_status: "pending",
      department: "support",
      roles: ["customer"],
      requested_role: "support",
    },
    {
      user_id: "suspended",
      employment_status: "suspended",
      department: "finance",
      roles: ["customer"],
      requested_role: "finance",
    },
  ]);
  assert.equal(counts.total, 3);
  assert.equal(counts.approved, 1);
  assert.equal(counts.pending, 1);
  assert.equal(counts.suspended, 1);
  assert.equal(counts.byRole.find(([role]) => role === "operations")?.[1], 1);
  assert.equal(counts.byRole.find(([role]) => role === "driver")?.[1], 1);
  assert.equal(
    counts.byRole.some(([role]) => role === "customer"),
    false,
  );
});

test("roles stay inside their departments", () => {
  assert.equal(roleFitsDepartment("driver", "operations"), true);
  assert.equal(roleFitsDepartment("driver", "finance"), false);
  assert.equal(roleFitsDepartment("admin", "administration"), true);
  assert.equal(roleFitsDepartment("manager", "administration"), false);
  assert.equal(roleFitsDepartment("manager", "support"), true);
});
