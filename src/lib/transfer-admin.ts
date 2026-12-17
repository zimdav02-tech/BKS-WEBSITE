export const TRANSFER_STATUSES = [
  "pending",
  "confirmed",
  "awaiting_assignment",
  "assigned",
  "in_progress",
  "completed",
  "cancelled",
] as const;

export type TransferStatus = (typeof TRANSFER_STATUSES)[number];

export const TRANSFER_STATUS_LABEL: Record<TransferStatus, string> = {
  pending: "Pending",
  confirmed: "Confirmed",
  awaiting_assignment: "Awaiting assignment",
  assigned: "Assigned",
  in_progress: "In progress",
  completed: "Completed",
  cancelled: "Cancelled",
};

const PROGRESS_STAGES = ["driver_en_route", "driver_waiting", "picked_up"] as const;

export type TransferSnapshot = {
  opsStatus?: string | null;
  bookingStatus?: string | null;
  stage?: string | null;
  driverName?: string | null;
  vehicleId?: string | null;
  arrivalAt?: string | null;
};

export function isTransferStatus(value: string | null | undefined): value is TransferStatus {
  return TRANSFER_STATUSES.includes(value as TransferStatus);
}

export function deriveTransferStatus(row: TransferSnapshot): TransferStatus {
  if (isTransferStatus(row.opsStatus)) return row.opsStatus;
  const booking = row.bookingStatus ?? "";
  const stage = row.stage ?? "";
  const driver = Boolean(row.driverName?.trim());
  const vehicle = Boolean(row.vehicleId);
  if (booking === "cancelled") return "cancelled";
  if (stage === "completed" || booking === "completed") return "completed";
  if (PROGRESS_STAGES.includes(stage as (typeof PROGRESS_STAGES)[number])) return "in_progress";
  if (stage === "driver_assigned" || (driver && vehicle)) return "assigned";
  if (booking === "pending") return "pending";
  if (!driver || !vehicle) return "awaiting_assignment";
  return "confirmed";
}

export function allowedStatusTargets(status: TransferStatus): TransferStatus[] {
  switch (status) {
    case "pending":
      return ["confirmed", "cancelled"];
    case "confirmed":
      return ["awaiting_assignment", "cancelled"];
    case "awaiting_assignment":
      return ["assigned", "confirmed", "cancelled"];
    case "assigned":
      return ["in_progress", "awaiting_assignment", "cancelled"];
    case "in_progress":
      return ["completed", "cancelled"];
    default:
      return [];
  }
}

export function transferInDateRange(
  arrivalAt: string | null | undefined,
  from: string,
  to: string,
) {
  if (!from && !to) return true;
  if (!arrivalAt) return false;
  const day = new Intl.DateTimeFormat("en-CA", {
    timeZone: "Africa/Lusaka",
    year: "numeric",
    month: "2-digit",
    day: "2-digit",
  }).format(new Date(arrivalAt));
  if (from && day < from) return false;
  if (to && day > to) return false;
  return true;
}

export type TransferCounts = Record<
  TransferStatus | "total" | "awaiting_driver" | "awaiting_vehicle",
  number
>;

export function countTransfers(rows: TransferSnapshot[]): TransferCounts {
  const counts: TransferCounts = {
    total: rows.length,
    pending: 0,
    confirmed: 0,
    awaiting_assignment: 0,
    assigned: 0,
    in_progress: 0,
    completed: 0,
    cancelled: 0,
    awaiting_driver: 0,
    awaiting_vehicle: 0,
  };
  for (const row of rows) {
    const status = deriveTransferStatus(row);
    counts[status] += 1;
    if (status !== "cancelled" && status !== "completed" && status !== "pending") {
      if (!row.driverName?.trim()) counts.awaiting_driver += 1;
      if (!row.vehicleId) counts.awaiting_vehicle += 1;
    }
  }
  return counts;
}

export function pageOf<T>(rows: T[], page: number, size: number) {
  const pages = Math.max(1, Math.ceil(rows.length / size));
  const current = Math.min(Math.max(page, 1), pages);
  const start = (current - 1) * size;
  return { pages, current, rows: rows.slice(start, start + size) };
}

export function detailRecord(value: unknown) {
  if (!value || typeof value !== "object" || Array.isArray(value)) return {};
  return value as Record<string, unknown>;
}

export function textDetail(details: unknown, key: string) {
  const value = detailRecord(details)[key];
  return typeof value === "string" ? value : "";
}

export function numberDetail(details: unknown, key: string) {
  const value = detailRecord(details)[key];
  return typeof value === "number" ? value : null;
}

export function lusakaDateTime(value: string | null | undefined) {
  if (!value) return "Not set";
  return new Intl.DateTimeFormat("en-GB", {
    timeZone: "Africa/Lusaka",
    day: "2-digit",
    month: "short",
    year: "numeric",
    hour: "2-digit",
    minute: "2-digit",
  }).format(new Date(value));
}

export function lusakaDate(value: string | null | undefined) {
  if (!value) return "Not set";
  return new Intl.DateTimeFormat("en-GB", {
    timeZone: "Africa/Lusaka",
    day: "2-digit",
    month: "short",
    year: "numeric",
  }).format(new Date(value));
}

export function lusakaTime(value: string | null | undefined) {
  if (!value) return "Not set";
  return new Intl.DateTimeFormat("en-GB", {
    timeZone: "Africa/Lusaka",
    hour: "2-digit",
    minute: "2-digit",
  }).format(new Date(value));
}
