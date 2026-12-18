export const CUSTOMER_STATUSES = ["active", "suspended", "anonymised"] as const;
export type CustomerStatus = (typeof CUSTOMER_STATUSES)[number];

export const CUSTOMER_STATUS_LABEL: Record<CustomerStatus, string> = {
  active: "Active",
  suspended: "Suspended",
  anonymised: "Removed",
};

export type CustomerRow = {
  id: string;
  full_name: string | null;
  email: string;
  phone: string | null;
  status: string;
  created_at: string;
  booking_count: number;
  latest_booking_at: string | null;
  active_bookings: number;
  completed_bookings: number;
  pending_bookings: number;
};

export function countCustomers(rows: CustomerRow[], now = new Date()) {
  const recentCutoff = now.getTime() - 30 * 24 * 60 * 60 * 1000;
  return {
    total: rows.length,
    active: rows.filter((row) => row.status === "active").length,
    suspended: rows.filter((row) => row.status === "suspended").length,
    recent: rows.filter((row) => new Date(row.created_at).getTime() >= recentCutoff).length,
    withActive: rows.filter((row) => row.active_bookings > 0).length,
    withCompleted: rows.filter((row) => row.completed_bookings > 0).length,
    withPending: rows.filter((row) => row.pending_bookings > 0).length,
  };
}

export function verifiedPaymentTotal(payments: { amount: number; status: string }[]) {
  return payments
    .filter((payment) => payment.status === "approved")
    .reduce((sum, payment) => sum + Number(payment.amount ?? 0), 0);
}

export function customerCsv(rows: CustomerRow[]) {
  const header = [
    "Customer ID",
    "Full name",
    "Email",
    "Phone",
    "Status",
    "Created",
    "Bookings",
    "Latest booking",
  ];
  const lines = rows.map((row) => [
    row.id,
    row.full_name ?? "",
    row.email,
    row.phone ?? "",
    row.status,
    row.created_at,
    String(row.booking_count),
    row.latest_booking_at ?? "",
  ]);
  return [header, ...lines]
    .map((line) => line.map((value) => `"${value.replaceAll('"', '""')}"`).join(","))
    .join("\n");
}
