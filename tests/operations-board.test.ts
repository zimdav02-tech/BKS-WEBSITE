import assert from "node:assert/strict";
import test from "node:test";
import type { AdminBooking } from "../src/hooks/useAdminData.ts";
import {
  classifyApartments,
  classifyBookings,
  classifyFleet,
  classifyPayments,
  classifyTransfers,
  outstandingBalances,
} from "../src/lib/operations-board.ts";

const today = "2026-12-16";

function booking(partial: Record<string, unknown>): AdminBooking {
  return partial as AdminBooking;
}

test("booking operations keep each status and upcoming stays", () => {
  const bookings = [
    { status: "pending", start_date: "2026-12-16" },
    { status: "approved", start_date: "2026-12-20" },
    { status: "approved", start_date: "2026-12-01" },
    { status: "in_progress", start_date: "2026-12-10" },
    { status: "completed", start_date: "2026-12-18" },
    { status: "cancelled", start_date: "2026-12-18" },
    { status: "pending", start_date: null },
  ];
  const board = classifyBookings(bookings, today);
  assert.equal(board.pending.length, 2);
  assert.equal(board.approved.length, 2);
  assert.equal(board.inProgress.length, 1);
  assert.equal(board.completed.length, 1);
  assert.equal(board.cancelled.length, 1);
  assert.deepEqual(
    board.upcoming.map((row) => row.start_date),
    ["2026-12-16", "2026-12-20"],
  );
  assert.equal(board.startingToday.length, 1);
});

test("outstanding balance ignores booking approval and unverified payments", () => {
  const bookings = [
    { id: "b1", status: "approved", total_amount: 500, currency: "ZMW" },
    { id: "b2", status: "approved", total_amount: 200, currency: "ZMW" },
    { id: "b3", status: "cancelled", total_amount: 900, currency: "ZMW" },
    { id: "b4", status: "pending", total_amount: 80, currency: "USD" },
  ];
  const payments = [
    { booking_id: "b1", status: "pending", amount: 500, currency: "ZMW" },
    { booking_id: "b2", status: "approved", amount: 200, currency: "ZMW" },
    { booking_id: "b4", status: "approved", amount: 80, currency: "ZMW" },
  ];
  const paymentsBoard = classifyPayments([
    ...payments,
    { booking_id: null, status: "rejected", amount: 15, currency: "ZMW" },
    { booking_id: "b1", status: "refunded", amount: 10, currency: "ZMW" },
  ]);
  const owing = outstandingBalances(bookings, payments);

  assert.equal(paymentsBoard.recorded, 5);
  assert.equal(paymentsBoard.pending.length, 1);
  assert.equal(paymentsBoard.approved.length, 2);
  assert.equal(paymentsBoard.rejected.length, 1);
  assert.equal(paymentsBoard.refunded.length, 1);
  assert.equal(paymentsBoard.approvedMoney.mixed, false);
  assert.equal(paymentsBoard.approvedMoney.amount, 280);

  assert.deepEqual(
    owing.rows.map((row) => [row.booking.id, row.balance, row.currency]),
    [
      ["b1", 500, "ZMW"],
      ["b4", 80, "USD"],
    ],
  );
  assert.equal(owing.mixed, true);
});

test("fleet status keeps reserved, assigned and in use distinct", () => {
  const board = classifyFleet(
    [
      { id: "v1", status: "available", is_active: true, registration: "ALK 1" },
      { id: "v2", status: "reserved", is_active: true, registration: "ALK 2" },
      { id: "v3", status: "assigned", is_active: true, registration: "ALK 3" },
      { id: "v4", status: "in_use", is_active: true, registration: "ALK 4" },
      { id: "v5", status: "maintenance", is_active: true, registration: "ALK 5" },
      { id: "v6", status: "unavailable", is_active: false, registration: null },
      { id: "v7", status: null, is_active: false, registration: "ALK 7" },
      { id: "v8", status: null, is_active: true, registration: "ALK 8" },
      { id: "v9", status: null, is_active: true, registration: null },
      { id: "v10", status: "available", is_active: true, registration: "ALK 10" },
    ],
    new Set(["v8", "v10"]),
  );
  assert.deepEqual(board.counts, {
    available: 2,
    reserved: 1,
    assigned: 2,
    in_use: 1,
    maintenance: 2,
    unavailable: 2,
  });
  assert.equal(board.onTask, 4);
});

test("apartment board uses the existing availability rules", () => {
  const board = classifyApartments(
    [
      { id: "a1", name: "Kabulonga", is_active: true, hold_reason: null },
      { id: "a2", name: "Ibex", is_active: true, hold_reason: null },
      { id: "a3", name: "Woodlands", is_active: false, hold_reason: null },
      { id: "a4", name: "Closed", is_active: false, hold_reason: "unavailable" },
    ],
    [
      booking({
        id: "future",
        status: "approved",
        start_date: "2026-12-20",
        end_date: "2026-12-22",
        reference: "BKS-F",
        profiles: { full_name: "Amina Phiri", email: "a@bks.test", phone: null },
        booking_services: [{ apartment_id: "a1" }],
      }),
      booking({
        id: "current",
        status: "in_progress",
        start_date: "2026-12-14",
        end_date: "2026-12-18",
        reference: "BKS-C",
        profiles: { full_name: null, email: "c@bks.test", phone: null },
        booking_services: [{ apartment_id: "a2" }],
      }),
    ],
    today,
  );
  assert.equal(board.registered, 4);
  assert.equal(board.available, 0);
  assert.equal(board.reserved, 1);
  assert.equal(board.occupied, 1);
  assert.equal(board.maintenance, 1);
  assert.equal(board.unavailable, 1);
  assert.equal(board.checkIns[0]?.reference, "BKS-F");
  assert.equal(board.checkIns[0]?.date, "2026-12-20");
  assert.equal(board.checkOuts[0]?.reference, "BKS-C");
  assert.equal(board.checkOuts[0]?.date, "2026-12-18");
  assert.equal(board.attention.length, 2);
});

test("transfers split upcoming, unassigned, moving and completed", () => {
  const board = classifyTransfers([
    { stage: "flight_scheduled", driver_name: null, arrival_at: "2026-12-16T12:00:00Z" },
    { stage: "driver_assigned", driver_name: "Mwape", arrival_at: "2026-12-17T08:00:00Z" },
    { stage: "driver_en_route", driver_name: "Mwape", arrival_at: "2026-12-16T09:00:00Z" },
    { stage: "picked_up", driver_name: null, arrival_at: "2026-12-16T10:00:00Z" },
    { stage: "completed", driver_name: "Chipo", arrival_at: "2026-12-15T10:00:00Z" },
  ]);
  assert.equal(board.upcoming.length, 2);
  assert.equal(board.awaitingDriver.length, 2);
  assert.equal(board.inProgress.length, 2);
  assert.equal(board.completed.length, 1);
  assert.equal(board.upcoming[0]?.stage, "flight_scheduled");
});

test("empty operations data stays at zero", () => {
  assert.equal(classifyBookings([], today).upcoming.length, 0);
  assert.equal(classifyPayments([]).recorded, 0);
  assert.equal(outstandingBalances([], []).count, 0);
  assert.equal(classifyFleet([], new Set()).onTask, 0);
  assert.equal(classifyApartments([], [], today).registered, 0);
  assert.equal(classifyTransfers([]).completed.length, 0);
});
