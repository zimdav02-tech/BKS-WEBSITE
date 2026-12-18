export const ORDER_STATUSES = ["pending", "confirmed", "cancelled", "returned"] as const;
export type CargoOrderStatus = (typeof ORDER_STATUSES)[number];

export const SHIPMENT_STATUSES = [
  "pending",
  "confirmed",
  "awaiting_collection",
  "collected",
  "awaiting_dispatch",
  "dispatched",
  "in_transit",
  "out_for_delivery",
  "delivered",
  "failed_delivery",
  "returned",
  "cancelled",
] as const;
export type CargoShipmentStatus = (typeof SHIPMENT_STATUSES)[number];

const TERMINAL = new Set<CargoShipmentStatus>([
  "delivered",
  "failed_delivery",
  "returned",
  "cancelled",
]);

export const ORDER_STATUS_LABEL: Record<CargoOrderStatus, string> = {
  pending: "Pending",
  confirmed: "Confirmed",
  cancelled: "Cancelled",
  returned: "Returned",
};

export const SHIPMENT_STATUS_LABEL: Record<CargoShipmentStatus, string> = {
  pending: "Pending",
  confirmed: "Confirmed",
  awaiting_collection: "Awaiting collection",
  collected: "Collected",
  awaiting_dispatch: "Awaiting dispatch",
  dispatched: "Dispatched",
  in_transit: "In transit",
  out_for_delivery: "Out for delivery",
  delivered: "Delivered",
  failed_delivery: "Failed delivery",
  returned: "Returned",
  cancelled: "Cancelled",
};

export function isShipmentStatus(value: string | null | undefined): value is CargoShipmentStatus {
  return SHIPMENT_STATUSES.includes(value as CargoShipmentStatus);
}

export function allowedOrderTargets(status: CargoOrderStatus): CargoOrderStatus[] {
  if (status === "pending") return ["confirmed", "cancelled"];
  if (status === "confirmed") return ["cancelled"];
  return [];
}

export function allowedShipmentTargets(status: CargoShipmentStatus): CargoShipmentStatus[] {
  switch (status) {
    case "pending":
      return ["confirmed", "cancelled"];
    case "confirmed":
      return ["awaiting_collection", "cancelled"];
    case "awaiting_collection":
      return ["collected", "cancelled"];
    case "collected":
      return ["awaiting_dispatch", "cancelled"];
    case "awaiting_dispatch":
      return ["dispatched", "cancelled"];
    case "dispatched":
      return ["in_transit"];
    case "in_transit":
      return ["out_for_delivery", "failed_delivery", "returned"];
    case "out_for_delivery":
      return ["delivered", "failed_delivery", "returned"];
    case "failed_delivery":
      return ["out_for_delivery", "awaiting_dispatch", "returned", "cancelled"];
    default:
      return [];
  }
}

export function lusakaDay(value: string | null | undefined) {
  if (!value) return "";
  return new Intl.DateTimeFormat("en-CA", {
    timeZone: "Africa/Lusaka",
    year: "numeric",
    month: "2-digit",
    day: "2-digit",
  }).format(new Date(value));
}

export function inDateRange(value: string | null | undefined, from: string, to: string) {
  if (!from && !to) return true;
  const day = lusakaDay(value);
  if (!day) return false;
  if (from && day < from) return false;
  if (to && day > to) return false;
  return true;
}

export function lusakaStamp(value: string | null | undefined) {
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

export function pageOf<T>(rows: T[], page: number, size: number) {
  const pages = Math.max(1, Math.ceil(rows.length / size));
  const current = Math.min(Math.max(page, 1), pages);
  const start = (current - 1) * size;
  return { pages, current, rows: rows.slice(start, start + size) };
}

export type CargoCounts = {
  orders: number;
  pending: number;
  awaitingCollection: number;
  awaitingDispatch: number;
  active: number;
  inTransit: number;
  outForDelivery: number;
  delivered: number;
  failed: number;
  cancelled: number;
  returned: number;
};

export function countCargo(
  orders: { status: string }[],
  shipments: { status: string }[],
): CargoCounts {
  const shipmentCount = (status: CargoShipmentStatus) =>
    shipments.filter((row) => row.status === status).length;
  return {
    orders: orders.length,
    pending: orders.filter((row) => row.status === "pending").length,
    awaitingCollection: shipmentCount("awaiting_collection"),
    awaitingDispatch: shipmentCount("awaiting_dispatch"),
    active: shipments.filter((row) => !TERMINAL.has(row.status as CargoShipmentStatus)).length,
    inTransit: shipmentCount("in_transit"),
    outForDelivery: shipmentCount("out_for_delivery"),
    delivered: shipmentCount("delivered"),
    failed: shipmentCount("failed_delivery"),
    cancelled: shipmentCount("cancelled"),
    returned: shipmentCount("returned"),
  };
}

export function monthCounts(values: (string | null | undefined)[]) {
  const buckets = new Map<string, number>();
  for (const value of values) {
    const day = lusakaDay(value);
    if (!day) continue;
    const month = day.slice(0, 7);
    buckets.set(month, (buckets.get(month) ?? 0) + 1);
  }
  return [...buckets.entries()].sort(([left], [right]) => left.localeCompare(right));
}

export function verifiedRevenue(
  payments: { amount: number; currency: string | null; status: string }[],
) {
  const totals = new Map<string, number>();
  for (const payment of payments) {
    if (payment.status !== "approved") continue;
    const currency = payment.currency || "ZMW";
    totals.set(currency, (totals.get(currency) ?? 0) + Number(payment.amount ?? 0));
  }
  return [...totals.entries()];
}

export function deliveryRate(delivered: number, failed: number) {
  const attempts = delivered + failed;
  if (attempts === 0) return null;
  return Math.round((delivered / attempts) * 100);
}
