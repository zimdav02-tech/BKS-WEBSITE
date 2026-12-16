/**
 * Counts for the operations command centre.
 * Callers pass rows already loaded by the shared admin queries.
 * An approved booking is never treated as a verified payment.
 */

import {
  currentAvailability,
  staysFromBookings,
  type ApartmentAvailability,
} from "./apartment-availability";
import type { AdminBooking } from "../hooks/useAdminData";

export const FLEET_STATUSES = [
  "available",
  "reserved",
  "assigned",
  "in_use",
  "maintenance",
  "unavailable",
] as const;

export type FleetOperationsStatus = (typeof FLEET_STATUSES)[number];

export type MoneyRollup = {
  count: number;
  amount: number;
  currency: string;
  mixed: boolean;
};

export type OutstandingRow<T> = {
  booking: T;
  balance: number;
  currency: string;
};

export type StayMovement = {
  id: string;
  bookingId: string;
  reference: string;
  apartmentName: string;
  date: string;
  customer: string;
};

type MoneyRow = {
  amount: number | string | null;
  currency: string | null;
};

const KNOWN_FLEET = new Set<string>(FLEET_STATUSES);
const UPCOMING_TRANSFER = new Set(["flight_scheduled", "driver_assigned"]);
const MOVING_TRANSFER = new Set(["driver_en_route", "driver_waiting", "picked_up"]);

export function moneyRollup(rows: MoneyRow[]): MoneyRollup {
  const currencies = [...new Set(rows.map((row) => row.currency || "ZMW"))];
  return {
    count: rows.length,
    amount: rows.reduce((sum, row) => sum + Number(row.amount ?? 0), 0),
    currency: currencies.length === 1 ? currencies[0]! : "ZMW",
    mixed: currencies.length > 1,
  };
}

export function classifyBookings<T extends { status: string; start_date: string | null }>(
  bookings: T[],
  today: string,
) {
  const byStatus = (status: string) => bookings.filter((booking) => booking.status === status);
  const upcoming = bookings
    .filter(
      (booking) =>
        Boolean(booking.start_date) &&
        booking.start_date! >= today &&
        booking.status !== "cancelled" &&
        booking.status !== "completed",
    )
    .sort((a, b) => (a.start_date! < b.start_date! ? -1 : 1));
  return {
    pending: byStatus("pending"),
    approved: byStatus("approved"),
    inProgress: byStatus("in_progress"),
    completed: byStatus("completed"),
    cancelled: byStatus("cancelled"),
    upcoming,
    startingToday: upcoming.filter((booking) => booking.start_date === today),
  };
}

export function classifyPayments<
  T extends { status: string; amount: number | string | null; currency: string | null },
>(payments: T[]) {
  const pending = payments.filter(
    (payment) => payment.status === "pending" || payment.status === "under_review",
  );
  const approved = payments.filter((payment) => payment.status === "approved");
  const rejected = payments.filter((payment) => payment.status === "rejected");
  const refunded = payments.filter((payment) => payment.status === "refunded");
  return {
    recorded: payments.length,
    pending,
    approved,
    rejected,
    refunded,
    pendingMoney: moneyRollup(pending),
    approvedMoney: moneyRollup(approved),
    rejectedMoney: moneyRollup(rejected),
  };
}

/**
 * Unpaid remainder on each booking after approved payments in the same currency.
 * Pending, rejected and refunded payments do not reduce the balance.
 */
export function outstandingBalances<
  B extends {
    id: string;
    status: string;
    total_amount: number | string | null;
    currency: string | null;
  },
  P extends {
    booking_id: string | null;
    status: string;
    amount: number | string | null;
    currency: string | null;
  },
>(bookings: B[], payments: P[]) {
  const approved = payments.filter(
    (payment) => payment.status === "approved" && payment.booking_id,
  );
  const rows: OutstandingRow<B>[] = [];
  for (const booking of bookings) {
    if (booking.status === "cancelled") continue;
    const currency = booking.currency || "ZMW";
    const covered = approved
      .filter(
        (payment) =>
          payment.booking_id === booking.id && (payment.currency || currency) === currency,
      )
      .reduce((sum, payment) => sum + Number(payment.amount ?? 0), 0);
    const balance = Number(booking.total_amount ?? 0) - covered;
    if (balance > 0.009) rows.push({ booking, balance, currency });
  }
  rows.sort((a, b) => b.balance - a.balance);
  return {
    rows,
    ...moneyRollup(rows.map((row) => ({ amount: row.balance, currency: row.currency }))),
  };
}

/**
 * Stored vehicle status when it is one of the fleet statuses.
 * Otherwise the same fallback the command centre already used:
 * inactive, then assigned to an open booking, then missing registration.
 */
export function fleetOperationsStatus(
  vehicle: { status?: string | null; is_active: boolean; registration: string | null },
  assigned: boolean,
): FleetOperationsStatus {
  if (vehicle.status && KNOWN_FLEET.has(vehicle.status)) {
    return vehicle.status as FleetOperationsStatus;
  }
  if (!vehicle.is_active) return "maintenance";
  if (assigned) return "assigned";
  if (!vehicle.registration) return "unavailable";
  return "available";
}

export function classifyFleet<
  T extends { id: string; status?: string | null; is_active: boolean; registration: string | null },
>(vehicles: T[], assignedIds: ReadonlySet<string>) {
  const counts: Record<FleetOperationsStatus, number> = {
    available: 0,
    reserved: 0,
    assigned: 0,
    in_use: 0,
    maintenance: 0,
    unavailable: 0,
  };
  const rows = vehicles.map((vehicle) => {
    const operationsStatus = fleetOperationsStatus(vehicle, assignedIds.has(vehicle.id));
    counts[operationsStatus] += 1;
    return { ...vehicle, operationsStatus };
  });
  return {
    rows,
    counts,
    onTask: counts.reserved + counts.assigned + counts.in_use,
  };
}

export function classifyApartments(
  apartments: { id: string; name: string; is_active: boolean; hold_reason?: string | null }[],
  bookings: AdminBooking[],
  today: string,
) {
  const stays = staysFromBookings(bookings);
  const bookingById = new Map(bookings.map((booking) => [booking.id, booking]));
  const apartmentById = new Map(apartments.map((apartment) => [apartment.id, apartment]));
  const counted = apartments.map((apartment) => ({
    apartment,
    status: currentAvailability(apartment, stays, today),
  }));
  const count = (status: ApartmentAvailability) =>
    counted.filter((row) => row.status === status).length;
  const movement = (stay: (typeof stays)[number], date: string): StayMovement => {
    const booking = bookingById.get(stay.bookingId);
    return {
      id: `${stay.bookingId}-${stay.apartmentId}-${date}`,
      bookingId: stay.bookingId,
      reference: booking?.reference ?? "Booking",
      apartmentName: apartmentById.get(stay.apartmentId)?.name ?? "Apartment",
      date,
      customer: booking?.profiles?.full_name || booking?.profiles?.email || "Customer",
    };
  };
  return {
    registered: apartments.length,
    available: count("available"),
    reserved: count("reserved"),
    occupied: count("occupied"),
    maintenance: count("maintenance"),
    unavailable: count("unavailable"),
    attention: counted.filter(
      (row) => row.status === "maintenance" || row.status === "unavailable",
    ),
    checkIns: stays
      .filter((stay) => stay.start >= today)
      .sort((a, b) => a.start.localeCompare(b.start))
      .map((stay) => movement(stay, stay.start)),
    checkOuts: stays
      .filter((stay) => stay.end >= today)
      .sort((a, b) => a.end.localeCompare(b.end) || a.start.localeCompare(b.start))
      .map((stay) => movement(stay, stay.end)),
  };
}

export function classifyTransfers<
  T extends { stage: string; driver_name: string | null; arrival_at: string | null },
>(transfers: T[]) {
  const byArrival = (a: T, b: T) => (a.arrival_at ?? "9999").localeCompare(b.arrival_at ?? "9999");
  return {
    upcoming: transfers.filter((transfer) => UPCOMING_TRANSFER.has(transfer.stage)).sort(byArrival),
    awaitingDriver: transfers
      .filter((transfer) => !transfer.driver_name && transfer.stage !== "completed")
      .sort(byArrival),
    inProgress: transfers.filter((transfer) => MOVING_TRANSFER.has(transfer.stage)).sort(byArrival),
    completed: transfers.filter((transfer) => transfer.stage === "completed"),
  };
}
