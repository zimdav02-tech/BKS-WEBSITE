export const SUPPORT_STATUSES = [
  "new",
  "open",
  "assigned",
  "in_progress",
  "awaiting_customer",
  "awaiting_department",
  "escalated",
  "resolved",
  "closed",
] as const;
export type SupportStatus = (typeof SUPPORT_STATUSES)[number];

export const SUPPORT_PRIORITIES = ["low", "normal", "high", "urgent"] as const;
export type SupportPriority = (typeof SUPPORT_PRIORITIES)[number];

export const SUPPORT_CATEGORIES = [
  "General Enquiry",
  "Booking Assistance",
  "Airport Transfer",
  "Cargo & Logistics",
  "Furnished Apartments",
  "Vehicle Hire",
  "Payment Enquiry",
  "Complaint",
  "Technical Support",
  "Other",
] as const;

export const SUPPORT_STATUS_LABEL: Record<SupportStatus, string> = {
  new: "New",
  open: "Open",
  assigned: "Assigned",
  in_progress: "In progress",
  awaiting_customer: "Awaiting customer",
  awaiting_department: "Awaiting department",
  escalated: "Escalated",
  resolved: "Resolved",
  closed: "Closed",
};

const OPEN = new Set<SupportStatus>([
  "new",
  "open",
  "assigned",
  "in_progress",
  "awaiting_customer",
  "awaiting_department",
  "escalated",
]);

export function allowedSupportTargets(status: SupportStatus): SupportStatus[] {
  switch (status) {
    case "new":
      return ["open", "assigned", "closed"];
    case "open":
      return ["assigned", "in_progress", "escalated", "closed"];
    case "assigned":
      return ["in_progress", "awaiting_customer", "awaiting_department", "escalated", "closed"];
    case "in_progress":
      return ["awaiting_customer", "awaiting_department", "escalated", "resolved", "closed"];
    case "awaiting_customer":
      return ["in_progress", "escalated", "closed"];
    case "awaiting_department":
      return ["in_progress", "escalated", "closed"];
    case "escalated":
      return ["in_progress", "resolved", "closed"];
    case "resolved":
      return ["closed"];
    default:
      return [];
  }
}

export type SupportCounts = {
  total: number;
  open: number;
  fresh: number;
  unassigned: number;
  mine: number;
  awaitingStaff: number;
  awaitingCustomer: number;
  resolved: number;
  closed: number;
  escalatedComplaints: number;
  overdue: number;
};

export function countSupport(
  tickets: {
    support_status: string;
    category: string;
    assigned_to: string | null;
    due_at: string | null;
    user_id: string | null;
    last_public_sender: string | null;
  }[],
  staffId: string | null,
  now = new Date(),
): SupportCounts {
  const status = (value: string) => value as SupportStatus;
  return {
    total: tickets.length,
    open: tickets.filter((row) => OPEN.has(status(row.support_status))).length,
    fresh: tickets.filter((row) => row.support_status === "new").length,
    unassigned: tickets.filter((row) => !row.assigned_to && OPEN.has(status(row.support_status)))
      .length,
    mine: tickets.filter((row) => staffId !== null && row.assigned_to === staffId).length,
    awaitingStaff: tickets.filter((row) => {
      return (
        OPEN.has(status(row.support_status)) &&
        (row.last_public_sender === null || row.last_public_sender === row.user_id)
      );
    }).length,
    awaitingCustomer: tickets.filter((row) => row.support_status === "awaiting_customer").length,
    resolved: tickets.filter((row) => row.support_status === "resolved").length,
    closed: tickets.filter((row) => row.support_status === "closed").length,
    escalatedComplaints: tickets.filter(
      (row) => row.category === "Complaint" && row.support_status === "escalated",
    ).length,
    overdue: tickets.filter(
      (row) =>
        Boolean(row.due_at) &&
        new Date(row.due_at as string).getTime() < now.getTime() &&
        OPEN.has(status(row.support_status)),
    ).length,
  };
}
