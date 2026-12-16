/** Map records the signed-in staff member can already read into search results. */

export const MIN_SEARCH_LENGTH = 2;

export type SearchKind = "Booking" | "Customer" | "Vehicle" | "Apartment" | "Payment";

export type SearchHit = {
  id: string;
  kind: SearchKind;
  title: string;
  detail: string;
  to:
    | "/admin/bookings"
    | "/admin/customers"
    | "/admin/vehicles"
    | "/admin/apartments"
    | "/admin/payments";
  bookingId?: string;
};

export type SearchRows = {
  bookings: { id: string; reference: string | null; title: string | null }[];
  customers: { id: string; full_name: string | null; email: string | null }[];
  vehicles: { id: string; name: string | null; registration: string | null }[];
  apartments: { id: string; name: string | null; city: string | null }[];
  payments: {
    id: string;
    reference: string | null;
    amount: number | string | null;
    currency: string | null;
    booking_id: string | null;
  }[];
};

export function searchPattern(term: string) {
  const compact = term
    .trim()
    .replace(/[%_\\,"]/g, "")
    .replace(/\s+/g, " ");
  if (compact.length < MIN_SEARCH_LENGTH) return null;
  return `%${compact}%`;
}

export function includesTerm(value: string | null | undefined, term: string) {
  const needle = term.trim().toLowerCase();
  if (needle.length < MIN_SEARCH_LENGTH || !value) return false;
  return value.toLowerCase().includes(needle);
}

export function searchHits(rows: SearchRows, term: string): SearchHit[] {
  const hits: SearchHit[] = [];

  for (const booking of rows.bookings) {
    if (!includesTerm(booking.reference, term)) continue;
    hits.push({
      id: `booking-${booking.id}`,
      kind: "Booking",
      title: booking.reference || "Booking",
      detail: booking.title || "Booking reference",
      to: "/admin/bookings",
      bookingId: booking.id,
    });
  }

  for (const customer of rows.customers) {
    const name = customer.full_name || customer.email;
    if (!includesTerm(customer.full_name, term) && !includesTerm(customer.email, term)) continue;
    hits.push({
      id: `customer-${customer.id}`,
      kind: "Customer",
      title: name || "Customer",
      detail: customer.full_name && customer.email ? customer.email : "Customer profile",
      to: "/admin/customers",
    });
  }

  for (const vehicle of rows.vehicles) {
    if (!includesTerm(vehicle.registration, term) && !includesTerm(vehicle.name, term)) continue;
    hits.push({
      id: `vehicle-${vehicle.id}`,
      kind: "Vehicle",
      title: vehicle.registration || vehicle.name || "Vehicle",
      detail: vehicle.registration ? vehicle.name || "Fleet" : "No registration",
      to: "/admin/vehicles",
    });
  }

  for (const apartment of rows.apartments) {
    if (!includesTerm(apartment.name, term)) continue;
    hits.push({
      id: `apartment-${apartment.id}`,
      kind: "Apartment",
      title: apartment.name || "Apartment",
      detail: apartment.city || "Apartment",
      to: "/admin/apartments",
    });
  }

  for (const payment of rows.payments) {
    if (!includesTerm(payment.reference, term)) continue;
    const amount = `${payment.currency || "ZMW"} ${Number(payment.amount ?? 0).toLocaleString(
      "en-GB",
      {
        minimumFractionDigits: 2,
        maximumFractionDigits: 2,
      },
    )}`;
    hits.push({
      id: `payment-${payment.id}`,
      kind: "Payment",
      title: payment.reference || "Payment",
      detail: payment.booking_id ? `${amount} · linked booking` : amount,
      to: payment.booking_id ? "/admin/bookings" : "/admin/payments",
      ...(payment.booking_id ? { bookingId: payment.booking_id } : {}),
    });
  }

  return hits;
}
