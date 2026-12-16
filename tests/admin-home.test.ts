import assert from "node:assert/strict";
import test from "node:test";
import { boundsForPeriod, inPeriod, summarizeHome } from "../src/lib/admin-home.ts";

const now = new Date("2026-12-16T10:00:00.000Z");

test("Lusaka day bounds include the local calendar day only", () => {
  const day = boundsForPeriod("day", now);
  assert.equal(day.today, "2026-12-16");
  assert.equal(day.label, "Today");
  assert.equal(inPeriod("2026-12-15T22:00:00.000Z", day), true);
  assert.equal(inPeriod("2026-12-16T21:59:00.000Z", day), true);
  assert.equal(inPeriod("2026-12-15T21:59:00.000Z", day), false);
  assert.equal(inPeriod("2026-12-16T22:00:00.000Z", day), false);
});

test("week and month bounds follow the Lusaka calendar", () => {
  const week = boundsForPeriod("week", now);
  assert.equal(inPeriod("2026-12-13T22:00:00.000Z", week), true);
  assert.equal(inPeriod("2026-12-13T21:59:00.000Z", week), false);
  assert.equal(week.horizonEnd, "2026-12-20");

  const month = boundsForPeriod("month", now);
  assert.equal(inPeriod("2026-11-30T22:00:00.000Z", month), true);
  assert.equal(inPeriod("2026-11-30T21:59:00.000Z", month), false);
  assert.equal(month.horizonEnd, "2026-12-31");
});

test("summary counts real rows and leaves empty queues empty", () => {
  const summary = summarizeHome({
    period: "day",
    now,
    customers: [
      { id: "c1", created_at: "2026-12-16T08:00:00.000Z", roles: ["customer"] },
      { id: "c2", created_at: "2026-01-01T08:00:00.000Z", roles: ["customer"] },
      { id: "s1", created_at: "2026-01-01T08:00:00.000Z", roles: ["admin"] },
    ],
    bookings: [
      {
        id: "b1",
        reference: "BKS-2026-000001",
        status: "pending",
        created_at: "2026-12-16T08:00:00.000Z",
        start_date: "2026-12-16",
        title: "Stay",
        profiles: { full_name: "Amina Phiri", email: "a@bks.test" },
        booking_services: [{ kind: "apartment", label: "Flat 2" }],
      },
      {
        id: "b2",
        reference: "BKS-2026-000002",
        status: "approved",
        created_at: "2026-12-10T08:00:00.000Z",
        start_date: "2026-12-20",
        title: null,
        profiles: { full_name: null, email: "b@bks.test" },
        booking_services: [{ kind: "vehicle", label: "SUV" }],
      },
      {
        id: "b3",
        reference: "BKS-2026-000003",
        status: "cancelled",
        created_at: "2026-12-16T09:00:00.000Z",
        start_date: null,
        title: null,
        profiles: null,
        booking_services: [],
      },
    ],
    payments: [
      {
        id: "p1",
        booking_id: "b1",
        amount: 100,
        currency: "ZMW",
        status: "pending",
        created_at: "2026-12-16T09:00:00.000Z",
        reference: "MM-1",
      },
      {
        id: "p2",
        booking_id: "b2",
        amount: 50,
        currency: "ZMW",
        status: "approved",
        created_at: "2026-12-10T09:00:00.000Z",
        reference: null,
      },
    ],
    vehicles: [
      { id: "v1", name: "Fortuner", status: "available", is_active: true },
      { id: "v2", name: "Hilux", status: "maintenance", is_active: true },
    ],
    apartments: [
      { id: "a1", name: "Kabulonga", is_active: true, hold_reason: null },
      { id: "a2", name: "Ibex", is_active: false, hold_reason: "maintenance" },
    ],
    requests: [
      {
        id: "r1",
        reference: "BKS-REQ-1",
        status: "new",
        subject: "Cargo",
        created_at: "2026-12-16T07:00:00.000Z",
        contact_name: "Chipo",
      },
      {
        id: "r2",
        reference: "BKS-REQ-2",
        status: "in_review",
        subject: "Loan",
        created_at: "2026-12-01T07:00:00.000Z",
        contact_name: null,
      },
    ],
    transfers: [
      {
        id: "t1",
        booking_id: "b1",
        flight_number: "ET 861",
        airport: "LUN",
        driver_name: null,
        stage: "flight_scheduled",
        arrival_at: "2026-12-16T12:00:00.000Z",
      },
    ],
  });

  assert.equal(summary.customersTotal, 2);
  assert.equal(summary.customersInPeriod, 1);
  assert.equal(summary.bookingsTotal, 3);
  assert.equal(summary.bookingsToday, 2);
  assert.equal(summary.pendingInPeriod, 1);
  assert.equal(summary.pendingOpen, 1);
  assert.equal(summary.confirmedInPeriod, 0);
  assert.equal(summary.cancelledInPeriod, 1);
  assert.equal(summary.paymentsTotal, 2);
  assert.equal(summary.paymentsInPeriod, 1);
  assert.equal(summary.awaitingVerification, 1);
  assert.equal(summary.outstandingAmount, 100);
  assert.equal(summary.availableVehicles, 1);
  assert.equal(summary.registeredApartments, 2);
  assert.deepEqual(
    summary.recent.map((row) => row.reference),
    ["BKS-2026-000003", "BKS-2026-000001"],
  );
  assert.equal(summary.recent[1]?.customer, "Amina Phiri");
  assert.equal(summary.recent[1]?.service, "Furnished apartments");
  assert.equal(summary.recent[1]?.paymentStatus, "pending");
  assert.equal(summary.recent[0]?.paymentStatus, "none");
  assert.equal(summary.upcoming.length, 1);
  assert.equal(summary.upcoming[0]?.title, "BKS-2026-000001");
  assert.equal(summary.newRequests.length, 1);
  assert.equal(summary.requestsInReview, 1);
  assert.equal(summary.issues.length, 3);
  assert.equal(summary.awaitingPayments[0]?.detail.includes("100.00"), true);
});

test("an empty database summarizes to zeros and empty lists", () => {
  const summary = summarizeHome({
    period: "month",
    now,
    customers: [],
    bookings: [],
    payments: [],
    vehicles: [],
    apartments: [],
    requests: [],
    transfers: [],
  });
  assert.equal(summary.customersTotal, 0);
  assert.equal(summary.bookingsTotal, 0);
  assert.equal(summary.bookingsToday, 0);
  assert.equal(summary.paymentsTotal, 0);
  assert.equal(summary.outstandingAmount, 0);
  assert.equal(summary.availableVehicles, 0);
  assert.equal(summary.registeredApartments, 0);
  assert.deepEqual(summary.recent, []);
  assert.deepEqual(summary.awaitingReview, []);
  assert.deepEqual(summary.awaitingPayments, []);
  assert.deepEqual(summary.newRequests, []);
  assert.deepEqual(summary.upcoming, []);
  assert.deepEqual(summary.issues, []);
});

test("changing the period moves a booking into the summary", () => {
  const booking = {
    id: "b2",
    reference: "BKS-2026-000002",
    status: "approved" as const,
    created_at: "2026-12-10T08:00:00.000Z",
    start_date: "2026-12-20",
    title: null,
    profiles: { full_name: "Mwaka Banda", email: "m@bks.test" },
    booking_services: [{ kind: "vehicle", label: "SUV" }],
  };
  const base = {
    now,
    customers: [],
    payments: [],
    vehicles: [],
    apartments: [],
    requests: [],
    transfers: [],
    bookings: [booking],
  };
  assert.equal(summarizeHome({ ...base, period: "day" }).confirmedInPeriod, 0);
  assert.equal(summarizeHome({ ...base, period: "day" }).upcoming.length, 0);
  assert.equal(summarizeHome({ ...base, period: "month" }).confirmedInPeriod, 1);
  assert.equal(summarizeHome({ ...base, period: "month" }).upcoming.length, 1);
  assert.equal(summarizeHome({ ...base, period: "month" }).recent[0]?.customer, "Mwaka Banda");
});

test("fleet availability follows the operations centre buckets", () => {
  const summary = summarizeHome({
    period: "day",
    now,
    customers: [],
    payments: [],
    apartments: [],
    requests: [],
    transfers: [],
    bookings: [
      {
        id: "b2",
        reference: "BKS-2026-000002",
        status: "approved",
        created_at: "2026-12-10T08:00:00.000Z",
        start_date: "2026-12-20",
        title: null,
        profiles: null,
        booking_services: [{ kind: "vehicle", label: "SUV", vehicle_id: "v2" }],
      },
    ],
    vehicles: [
      { id: "v1", name: "Fortuner", status: "available", is_active: true, registration: "ALK 1" },
      { id: "v2", name: "Assigned", status: null, is_active: true, registration: "ALK 2" },
      { id: "v3", name: "Pool car", status: null, is_active: true, registration: null },
    ],
  });
  assert.equal(summary.availableVehicles, 1);
  assert.equal(summary.issues.some((item) => item.title === "Pool car"), true);
  assert.equal(summary.issues.some((item) => item.title === "Assigned"), false);
});
