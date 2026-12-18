export const PAGE_SIZE = 8;

export const NOTIFICATION_FILTERS = [
  { id: "all", label: "All notifications" },
  { id: "unread", label: "Unread" },
  { id: "read", label: "Read" },
  { id: "booking", label: "Bookings" },
  { id: "transfer", label: "Airport Transfers" },
  { id: "cargo", label: "Cargo & Logistics" },
  { id: "payment", label: "Payments" },
  { id: "support", label: "Support Centre" },
  { id: "employee", label: "Employees" },
  { id: "announcement", label: "System Announcements" },
] as const;

export type NotificationFilter = (typeof NOTIFICATION_FILTERS)[number]["id"];

export const OPTIONAL_CATEGORIES = [
  { id: "booking", label: "Bookings" },
  { id: "transfer", label: "Airport transfers" },
  { id: "cargo", label: "Cargo and logistics" },
  { id: "support", label: "Support centre" },
  { id: "request", label: "Service requests" },
  { id: "announcement", label: "Announcements" },
  { id: "general", label: "General updates" },
] as const;

export const LOCKED_CATEGORIES = [
  { id: "payment", label: "Payments" },
  { id: "employee", label: "Account and employment" },
] as const;

export type NotificationCard = {
  id: string;
  title: string;
  description: string | null;
  category: string;
  priority: string;
  reference: string | null;
  action_url: string | null;
  is_read: boolean;
  kind: string;
  created_at: string;
  expires_at: string | null;
  created_by: string | null;
  event_key: string | null;
};

const CATEGORY_FILTERS = new Set([
  "booking",
  "transfer",
  "cargo",
  "payment",
  "support",
  "employee",
  "announcement",
]);

export function categoryForFilter(filter: NotificationFilter) {
  return CATEGORY_FILTERS.has(filter) ? filter : null;
}

export function matchesNotificationSearch(
  row: Pick<NotificationCard, "title" | "description" | "reference" | "category">,
  search: string,
) {
  const needle = search.trim().toLowerCase();
  if (!needle) return true;
  return [row.title, row.description, row.reference, row.category]
    .filter(Boolean)
    .some((value) => String(value).toLowerCase().includes(needle));
}

export function notificationVisible(
  row: NotificationCard,
  filter: NotificationFilter,
  search: string,
  now = Date.now(),
) {
  if (row.expires_at && new Date(row.expires_at).getTime() <= now) return false;
  if (filter === "unread" && row.is_read) return false;
  if (filter === "read" && !row.is_read) return false;
  const category = categoryForFilter(filter);
  if (category && row.category !== category) return false;
  return matchesNotificationSearch(row, search);
}

export function pageOf<T>(rows: T[], page: number, size = PAGE_SIZE) {
  const start = Math.max(0, page) * size;
  return rows.slice(start, start + size);
}

export function formatNotificationWhen(value: string) {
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

export function priorityLabel(priority: string) {
  if (priority === "urgent") return "Urgent";
  if (priority === "high") return "High";
  if (priority === "low") return "Low";
  return "Normal";
}

export function categoryLabel(category: string) {
  const match = NOTIFICATION_FILTERS.find((item) => item.id === category);
  if (match) return match.label;
  if (category === "request") return "Service request";
  return category.replaceAll("_", " ");
}

export function importantPriority(priority: string) {
  return priority === "high" || priority === "urgent";
}

export function safeSearch(value: string) {
  return value.replace(/[%_,]/g, " ").trim();
}
