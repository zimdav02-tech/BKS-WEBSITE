import assert from "node:assert/strict";
import test from "node:test";
import {
  canDeleteTransfers,
  canManageTransfers,
  canSeeTransferPayments,
  navItemVisible,
} from "../src/lib/access.ts";
import {
  allowedStatusTargets,
  countTransfers,
  deriveTransferStatus,
  pageOf,
  transferInDateRange,
} from "../src/lib/transfer-admin.ts";

test("transfer status follows the stored workflow and falls back to the booking", () => {
  assert.equal(deriveTransferStatus({ opsStatus: "awaiting_assignment" }), "awaiting_assignment");
  assert.equal(
    deriveTransferStatus({ bookingStatus: "cancelled", stage: "flight_scheduled" }),
    "cancelled",
  );
  assert.equal(
    deriveTransferStatus({ bookingStatus: "pending", stage: "flight_scheduled" }),
    "pending",
  );
  assert.equal(
    deriveTransferStatus({
      bookingStatus: "approved",
      stage: "flight_scheduled",
      driverName: "",
      vehicleId: null,
    }),
    "awaiting_assignment",
  );
  assert.equal(
    deriveTransferStatus({
      bookingStatus: "approved",
      stage: "driver_assigned",
      driverName: "A",
      vehicleId: "v",
    }),
    "assigned",
  );
  assert.equal(
    deriveTransferStatus({ stage: "picked_up", bookingStatus: "approved" }),
    "in_progress",
  );
});

test("status changes stay on the permitted path", () => {
  assert.deepEqual(allowedStatusTargets("pending"), ["confirmed", "cancelled"]);
  assert.deepEqual(allowedStatusTargets("completed"), []);
  assert.equal(allowedStatusTargets("assigned").includes("completed"), false);
});

test("counts and dates use the transfer records", () => {
  const counts = countTransfers([
    { opsStatus: "pending", driverName: null, vehicleId: null },
    { opsStatus: "awaiting_assignment", driverName: null, vehicleId: "vehicle" },
    { opsStatus: "in_progress", driverName: "Driver", vehicleId: null },
    { opsStatus: "completed", driverName: "Driver", vehicleId: "vehicle" },
  ]);
  assert.equal(counts.total, 4);
  assert.equal(counts.pending, 1);
  assert.equal(counts.awaiting_driver, 1);
  assert.equal(counts.awaiting_vehicle, 1);
  assert.equal(transferInDateRange("2027-06-10T12:00:00.000Z", "2027-06-10", "2027-06-10"), true);
  assert.equal(transferInDateRange(null, "2027-06-10", ""), false);
  assert.equal(pageOf([1, 2, 3], 2, 2).rows.length, 1);
});

test("finance can see transfer payments and cannot operate them", () => {
  assert.equal(navItemVisible("/admin/transfers", ["finance"]), true);
  assert.equal(canSeeTransferPayments(["finance"]), true);
  assert.equal(canManageTransfers(["finance"]), false);
  assert.equal(canManageTransfers(["support"]), false);
  assert.equal(canManageTransfers(["operations"]), true);
  assert.equal(canDeleteTransfers(["operations"]), false);
  assert.equal(canDeleteTransfers(["admin"]), true);
  assert.equal(canSeeTransferPayments(["support"]), false);
});
