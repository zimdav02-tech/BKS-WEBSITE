import assert from "node:assert/strict";
import test from "node:test";
import {
  canDeleteCargo,
  canManageCargo,
  canSeeCargoPayments,
  navItemVisible,
} from "../src/lib/access.ts";
import {
  allowedShipmentTargets,
  countCargo,
  deliveryRate,
  inDateRange,
  monthCounts,
  verifiedRevenue,
} from "../src/lib/cargo-admin.ts";

test("shipment moves stay on the permitted path", () => {
  assert.deepEqual(allowedShipmentTargets("awaiting_collection"), ["collected", "cancelled"]);
  assert.equal(allowedShipmentTargets("dispatched").includes("delivered"), false);
  assert.deepEqual(allowedShipmentTargets("delivered"), []);
});

test("cargo counts and revenue use the stored records", () => {
  const counts = countCargo(
    [{ status: "pending" }, { status: "confirmed" }],
    [
      { status: "awaiting_collection" },
      { status: "in_transit" },
      { status: "delivered" },
      { status: "failed_delivery" },
    ],
  );
  assert.equal(counts.orders, 2);
  assert.equal(counts.pending, 1);
  assert.equal(counts.awaitingCollection, 1);
  assert.equal(counts.active, 2);
  assert.equal(counts.delivered, 1);
  assert.equal(deliveryRate(1, 1), 50);
  assert.equal(deliveryRate(0, 0), null);
  assert.deepEqual(
    verifiedRevenue([
      { amount: 20, currency: "ZMW", status: "pending" },
      { amount: 80, currency: "ZMW", status: "approved" },
    ]),
    [["ZMW", 80]],
  );
  assert.equal(inDateRange("2027-06-10T12:00:00.000Z", "2027-06-10", "2027-06-10"), true);
  assert.equal(monthCounts(["2027-06-10T12:00:00.000Z"]).length, 1);
});

test("finance can see cargo payments and cannot operate cargo", () => {
  assert.equal(navItemVisible("/admin/logistics", ["finance"]), true);
  assert.equal(navItemVisible("/admin/logistics", ["housekeeping"]), false);
  assert.equal(canSeeCargoPayments(["finance"]), true);
  assert.equal(canSeeCargoPayments(["operations"]), false);
  assert.equal(canSeeCargoPayments(["support"]), false);
  assert.equal(canManageCargo(["operations"]), true);
  assert.equal(canManageCargo(["finance"]), false);
  assert.equal(canManageCargo(["support"]), false);
  assert.equal(canDeleteCargo(["admin"]), true);
  assert.equal(canDeleteCargo(["operations"]), false);
});
