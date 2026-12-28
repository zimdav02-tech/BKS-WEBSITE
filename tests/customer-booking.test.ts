import assert from "node:assert/strict";
import test from "node:test";
import {
  readQuote,
  readReceipt,
  safeReturnPath,
  validateApartment,
  validateTransfer,
  validateVehicle,
} from "../src/lib/customer-booking.ts";

test("return paths stay on the public booking and portal routes", () => {
  assert.equal(safeReturnPath("/services/car-hire?vehicle=1#book"), "/services/car-hire?vehicle=1#book");
  assert.equal(safeReturnPath("/portal/bookings"), "/portal/bookings");
  assert.equal(safeReturnPath("/finance/accounts"), "/finance/accounts");
  assert.equal(safeReturnPath("/admin/bookings"), null);
  assert.equal(safeReturnPath("https://example.com/services/car-hire"), null);
  assert.equal(safeReturnPath("//services/car-hire"), null);
});

test("apartment dates and guests are rejected before any submit", () => {
  const bad = validateApartment({
    apartmentId: "",
    checkIn: "2026-12-18",
    checkOut: "2026-12-16",
    guests: "0",
    notes: "x".repeat(2001),
  });
  assert.equal(bad.ok, false);
  if (!bad.ok) {
    assert.ok(bad.errors.some((error) => error.field === "apartmentId"));
    assert.ok(bad.errors.some((error) => error.field === "checkOut"));
    assert.ok(bad.errors.some((error) => error.field === "guests"));
    assert.ok(bad.errors.some((error) => error.field === "notes"));
  }
  const good = validateApartment({
    apartmentId: "apt-1",
    checkIn: "2026-12-16",
    checkOut: "2026-12-18",
    guests: "2",
    notes: " Late arrival ",
  });
  assert.equal(good.ok, true);
  if (good.ok) assert.equal(good.notes, "Late arrival");
});

test("vehicle hire needs a return after pickup", () => {
  const bad = validateVehicle({
    vehicleId: "veh-1",
    pickupAt: "2026-12-16T18:00",
    returnAt: "2026-12-16T10:00",
    pickup: "",
    notes: "",
  });
  assert.equal(bad.ok, false);
  const good = validateVehicle({
    vehicleId: "veh-1",
    pickupAt: "2026-12-16T10:00",
    returnAt: "2026-12-18T10:00",
    pickup: "Kenneth Kaunda Airport",
    notes: "",
  });
  assert.equal(good.ok, true);
});

test("airport transfer can omit the vehicle and still requires the journey", () => {
  const bad = validateTransfer({
    vehicleId: "",
    airport: "",
    pickup: "Hotel",
    destination: "Airport",
    pickupAt: "",
    flight: "",
    airline: "",
    passengers: "2",
    notes: "",
  });
  assert.equal(bad.ok, false);
  const good = validateTransfer({
    vehicleId: "",
    airport: "Kenneth Kaunda",
    pickup: "Kenneth Kaunda Airport",
    destination: "Longacres",
    pickupAt: "2026-12-16T14:30",
    flight: "ET865",
    airline: "Ethiopian",
    passengers: "2",
    notes: "",
  });
  assert.equal(good.ok, true);
  if (good.ok) assert.equal(good.vehicleId, null);
});

test("a receipt without a BKS reference is not treated as success", () => {
  assert.equal(readReceipt({ id: "1", total_amount: 10, status: "pending", stage: "submitted" }), null);
  const receipt = readReceipt({
    id: "1",
    reference: "BKS-2026-000245",
    total_amount: "180.00",
    currency: "ZMW",
    status: "pending",
    stage: "submitted",
  });
  assert.equal(receipt?.reference, "BKS-2026-000245");
  assert.equal(receipt?.totalAmount, 180);
  assert.equal(receipt?.status, "pending");
});

test("quote responses keep the server amount and availability", () => {
  const quote = readQuote({
    ok: true,
    available: false,
    priced: true,
    rate: 90,
    rate_unit: "night",
    quantity: 2,
    amount: 180,
    currency: "ZMW",
    label: "Longacres",
    message: "These dates are no longer available for this apartment",
  });
  assert.equal(quote?.available, false);
  assert.equal(quote?.amount, 180);
  assert.equal(quote?.message, "These dates are no longer available for this apartment");
});
