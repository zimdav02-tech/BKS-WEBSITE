export const REPORT_ZONE = "Africa/Lusaka";

const DEPARTMENT_LABEL: Record<string, string> = {
  administration: "Administration",
  operations: "Operations",
  finance: "Finance",
  support: "Customer Support",
  housekeeping: "Housekeeping",
};

export const REPORT_SECTIONS = [
  { id: "executive", title: "Executive performance" },
  { id: "finance", title: "Financial report" },
  { id: "bookings", title: "Booking report" },
  { id: "transfers", title: "Airport transfer report" },
  { id: "cargo", title: "Cargo and logistics report" },
  { id: "customers", title: "Customer report" },
  { id: "employees", title: "Employee and department report" },
  { id: "support", title: "Support Centre report" },
] as const;

export type ReportSectionId = (typeof REPORT_SECTIONS)[number]["id"];

export const REPORT_PRESETS = [
  { id: "today", label: "Today" },
  { id: "week", label: "This week" },
  { id: "month", label: "This month" },
  { id: "quarter", label: "This quarter" },
  { id: "year", label: "This year" },
  { id: "custom", label: "Custom range" },
] as const;

export type ReportPreset = (typeof REPORT_PRESETS)[number]["id"];

export const SERVICE_CATEGORY_LABEL: Record<string, string> = {
  apartment: "Furnished apartments",
  vehicle: "Car hire",
  airport_transfer: "Airport transfers",
  tour: "Travel and tours",
  cargo: "Cargo",
  logistics: "Logistics",
  get_cash: "BKS Get Cash",
  construction: "Construction",
  property: "Real estate",
  mixed: "Mixed services",
  unallocated: "Not linked to a booking",
  unassigned: "Unassigned",
};

export const STATUS_FILTERS = [
  "pending",
  "approved",
  "in_progress",
  "completed",
  "cancelled",
  "under_review",
  "rejected",
  "refunded",
  "confirmed",
  "assigned",
  "escalated",
  "resolved",
  "closed",
  "delivered",
  "awaiting_collection",
  "failed_delivery",
  "returned",
] as const;

export function num(value: unknown) {
  if (value == null || value === "") return 0;
  const parsed = typeof value === "number" ? value : Number(value);
  return Number.isFinite(parsed) ? parsed : 0;
}

export function numOrNull(value: unknown) {
  if (value == null || value === "") return null;
  const parsed = typeof value === "number" ? value : Number(value);
  return Number.isFinite(parsed) ? parsed : null;
}

export function lusakaDate(now = new Date()) {
  return new Intl.DateTimeFormat("en-CA", {
    timeZone: REPORT_ZONE,
    year: "numeric",
    month: "2-digit",
    day: "2-digit",
  }).format(now);
}

export function lusakaGeneratedAt(now = new Date()) {
  return `${new Intl.DateTimeFormat("en-GB", {
    timeZone: REPORT_ZONE,
    day: "2-digit",
    month: "short",
    year: "numeric",
    hour: "2-digit",
    minute: "2-digit",
  }).format(now)} CAT`;
}

function shiftDate(iso: string, days: number) {
  const [year, month, day] = iso.split("-").map(Number);
  const date = new Date(Date.UTC(year, month - 1, day));
  date.setUTCDate(date.getUTCDate() + days);
  return date.toISOString().slice(0, 10);
}

export function reportPresetRange(
  preset: ReportPreset,
  now = new Date(),
  custom?: { from: string; to: string },
) {
  const today = lusakaDate(now);
  if (preset === "today") return { from: today, to: today };
  if (preset === "week") {
    const [year, month, day] = today.split("-").map(Number);
    const weekday = new Date(Date.UTC(year, month - 1, day)).getUTCDay();
    const mondayOffset = weekday === 0 ? -6 : 1 - weekday;
    return { from: shiftDate(today, mondayOffset), to: today };
  }
  if (preset === "month") return { from: `${today.slice(0, 8)}01`, to: today };
  if (preset === "quarter") {
    const month = Number(today.slice(5, 7));
    const startMonth = Math.floor((month - 1) / 3) * 3 + 1;
    return { from: `${today.slice(0, 4)}-${String(startMonth).padStart(2, "0")}-01`, to: today };
  }
  if (preset === "year") return { from: `${today.slice(0, 4)}-01-01`, to: today };
  return { from: custom?.from || today, to: custom?.to || today };
}

export function periodChange(current: number, previous: number | null | undefined) {
  if (previous == null) return "No earlier period to compare";
  if (previous === 0) {
    return current === 0 ? "Same as the previous period" : "No earlier activity to compare";
  }
  const change = Math.round(((current - previous) / previous) * 100);
  if (change === 0) return "Same as the previous period";
  return `${change > 0 ? "Up" : "Down"} ${Math.abs(change)}% on the previous period`;
}

export function reportMoney(amount: number, currency = "ZMW") {
  const sign = amount < 0 ? "-" : "";
  const [whole, fraction] = Math.abs(amount).toFixed(2).split(".");
  const grouped = whole.replace(/\B(?=(\d{3})+(?!\d))/g, ",");
  return `${currency} ${sign}${grouped}.${fraction}`;
}

export function labelFor(value: string) {
  return (
    SERVICE_CATEGORY_LABEL[value] ??
    DEPARTMENT_LABEL[value] ??
    value.replaceAll("_", " ").replace(/\b\w/g, (letter) => letter.toUpperCase())
  );
}

export function formatPeriod(from?: string | null, to?: string | null) {
  if (!from && !to) return "All dates (Africa/Lusaka)";
  if (from && to) return `${from} to ${to} (Africa/Lusaka)`;
  if (from) return `From ${from} (Africa/Lusaka)`;
  return `Until ${to} (Africa/Lusaka)`;
}

type MoneyRow = { currency?: string; verified?: unknown; pending?: unknown; refunded?: unknown };
type NamedAmount = { currency?: string; label?: string; amount?: unknown; bookings?: unknown };

export type ReportPayload = {
  allowed?: string[];
  appliedDepartment?: string | null;
  lockedDepartment?: boolean;
  period?: { from?: string | null; to?: string | null };
  previousPeriod?: { from?: string | null; to?: string | null } | null;
  generatedAt?: string;
  currencyNote?: string;
  activity?: unknown;
  executive?: Record<string, unknown> | null;
  finance?: Record<string, unknown> | null;
  bookings?: Record<string, unknown> | null;
  transfers?: Record<string, unknown> | null;
  cargo?: Record<string, unknown> | null;
  customers?: Record<string, unknown> | null;
  employees?: Record<string, unknown> | null;
  support?: Record<string, unknown> | null;
};

export type ReportDocument = {
  title: string;
  period: string;
  filters: string;
  generatedAt: string;
  currencyNote: string;
  summary: { label: string; value: string }[];
  columns: string[];
  rows: string[][];
};

function rowsOf(value: unknown) {
  return Array.isArray(value) ? (value as Record<string, unknown>[]) : [];
}

function amountLines(rows: unknown, fallback: unknown, label: string) {
  const list = rowsOf(rows);
  if (list.length) {
    return list.map((row) => {
      const currency = String(row.currency ?? "ZMW");
      return { label: `${label} (${currency})`, value: reportMoney(num(row.amount), currency) };
    });
  }
  if (fallback == null || fallback === "") return [{ label, value: "None in this period" }];
  return [{ label, value: reportMoney(num(fallback)) }];
}

function moneyLines(rows: MoneyRow[], field: keyof MoneyRow, label: string) {
  const lines = rows
    .map((row) => ({
      currency: String(row.currency ?? "ZMW"),
      amount: num(row[field]),
    }))
    .filter((row) => row.amount !== 0 || rows.length === 1);
  if (!lines.length) return [{ label, value: "None in this period" }];
  return lines.map((row) => ({
    label: `${label} (${row.currency})`,
    value: reportMoney(row.amount, row.currency),
  }));
}

function previousVerified(report: ReportPayload, currency: string) {
  const rows = rowsOf(report.finance?.previousByCurrency) as MoneyRow[];
  const match = rows.find((row) => row.currency === currency);
  return match ? num(match.verified) : 0;
}

export function reportFiltersText(report: ReportPayload, category: string, status: string) {
  const department = report.appliedDepartment
    ? labelFor(report.appliedDepartment)
    : "All departments";
  const service = category ? labelFor(category) : "All service categories";
  const recordStatus = status ? labelFor(status) : "All statuses";
  return `Department: ${department}. Service category: ${service}. Status: ${recordStatus}.`;
}

function detailTable(
  records: Record<string, unknown>[],
  columns: { key: string; label: string }[],
) {
  return {
    columns: columns.map((column) => column.label),
    rows: records.map((record) => columns.map((column) => String(record[column.key] ?? ""))),
  };
}

export function buildReportDocument(
  report: ReportPayload,
  section: ReportSectionId,
  generatedAt: string,
  category = "",
  status = "",
): ReportDocument {
  const title = REPORT_SECTIONS.find((item) => item.id === section)?.title ?? "Report";
  const base = {
    title,
    period: formatPeriod(report.period?.from, report.period?.to),
    filters: reportFiltersText(report, category, status),
    generatedAt,
    currencyNote: String(report.currencyNote ?? "Amounts stay in their recorded currency."),
    columns: [] as string[],
    rows: [] as string[][],
  };

  if (section === "executive") {
    const executive = report.executive ?? {};
    const summary = [
      ["Bookings", executive.bookings],
      ["Confirmed bookings", executive.confirmed],
      ["Pending bookings", executive.pending],
      ["Completed bookings", executive.completed],
      ["Cancelled bookings", executive.cancelled],
      ["Airport transfers", executive.transfers],
      ["Cargo orders", executive.cargoOrders],
      ["Registered customers", executive.customers],
      ["Approved employees", executive.approvedEmployees],
      ["Operational activity", executive.activity],
    ]
      .filter((item) => item[1] != null)
      .map(([label, value]) => ({ label: String(label), value: String(num(value)) }));
    const departments = rowsOf(executive.departments);
    const table = detailTable(departments, [
      { key: "department", label: "Department" },
      { key: "bookings", label: "Bookings" },
      { key: "transfers", label: "Transfers" },
      { key: "cargoOrders", label: "Cargo orders" },
      { key: "openTickets", label: "Open tickets" },
    ]);
    return { ...base, summary, ...table };
  }

  if (section === "finance") {
    const finance = report.finance ?? {};
    const currencies = rowsOf(finance.byCurrency) as MoneyRow[];
    const summary = [
      ...moneyLines(currencies, "verified", "Verified payments received"),
      ...moneyLines(currencies, "pending", "Pending payments"),
      ...moneyLines(currencies, "refunded", "Refunded amounts"),
      ...amountLines(finance.quotedByCurrency, finance.quoted, "Quoted booking value"),
      ...amountLines(
        finance.outstandingByCurrency,
        finance.outstanding,
        "Outstanding on those bookings",
      ),
    ];
    const table = detailTable(rowsOf(finance.rows), [
      { key: "recordedOn", label: "Recorded" },
      { key: "reference", label: "Reference" },
      { key: "customer", label: "Customer" },
      { key: "bookingReference", label: "Booking" },
      { key: "status", label: "Status" },
      { key: "currency", label: "Currency" },
      { key: "amount", label: "Amount" },
    ]);
    return { ...base, summary, ...table };
  }

  if (section === "bookings") {
    const bookings = report.bookings ?? {};
    const summary = [
      { label: "Bookings", value: String(num(bookings.total)) },
      { label: "Confirmed", value: String(num(bookings.confirmed)) },
      { label: "Pending", value: String(num(bookings.pending)) },
      { label: "Completed", value: String(num(bookings.completed)) },
      { label: "Cancelled", value: String(num(bookings.cancelled)) },
      {
        label: "Compared with the previous period",
        value: periodChange(num(bookings.total), numOrNull(bookings.previousTotal)),
      },
    ];
    const table = detailTable(rowsOf(bookings.rows), [
      { key: "openedOn", label: "Opened" },
      { key: "reference", label: "Reference" },
      { key: "customer", label: "Customer" },
      { key: "services", label: "Services" },
      { key: "status", label: "Status" },
      { key: "currency", label: "Currency" },
      { key: "quotedAmount", label: "Quoted amount" },
    ]);
    return { ...base, summary, ...table };
  }

  if (section === "transfers") {
    const transfers = report.transfers ?? {};
    const summary = [
      { label: "Transfers", value: String(num(transfers.total)) },
      { label: "Pending", value: String(num(transfers.pending)) },
      { label: "Confirmed", value: String(num(transfers.confirmed)) },
      { label: "Completed", value: String(num(transfers.completed)) },
      { label: "Cancelled", value: String(num(transfers.cancelled)) },
      { label: "With a driver", value: String(num(transfers.withDriver)) },
      { label: "With a vehicle", value: String(num(transfers.withVehicle)) },
    ];
    const table = detailTable(rowsOf(transfers.rows), [
      { key: "openedOn", label: "Opened" },
      { key: "flight", label: "Flight" },
      { key: "airport", label: "Airport" },
      { key: "pickup", label: "Pickup" },
      { key: "status", label: "Status" },
      { key: "driver", label: "Driver" },
      { key: "vehicle", label: "Vehicle" },
    ]);
    return { ...base, summary, ...table };
  }

  if (section === "cargo") {
    const cargo = report.cargo ?? {};
    const summary = [
      { label: "Cargo orders", value: String(num(cargo.orders)) },
      { label: "Awaiting collection", value: String(num(cargo.awaitingCollection)) },
      { label: "Shipments in transit", value: String(num(cargo.inTransit)) },
      { label: "Delivered shipments", value: String(num(cargo.delivered)) },
      { label: "Failed or returned shipments", value: String(num(cargo.failedOrReturned)) },
    ];
    const table = detailTable(rowsOf(cargo.rows), [
      { key: "openedOn", label: "Opened" },
      { key: "reference", label: "Reference" },
      { key: "orderStatus", label: "Order status" },
      { key: "shipmentStatus", label: "Shipment status" },
      { key: "packages", label: "Packages" },
    ]);
    return { ...base, summary, ...table };
  }

  if (section === "customers") {
    const customers = report.customers ?? {};
    const summary = [
      { label: "Registered customers", value: String(num(customers.registered)) },
      { label: "New registrations", value: String(num(customers.newRegistrations)) },
      { label: "Active in this period", value: String(num(customers.activeInPeriod)) },
    ];
    const table = detailTable(rowsOf(customers.rows), [
      { key: "registeredOn", label: "Registered" },
      { key: "customer", label: "Customer" },
      { key: "status", label: "Status" },
      { key: "bookingsInPeriod", label: "Bookings in period" },
    ]);
    return { ...base, summary, ...table };
  }

  if (section === "employees") {
    const employees = report.employees ?? {};
    const summary = [
      { label: "Approved employees", value: String(num(employees.approved)) },
      { label: "Pending employees", value: String(num(employees.pending)) },
      { label: "Suspended employees", value: String(num(employees.suspended)) },
      { label: "New in this period", value: String(num(employees.newInPeriod)) },
    ];
    const people = rowsOf(employees.rows);
    const table = people.length
      ? detailTable(people, [
          { key: "employee", label: "Employee" },
          { key: "reference", label: "Reference" },
          { key: "department", label: "Department" },
          { key: "role", label: "Role" },
          { key: "jobTitle", label: "Position" },
          { key: "status", label: "Status" },
        ])
      : detailTable(rowsOf(employees.byDepartment), [
          { key: "department", label: "Department" },
          { key: "approved", label: "Approved" },
          { key: "pending", label: "Pending" },
          { key: "total", label: "Total" },
        ]);
    return { ...base, summary, ...table };
  }

  const support = report.support ?? {};
  const average = numOrNull(support.averageResolutionHours);
  const summary = [
    { label: "Support tickets", value: String(num(support.total)) },
    { label: "Open tickets", value: String(num(support.open)) },
    { label: "Resolved tickets", value: String(num(support.resolved)) },
    { label: "Escalated tickets", value: String(num(support.escalated)) },
    {
      label: "Average resolution time",
      value: average == null ? "Not available for this period" : `${average} hours`,
    },
    { label: "Support service requests", value: String(num(support.serviceRequests)) },
  ];
  const table = detailTable(rowsOf(support.rows), [
    { key: "openedOn", label: "Opened" },
    { key: "reference", label: "Reference" },
    { key: "subject", label: "Subject" },
    { key: "category", label: "Category" },
    { key: "department", label: "Department" },
    { key: "status", label: "Status" },
    { key: "priority", label: "Priority" },
  ]);
  return { ...base, summary, ...table };
}

export function verifiedAmounts(report: ReportPayload) {
  return (rowsOf(report.finance?.byCurrency) as MoneyRow[]).map((row) => ({
    currency: String(row.currency ?? "ZMW"),
    verified: num(row.verified),
    pending: num(row.pending),
    refunded: num(row.refunded),
    previous: previousVerified(report, String(row.currency ?? "ZMW")),
  }));
}

export function groupedAmounts(value: unknown) {
  return (rowsOf(value) as NamedAmount[]).map((row) => ({
    label: labelFor(String(row.label ?? "unallocated")),
    currency: String(row.currency ?? ""),
    amount: num(row.amount),
    bookings: num(row.bookings),
  }));
}
