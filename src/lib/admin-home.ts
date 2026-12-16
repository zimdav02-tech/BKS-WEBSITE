/**
 * Pure summaries for the admin home page.
 * Dates are resolved in Africa/Lusaka (UTC+2, no daylight saving).
 * Callers pass rows already loaded by the shared admin queries.
 */

export const LUSAKA = "Africa/Lusaka";

export type HomePeriod = "day" | "week" | "month";

export type PeriodBounds = {
  startMs: number;
  endMs: number;
  today: string;
  horizonEnd: string;
  label: string;
};

export type HomeCustomer = {
  id: string;
  created_at: string;
  roles: string[];
};

export type HomeBooking = {
  id: string;
  reference: string;
  status: string;
  created_at: string;
  start_date: string | null;
  title: string | null;
  profiles: { full_name: string | null; email: string } | null;
  booking_services: { kind: string; label: string; vehicle_id?: string | null }[];
};

export type HomePayment = {
  id: string;
  booking_id: string | null;
  amount: number | string | null;
  currency: string | null;
  status: string;
  created_at: string;
  reference: string | null;
};

export type HomeVehicle = {
  id: string;
  name: string;
  status: string | null;
  is_active: boolean;
  registration?: string | null;
};

export type HomeApartment = {
  id: string;
  name: string;
  is_active: boolean;
  hold_reason: string | null;
};

export type HomeRequest = {
  id: string;
  reference: string;
  status: string;
  subject: string;
  created_at: string;
  contact_name: string | null;
};

export type HomeTransfer = {
  id: string;
  booking_id: string | null;
  flight_number: string | null;
  airport: string | null;
  driver_name: string | null;
  stage: string;
  arrival_at: string | null;
  vehicle_id?: string | null;
};

export type AttentionItem = {
  id: string;
  title: string;
  detail: string;
  href: string;
  search?: { booking: string };
};

export type RecentBooking = {
  id: string;
  reference: string;
  customer: string;
  service: string;
  date: string;
  status: string;
  paymentStatus: string;
};

export type HomeSummary = {
  bounds: PeriodBounds;
  customersTotal: number;
  customersInPeriod: number;
  bookingsTotal: number;
  bookingsInPeriod: number;
  bookingsToday: number;
  pendingInPeriod: number;
  pendingOpen: number;
  confirmedInPeriod: number;
  inProgressInPeriod: number;
  completedInPeriod: number;
  cancelledInPeriod: number;
  paymentsTotal: number;
  paymentsInPeriod: number;
  paymentsAmountInPeriod: number;
  awaitingVerification: number;
  outstandingAmount: number;
  outstandingCurrency: string;
  outstandingMixed: boolean;
  availableVehicles: number;
  registeredVehicles: number;
  registeredApartments: number;
  activeApartments: number;
  recent: RecentBooking[];
  awaitingReview: AttentionItem[];
  awaitingPayments: AttentionItem[];
  newRequests: AttentionItem[];
  requestsInReview: number;
  upcoming: AttentionItem[];
  issues: AttentionItem[];
};

const WEEKDAY: Record<string, number> = {
  Mon: 0,
  Tue: 1,
  Wed: 2,
  Thu: 3,
  Fri: 4,
  Sat: 5,
  Sun: 6,
};

const SERVICE_LABEL: Record<string, string> = {
  apartment: "Furnished apartments",
  vehicle: "Car hire",
  airport_transfer: "Airport transfers",
  tour: "Travel and tours",
  cargo: "Cargo",
  logistics: "Logistics",
  get_cash: "BKS Get Cash",
  construction: "Construction",
  property: "Real estate",
};

const OPEN_PAYMENT = new Set(["pending", "under_review"]);
const PAYMENT_PRIORITY = ["under_review", "pending", "rejected", "approved", "refunded"];
const OPEN_TRANSFER = new Set([
  "flight_scheduled",
  "driver_assigned",
  "driver_en_route",
  "driver_waiting",
  "picked_up",
]);
const ACTIVE_BOOKING = new Set(["approved", "in_progress"]);

/** Same buckets as the live operations centre, including vehicles assigned to open bookings. */
export function fleetStatus(
  vehicle: HomeVehicle,
  assigned: boolean,
): "available" | "assigned" | "maintenance" | "unavailable" {
  switch (vehicle.status) {
    case "available":
      return "available";
    case "reserved":
    case "assigned":
    case "in_use":
      return "assigned";
    case "maintenance":
      return "maintenance";
    case "unavailable":
      return "unavailable";
    default:
      break;
  }
  if (!vehicle.is_active) return "maintenance";
  if (assigned) return "assigned";
  if (!vehicle.registration) return "unavailable";
  return "available";
}

export function lusakaDateParts(date: Date) {
  const parts = new Intl.DateTimeFormat("en-CA", {
    timeZone: LUSAKA,
    year: "numeric",
    month: "2-digit",
    day: "2-digit",
  }).formatToParts(date);
  const pick = (type: string) => parts.find((part) => part.type === type)?.value ?? "";
  const weekday = new Intl.DateTimeFormat("en-US", {
    timeZone: LUSAKA,
    weekday: "short",
  }).format(date);
  return {
    year: Number(pick("year")),
    month: Number(pick("month")),
    day: Number(pick("day")),
    weekday,
  };
}

export function dateKey(year: number, month: number, day: number) {
  return `${year}-${String(month).padStart(2, "0")}-${String(day).padStart(2, "0")}`;
}

export function shiftDate(year: number, month: number, day: number, days: number) {
  const utc = new Date(Date.UTC(year, month - 1, day));
  utc.setUTCDate(utc.getUTCDate() + days);
  return {
    year: utc.getUTCFullYear(),
    month: utc.getUTCMonth() + 1,
    day: utc.getUTCDate(),
  };
}

/** Midnight at the start of a Lusaka calendar day, as a UTC timestamp. */
export function lusakaMidnightMs(year: number, month: number, day: number) {
  return Date.UTC(year, month - 1, day, -2, 0, 0, 0);
}

export function boundsForPeriod(period: HomePeriod, now = new Date()): PeriodBounds {
  const today = lusakaDateParts(now);
  const todayKey = dateKey(today.year, today.month, today.day);
  const tomorrow = shiftDate(today.year, today.month, today.day, 1);

  if (period === "day") {
    return {
      startMs: lusakaMidnightMs(today.year, today.month, today.day),
      endMs: lusakaMidnightMs(tomorrow.year, tomorrow.month, tomorrow.day),
      today: todayKey,
      horizonEnd: todayKey,
      label: "Today",
    };
  }

  if (period === "week") {
    const weekday = WEEKDAY[today.weekday] ?? 0;
    const monday = shiftDate(today.year, today.month, today.day, -weekday);
    const nextMonday = shiftDate(monday.year, monday.month, monday.day, 7);
    const sunday = shiftDate(monday.year, monday.month, monday.day, 6);
    return {
      startMs: lusakaMidnightMs(monday.year, monday.month, monday.day),
      endMs: lusakaMidnightMs(nextMonday.year, nextMonday.month, nextMonday.day),
      today: todayKey,
      horizonEnd: dateKey(sunday.year, sunday.month, sunday.day),
      label: "This week",
    };
  }

  const nextMonth =
    today.month === 12
      ? { year: today.year + 1, month: 1, day: 1 }
      : { year: today.year, month: today.month + 1, day: 1 };
  const lastDay = shiftDate(nextMonth.year, nextMonth.month, nextMonth.day, -1);
  return {
    startMs: lusakaMidnightMs(today.year, today.month, 1),
    endMs: lusakaMidnightMs(nextMonth.year, nextMonth.month, 1),
    today: todayKey,
    horizonEnd: dateKey(lastDay.year, lastDay.month, lastDay.day),
    label: "This month",
  };
}

export function inPeriod(iso: string | null | undefined, bounds: PeriodBounds) {
  if (!iso) return false;
  const time = new Date(iso).getTime();
  if (Number.isNaN(time)) return false;
  return time >= bounds.startMs && time < bounds.endMs;
}

export function customerName(booking: HomeBooking) {
  return booking.profiles?.full_name || booking.profiles?.email || "Customer";
}

export function serviceCategory(booking: HomeBooking) {
  const labels = [
    ...new Set(
      booking.booking_services.map(
        (service) => SERVICE_LABEL[service.kind] ?? service.kind.replaceAll("_", " "),
      ),
    ),
  ];
  if (labels.length) return labels.join(", ");
  return booking.title || "Unspecified";
}

export function bookingPaymentStatus(statuses: string[]) {
  if (!statuses.length) return "none";
  for (const status of PAYMENT_PRIORITY) {
    if (statuses.includes(status)) return status;
  }
  return statuses[0] ?? "none";
}

export function formatLusakaDate(value: string | null) {
  if (!value) return "Date not set";
  const date = value.length === 10 ? new Date(`${value}T12:00:00Z`) : new Date(value);
  if (Number.isNaN(date.getTime())) return value;
  return new Intl.DateTimeFormat("en-GB", {
    timeZone: LUSAKA,
    day: "2-digit",
    month: "short",
    year: "numeric",
  }).format(date);
}

export function greetingFor(now = new Date()) {
  const hour = Number(
    new Intl.DateTimeFormat("en-GB", {
      timeZone: LUSAKA,
      hour: "2-digit",
      hour12: false,
    }).format(now),
  );
  if (hour < 12) return "Good morning";
  if (hour < 17) return "Good afternoon";
  return "Good evening";
}

function bookingLink(id: string): Pick<AttentionItem, "href" | "search"> {
  return { href: "/admin/bookings", search: { booking: id } };
}

export function summarizeHome(input: {
  period: HomePeriod;
  now?: Date;
  customers: HomeCustomer[];
  bookings: HomeBooking[];
  payments: HomePayment[];
  vehicles: HomeVehicle[];
  apartments: HomeApartment[];
  requests: HomeRequest[];
  transfers: HomeTransfer[];
}): HomeSummary {
  const bounds = boundsForPeriod(input.period, input.now ?? new Date());
  const customers = input.customers.filter((person) => person.roles.includes("customer"));
  const bookingsInPeriod = input.bookings.filter((booking) => inPeriod(booking.created_at, bounds));
  const bookingsToday = input.bookings.filter((booking) => {
    const time = new Date(booking.created_at).getTime();
    if (Number.isNaN(time)) return false;
    const parts = lusakaDateParts(new Date(time));
    return dateKey(parts.year, parts.month, parts.day) === bounds.today;
  });
  const paymentsInPeriod = input.payments.filter((payment) => inPeriod(payment.created_at, bounds));
  const openPayments = input.payments.filter((payment) => OPEN_PAYMENT.has(payment.status));
  const paymentsByBooking = new Map<string, HomePayment[]>();
  for (const payment of input.payments) {
    if (!payment.booking_id) continue;
    const list = paymentsByBooking.get(payment.booking_id) ?? [];
    list.push(payment);
    paymentsByBooking.set(payment.booking_id, list);
  }

  const countStatus = (status: string) =>
    bookingsInPeriod.filter((booking) => booking.status === status).length;

  const recent = [...bookingsInPeriod]
    .sort((a, b) => (a.created_at < b.created_at ? 1 : -1))
    .slice(0, 15)
    .map((booking) => ({
      id: booking.id,
      reference: booking.reference,
      customer: customerName(booking),
      service: serviceCategory(booking),
      date: formatLusakaDate(booking.start_date ?? booking.created_at),
      status: booking.status,
      paymentStatus: bookingPaymentStatus(
        (paymentsByBooking.get(booking.id) ?? []).map((payment) => payment.status),
      ),
    }));

  const awaitingReview = input.bookings
    .filter((booking) => booking.status === "pending")
    .sort((a, b) => (a.created_at < b.created_at ? 1 : -1))
    .map((booking) => ({
      id: booking.id,
      title: booking.reference,
      detail: `${customerName(booking)} · ${serviceCategory(booking)}`,
      ...bookingLink(booking.id),
    }));

  const awaitingPayments = openPayments
    .sort((a, b) => (a.created_at < b.created_at ? 1 : -1))
    .map((payment) => {
      const booking = input.bookings.find((row) => row.id === payment.booking_id);
      const amount = `${payment.currency || "ZMW"} ${Number(payment.amount ?? 0).toLocaleString("en-GB", { minimumFractionDigits: 2, maximumFractionDigits: 2 })}`;
      return {
        id: payment.id,
        title: booking?.reference ?? "Payment",
        detail: `${amount} · ${payment.status.replaceAll("_", " ")}${payment.reference ? ` · ${payment.reference}` : ""}`,
        ...(payment.booking_id
          ? bookingLink(payment.booking_id)
          : { href: "/admin/payments" as const }),
      };
    });

  const newRequests = input.requests
    .filter((request) => request.status === "new")
    .sort((a, b) => (a.created_at < b.created_at ? 1 : -1))
    .map((request) => ({
      id: request.id,
      title: request.reference,
      detail: `${request.subject}${request.contact_name ? ` · ${request.contact_name}` : ""}`,
      href: "/admin/requests",
    }));

  const upcoming = input.bookings
    .filter((booking) => {
      if (!booking.start_date) return false;
      if (booking.status === "cancelled" || booking.status === "completed") return false;
      return booking.start_date >= bounds.today && booking.start_date <= bounds.horizonEnd;
    })
    .sort((a, b) => (a.start_date! < b.start_date! ? -1 : 1))
    .map((booking) => ({
      id: booking.id,
      title: booking.reference,
      detail: `${formatLusakaDate(booking.start_date)} · ${customerName(booking)} · ${serviceCategory(booking)}`,
      ...bookingLink(booking.id),
    }));

  const assignedVehicleIds = new Set<string>();
  for (const booking of input.bookings) {
    if (!ACTIVE_BOOKING.has(booking.status) && booking.status !== "pending") continue;
    for (const service of booking.booking_services) {
      if (service.vehicle_id) assignedVehicleIds.add(service.vehicle_id);
    }
  }
  for (const transfer of input.transfers) {
    if (transfer.vehicle_id && OPEN_TRANSFER.has(transfer.stage))
      assignedVehicleIds.add(transfer.vehicle_id);
  }
  const fleet = input.vehicles.map((vehicle) => ({
    vehicle,
    status: fleetStatus(vehicle, assignedVehicleIds.has(vehicle.id)),
  }));

  const issues: AttentionItem[] = [];
  for (const transfer of input.transfers) {
    if (transfer.driver_name || !OPEN_TRANSFER.has(transfer.stage)) continue;
    issues.push({
      id: `transfer-${transfer.id}`,
      title: transfer.flight_number || "Airport transfer",
      detail: `${transfer.airport || "Airport"} · driver not assigned`,
      ...(transfer.booking_id ? bookingLink(transfer.booking_id) : { href: "/admin/transfers" }),
    });
  }
  for (const row of fleet) {
    if (row.status !== "maintenance" && row.status !== "unavailable") continue;
    issues.push({
      id: `vehicle-${row.vehicle.id}`,
      title: row.vehicle.name,
      detail: `Vehicle is ${row.status}`,
      href: "/admin/vehicles",
    });
  }
  for (const apartment of input.apartments) {
    if (apartment.is_active) continue;
    issues.push({
      id: `apartment-${apartment.id}`,
      title: apartment.name,
      detail: apartment.hold_reason
        ? `Apartment is ${apartment.hold_reason.replaceAll("_", " ")}`
        : "Apartment is not available",
      href: "/admin/apartments",
    });
  }

  const currencies = [...new Set(openPayments.map((payment) => payment.currency || "ZMW"))];
  const outstandingCurrency = currencies.length === 1 ? currencies[0]! : "ZMW";

  return {
    bounds,
    customersTotal: customers.length,
    customersInPeriod: customers.filter((person) => inPeriod(person.created_at, bounds)).length,
    bookingsTotal: input.bookings.length,
    bookingsInPeriod: bookingsInPeriod.length,
    bookingsToday: bookingsToday.length,
    pendingInPeriod: countStatus("pending"),
    pendingOpen: input.bookings.filter((booking) => booking.status === "pending").length,
    confirmedInPeriod: countStatus("approved"),
    inProgressInPeriod: countStatus("in_progress"),
    completedInPeriod: countStatus("completed"),
    cancelledInPeriod: countStatus("cancelled"),
    paymentsTotal: input.payments.length,
    paymentsInPeriod: paymentsInPeriod.length,
    paymentsAmountInPeriod: paymentsInPeriod.reduce(
      (sum, payment) => sum + Number(payment.amount ?? 0),
      0,
    ),
    awaitingVerification: openPayments.length,
    outstandingAmount: openPayments.reduce((sum, payment) => sum + Number(payment.amount ?? 0), 0),
    outstandingCurrency,
    outstandingMixed: currencies.length > 1,
    availableVehicles: fleet.filter((row) => row.status === "available").length,
    registeredVehicles: input.vehicles.length,
    registeredApartments: input.apartments.length,
    activeApartments: input.apartments.filter((apartment) => apartment.is_active).length,
    recent,
    awaitingReview,
    awaitingPayments,
    newRequests,
    requestsInReview: input.requests.filter((request) => request.status === "in_review").length,
    upcoming,
    issues,
  };
}
