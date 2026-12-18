export const AUDIT_PAGE_SIZE = 12;

export const AUDIT_MODULES = [
  { id: "", label: "All modules" },
  { id: "bookings", label: "Bookings" },
  { id: "transfers", label: "Airport transfers" },
  { id: "cargo", label: "Cargo and logistics" },
  { id: "customers", label: "Customers" },
  { id: "support", label: "Support centre" },
  { id: "employees", label: "Employees" },
  { id: "payments", label: "Payments" },
  { id: "reports", label: "Reports" },
  { id: "notifications", label: "Notifications" },
  { id: "audit", label: "Audit exports" },
] as const;

export type AuditModule = (typeof AUDIT_MODULES)[number]["id"];

export type AuditTotals = {
  all: number;
  today: number;
  week: number;
  month: number;
  accounts: number;
  financial: number;
  administrative: number;
  security: number;
  failed: number;
};

export type AuditRow = {
  id: string;
  createdAt: string;
  actorId: string | null;
  actorEmail: string | null;
  actorRole: string | null;
  department: string | null;
  action: string;
  entityType: string | null;
  entityId: string | null;
  outcome: string;
  details: Record<string, unknown>;
};

export type AuditPayload = {
  totals: AuditTotals;
  rows: AuditRow[];
  total: number;
  truncated?: boolean;
  exportId?: string;
};

export type AuditQuery = {
  from: string;
  to: string;
  actor: string;
  role: string;
  department: string;
  action: string;
  module: string;
  reference: string;
  outcome: string;
  security: boolean;
  search: string;
  sort: "asc" | "desc";
  page: number;
};

export const EMPTY_AUDIT_QUERY: AuditQuery = {
  from: "",
  to: "",
  actor: "",
  role: "",
  department: "",
  action: "",
  module: "",
  reference: "",
  outcome: "",
  security: false,
  search: "",
  sort: "desc",
  page: 0,
};

const SECRET_KEYS = new Set([
  "password",
  "token",
  "access_token",
  "refresh_token",
  "secret",
  "api_key",
  "proof_path",
  "authorization",
  "cookie",
  "session",
  "body",
]);

export function moduleLabel(entityType: string | null) {
  if (!entityType) return "System";
  const match = AUDIT_MODULES.find((item) => item.id === entityType);
  if (match && match.id) return match.label;
  if (entityType === "bookings" || entityType === "booking_services") return "Bookings";
  if (entityType === "airport_transfers") return "Airport transfers";
  if (entityType === "cargo_orders" || entityType === "cargo_shipments")
    return "Cargo and logistics";
  if (entityType === "profiles") return "Customers";
  if (entityType === "conversations" || entityType === "messages") return "Support centre";
  if (entityType === "employee_profiles" || entityType === "user_roles") return "Employees";
  if (entityType === "payments") return "Payments";
  if (entityType === "reports") return "Reports";
  if (entityType === "notifications" || entityType === "audit_logs") return "Notifications";
  return entityType.replaceAll("_", " ");
}

export function formatAuditWhen(value: string) {
  const date = new Date(value);
  if (Number.isNaN(date.getTime())) return "";
  return new Intl.DateTimeFormat("en-GB", {
    timeZone: "Africa/Lusaka",
    day: "2-digit",
    month: "short",
    year: "numeric",
    hour: "2-digit",
    minute: "2-digit",
  }).format(date);
}

export function displayValue(value: unknown) {
  if (value == null || value === "") return "—";
  if (typeof value === "string" || typeof value === "number" || typeof value === "boolean") {
    return String(value).replaceAll("_", " ");
  }
  return JSON.stringify(value);
}

export function changedFields(details: Record<string, unknown> | null | undefined) {
  const before = recordOf(details?.before);
  const after = recordOf(details?.after);
  if (!before && !after) return [];
  const keys = new Set([...Object.keys(before ?? {}), ...Object.keys(after ?? {})]);
  return [...keys]
    .filter((key) => !SECRET_KEYS.has(key) && !["updated_at", "created_at", "id"].includes(key))
    .filter((key) => JSON.stringify(before?.[key] ?? null) !== JSON.stringify(after?.[key] ?? null))
    .map((key) => ({
      field: key.replaceAll("_", " "),
      before: displayValue(before?.[key]),
      after: displayValue(after?.[key]),
    }));
}

function recordOf(value: unknown) {
  if (!value || typeof value !== "object" || Array.isArray(value)) return null;
  return value as Record<string, unknown>;
}

export function asAuditPayload(value: unknown): AuditPayload {
  const source = recordOf(value) ?? {};
  const totals = recordOf(source.totals) ?? {};
  const rows = Array.isArray(source.rows) ? source.rows : [];
  return {
    totals: {
      all: numberOf(totals.all),
      today: numberOf(totals.today),
      week: numberOf(totals.week),
      month: numberOf(totals.month),
      accounts: numberOf(totals.accounts),
      financial: numberOf(totals.financial),
      administrative: numberOf(totals.administrative),
      security: numberOf(totals.security),
      failed: numberOf(totals.failed),
    },
    rows: rows.map((row) => {
      const item = recordOf(row) ?? {};
      return {
        id: String(item.id ?? ""),
        createdAt: String(item.createdAt ?? ""),
        actorId: item.actorId ? String(item.actorId) : null,
        actorEmail: item.actorEmail ? String(item.actorEmail) : null,
        actorRole: item.actorRole ? String(item.actorRole) : null,
        department: item.department ? String(item.department) : null,
        action: String(item.action ?? ""),
        entityType: item.entityType ? String(item.entityType) : null,
        entityId: item.entityId ? String(item.entityId) : null,
        outcome: String(item.outcome ?? "recorded"),
        details: recordOf(item.details) ?? {},
      };
    }),
    total: numberOf(source.total),
    truncated: Boolean(source.truncated),
    exportId: source.exportId ? String(source.exportId) : undefined,
  };
}

function numberOf(value: unknown) {
  const parsed = Number(value ?? 0);
  return Number.isFinite(parsed) ? parsed : 0;
}
