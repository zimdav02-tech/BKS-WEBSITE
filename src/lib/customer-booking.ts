export const BOOKING_KINDS = ["apartment", "vehicle", "airport_transfer"] as const;

export type BookingKind = (typeof BOOKING_KINDS)[number];

export type FieldError = { field: string; message: string };

export type BookingQuote = {
  ok: boolean;
  available: boolean;
  priced: boolean;
  rate: number | null;
  rateUnit: "night" | "day" | "hour" | "unassigned" | null;
  quantity: number | null;
  amount: number | null;
  currency: string;
  label: string | null;
  message: string | null;
};

export type BookingReceipt = {
  id: string;
  reference: string;
  totalAmount: number;
  currency: string;
  status: string;
  stage: string;
};

const DATE = /^\d{4}-\d{2}-\d{2}$/;
const DATE_TIME = /^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}$/;

export function safeReturnPath(value: string | null | undefined): string | null {
  if (!value || value.length > 300) return null;
  if (
    !value.startsWith("/") ||
    value.startsWith("//") ||
    value.includes("://") ||
    value.includes("\\")
  ) {
    return null;
  }
  const path = value.split(/[?#]/)[0] ?? "";
  const allowed =
    path === "/services" ||
    path.startsWith("/services/") ||
    path === "/portal" ||
    path.startsWith("/portal/") ||
    path === "/finance" ||
    path.startsWith("/finance/");
  return allowed ? value : null;
}

function cleanText(value: string, max: number) {
  const text = value.trim();
  if (text.length > max) return { ok: false as const, message: `Use ${max} characters or fewer` };
  return { ok: true as const, value: text };
}

function guestsOf(value: string, label: string) {
  if (!/^\d+$/.test(value.trim()))
    return { ok: false as const, message: `Enter the number of ${label}` };
  const count = Number(value);
  if (count < 1 || count > 30)
    return { ok: false as const, message: `${label} must be between 1 and 30` };
  return { ok: true as const, value: count };
}

export function validateApartment(input: {
  apartmentId: string;
  checkIn: string;
  checkOut: string;
  guests: string;
  notes: string;
}) {
  const errors: FieldError[] = [];
  if (!input.apartmentId) errors.push({ field: "apartmentId", message: "Choose an apartment" });
  if (!DATE.test(input.checkIn))
    errors.push({ field: "checkIn", message: "Choose a check-in date" });
  if (!DATE.test(input.checkOut))
    errors.push({ field: "checkOut", message: "Choose a check-out date" });
  if (DATE.test(input.checkIn) && DATE.test(input.checkOut) && input.checkOut <= input.checkIn) {
    errors.push({ field: "checkOut", message: "Check-out must be after check-in" });
  }
  const guests = guestsOf(input.guests, "guests");
  if (!guests.ok) errors.push({ field: "guests", message: guests.message });
  const notes = cleanText(input.notes, 2000);
  if (!notes.ok) errors.push({ field: "notes", message: notes.message });
  if (errors.length || !guests.ok || !notes.ok) return { ok: false as const, errors };
  return {
    ok: true as const,
    apartmentId: input.apartmentId,
    checkIn: input.checkIn,
    checkOut: input.checkOut,
    guests: guests.value,
    notes: notes.value,
  };
}

export function validateVehicle(input: {
  vehicleId: string;
  pickupAt: string;
  returnAt: string;
  pickup: string;
  notes: string;
}) {
  const errors: FieldError[] = [];
  if (!input.vehicleId) errors.push({ field: "vehicleId", message: "Choose a vehicle" });
  if (!DATE_TIME.test(input.pickupAt))
    errors.push({ field: "pickupAt", message: "Choose a pickup date and time" });
  if (!DATE_TIME.test(input.returnAt))
    errors.push({ field: "returnAt", message: "Choose a return date and time" });
  if (
    DATE_TIME.test(input.pickupAt) &&
    DATE_TIME.test(input.returnAt) &&
    input.returnAt <= input.pickupAt
  ) {
    errors.push({ field: "returnAt", message: "The return must be after the pickup" });
  }
  const pickup = cleanText(input.pickup, 200);
  if (!pickup.ok) errors.push({ field: "pickup", message: pickup.message });
  else if (!pickup.value) errors.push({ field: "pickup", message: "Enter a pickup location" });
  const notes = cleanText(input.notes, 2000);
  if (!notes.ok) errors.push({ field: "notes", message: notes.message });
  if (errors.length || !pickup.ok || !notes.ok) return { ok: false as const, errors };
  return {
    ok: true as const,
    vehicleId: input.vehicleId,
    pickupAt: input.pickupAt,
    returnAt: input.returnAt,
    pickup: pickup.value,
    notes: notes.value,
  };
}

export function validateTransfer(input: {
  vehicleId: string;
  airport: string;
  pickup: string;
  destination: string;
  pickupAt: string;
  flight: string;
  airline: string;
  passengers: string;
  notes: string;
}) {
  const errors: FieldError[] = [];
  const airport = cleanText(input.airport, 120);
  const pickup = cleanText(input.pickup, 200);
  const destination = cleanText(input.destination, 200);
  const flight = cleanText(input.flight, 40);
  const airline = cleanText(input.airline, 80);
  const notes = cleanText(input.notes, 2000);
  if (!airport.ok) errors.push({ field: "airport", message: airport.message });
  else if (!airport.value) errors.push({ field: "airport", message: "Enter the airport" });
  if (!pickup.ok) errors.push({ field: "pickup", message: pickup.message });
  else if (!pickup.value) errors.push({ field: "pickup", message: "Enter the pickup location" });
  if (!destination.ok) errors.push({ field: "destination", message: destination.message });
  else if (!destination.value)
    errors.push({ field: "destination", message: "Enter the destination" });
  if (!DATE_TIME.test(input.pickupAt)) {
    errors.push({ field: "pickupAt", message: "Choose a pickup date and time" });
  }
  if (!flight.ok) errors.push({ field: "flight", message: flight.message });
  if (!airline.ok) errors.push({ field: "airline", message: airline.message });
  const passengers = guestsOf(input.passengers, "passengers");
  if (!passengers.ok) errors.push({ field: "passengers", message: passengers.message });
  if (!notes.ok) errors.push({ field: "notes", message: notes.message });
  if (
    errors.length ||
    !airport.ok ||
    !pickup.ok ||
    !destination.ok ||
    !flight.ok ||
    !airline.ok ||
    !passengers.ok ||
    !notes.ok
  ) {
    return { ok: false as const, errors };
  }
  return {
    ok: true as const,
    vehicleId: input.vehicleId || null,
    airport: airport.value,
    pickup: pickup.value,
    destination: destination.value,
    pickupAt: input.pickupAt,
    flight: flight.value,
    airline: airline.value,
    passengers: passengers.value,
    notes: notes.value,
  };
}

function numberOrNull(value: unknown) {
  if (typeof value === "number" && Number.isFinite(value)) return value;
  if (typeof value === "string" && value.trim() && Number.isFinite(Number(value)))
    return Number(value);
  return null;
}

export function readQuote(value: unknown): BookingQuote | null {
  if (!value || typeof value !== "object") return null;
  const row = value as Record<string, unknown>;
  const unit = row.rate_unit;
  const rateUnit =
    unit === "night" || unit === "day" || unit === "hour" || unit === "unassigned" ? unit : null;
  return {
    ok: row.ok === true,
    available: row.available === true,
    priced: row.priced === true,
    rate: numberOrNull(row.rate),
    rateUnit,
    quantity: numberOrNull(row.quantity),
    amount: numberOrNull(row.amount),
    currency: typeof row.currency === "string" ? row.currency : "ZMW",
    label: typeof row.label === "string" ? row.label : null,
    message: typeof row.message === "string" && row.message.trim() ? row.message : null,
  };
}

export function readReceipt(value: unknown): BookingReceipt | null {
  if (!value || typeof value !== "object") return null;
  const row = value as Record<string, unknown>;
  const total = numberOrNull(row.total_amount);
  if (
    typeof row.id !== "string" ||
    typeof row.reference !== "string" ||
    !row.reference.startsWith("BKS-")
  ) {
    return null;
  }
  if (total == null || typeof row.status !== "string" || typeof row.stage !== "string") return null;
  return {
    id: row.id,
    reference: row.reference,
    totalAmount: total,
    currency: typeof row.currency === "string" ? row.currency : "ZMW",
    status: row.status,
    stage: row.stage,
  };
}

export function rateCaption(quote: BookingQuote) {
  if (!quote.priced || quote.rate == null || quote.quantity == null || !quote.rateUnit) return null;
  const unit = quote.rateUnit === "night" ? "night" : quote.rateUnit === "hour" ? "hour" : "day";
  return {
    rate: quote.rate,
    quantity: quote.quantity,
    unit,
    amount: quote.amount ?? 0,
    currency: quote.currency,
  };
}
