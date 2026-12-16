import assert from "node:assert/strict";
import test from "node:test";
import { adminNav, moduleDetails } from "../src/components/admin/admin-config.ts";
import { activeNavTarget } from "../src/lib/admin-nav.ts";
import { includesTerm, searchHits, searchPattern } from "../src/lib/admin-search.ts";

const targets = adminNav.map((item) => item.to);

test("the dashboard stays active on the index path only", () => {
  assert.equal(activeNavTarget("/admin", targets), "/admin");
  assert.equal(activeNavTarget("/admin/", targets), "/admin");
  assert.equal(activeNavTarget("/admin/bookings", targets), "/admin/bookings");
  assert.equal(activeNavTarget("/admin/bookings/", targets), "/admin/bookings");
  assert.equal(activeNavTarget("/admin/payments", targets), "/admin/payments");
});

test("sidebar destinations are unique and resolve to a real route", () => {
  const staticRoutes = new Set([
    "/admin",
    "/admin/operations",
    "/admin/executive",
    "/admin/bookings",
    "/admin/apartments",
    "/admin/vehicles",
  ]);
  assert.equal(new Set(targets).size, targets.length);
  for (const target of targets) {
    if (staticRoutes.has(target)) continue;
    const key = target.replace("/admin/", "");
    assert.ok(moduleDetails[key], `${target} has no module page`);
  }
});

test("search keeps real matching records and drops everything else", () => {
  assert.equal(searchPattern("a"), null);
  assert.equal(searchPattern("  BKS% "), "%BKS%");
  assert.equal(includesTerm("BKS-2026-000001", "bks-2026"), true);

  const hits = searchHits(
    {
      bookings: [
        { id: "b1", reference: "BKS-2026-000001", title: "Stay" },
        { id: "b2", reference: "BKS-2026-000099", title: "Other" },
      ],
      customers: [
        { id: "c1", full_name: "Amina Phiri", email: "amina@bks.test" },
        { id: "c2", full_name: "Mwaka Banda", email: "mwaka@bks.test" },
      ],
      vehicles: [
        { id: "v1", name: "Fortuner", registration: "ALK 2214" },
        { id: "v2", name: "Hilux", registration: null },
      ],
      apartments: [
        { id: "a1", name: "Kabulonga House", city: "Lusaka" },
        { id: "a2", name: "Ibex", city: "Lusaka" },
      ],
      payments: [
        { id: "p1", reference: "MM-100", amount: 50, currency: "ZMW", booking_id: "b1" },
        { id: "p2", reference: null, amount: 10, currency: "ZMW", booking_id: null },
      ],
    },
    "ALK",
  );

  assert.deepEqual(
    hits.map((hit) => hit.title),
    ["ALK 2214"],
  );
  assert.equal(hits[0]?.to, "/admin/vehicles");

  const booking = searchHits(
    {
      bookings: [{ id: "b1", reference: "BKS-2026-000001", title: "Stay" }],
      customers: [],
      vehicles: [],
      apartments: [],
      payments: [{ id: "p1", reference: "BKS-PAY", amount: 20, currency: "ZMW", booking_id: null }],
    },
    "BKS",
  );
  assert.equal(booking[0]?.to, "/admin/bookings");
  assert.equal(booking[0]?.bookingId, "b1");
  assert.equal(booking[1]?.to, "/admin/payments");
  assert.equal(searchHits({ bookings: [], customers: [], vehicles: [], apartments: [], payments: [] }, "BKS").length, 0);
});
