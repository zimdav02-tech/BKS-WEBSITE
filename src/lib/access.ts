import type { Database } from "@/integrations/supabase/types";

export type AppRole = Database["public"]["Enums"]["app_role"];

export const CONSOLE_ROLES = [
  "super_admin",
  "admin",
  "manager",
  "finance",
  "operations",
  "support",
] as const satisfies readonly AppRole[];

const FULL_CONSOLE = new Set<AppRole>(["super_admin", "admin"]);

const NAV_ROLES: Record<string, readonly AppRole[]> = {
  "/admin": CONSOLE_ROLES,
  "/admin/operations": ["super_admin", "admin", "manager", "operations"],
  "/admin/executive": ["super_admin", "admin", "manager", "finance"],
  "/admin/bookings": CONSOLE_ROLES,
  "/admin/apartments": ["super_admin", "admin", "manager", "operations"],
  "/admin/vehicles": ["super_admin", "admin", "manager", "operations"],
  "/admin/transfers": ["super_admin", "admin", "manager", "operations", "support", "finance"],
  "/admin/calendar": ["super_admin", "admin", "manager", "operations"],
  "/admin/real-estate": ["super_admin", "admin", "manager", "operations"],
  "/admin/construction": ["super_admin", "admin", "manager", "operations"],
  "/admin/logistics": ["super_admin", "admin", "manager", "operations", "support", "finance"],
  "/admin/get-cash": ["super_admin", "admin", "finance"],
  "/admin/customers": CONSOLE_ROLES,
  "/admin/payments": ["super_admin", "admin", "finance", "manager"],
  "/admin/support": ["super_admin", "admin", "manager", "operations", "support", "finance"],
  "/admin/employees": ["super_admin", "admin", "manager"],
  "/admin/reports": ["super_admin", "admin", "manager", "finance", "operations", "support"],
  "/admin/cms": ["super_admin", "admin"],
  "/admin/notifications": ["super_admin", "admin", "support", "operations", "manager", "finance"],
  "/admin/audit-logs": ["super_admin", "admin", "finance"],
  "/admin/security": ["super_admin", "admin"],
  "/admin/settings": ["super_admin"],
};

export function hasAnyRole(
  roles: readonly AppRole[] | null | undefined,
  allowed: readonly AppRole[],
) {
  return (roles ?? []).some((role) => allowed.includes(role));
}

export function employmentBlocksStaff(status: string | null | undefined) {
  return status === "pending" || status === "rejected" || status === "suspended";
}

export function canAccessConsole(
  roles: readonly AppRole[] | null | undefined,
  status?: string | null,
) {
  return hasAnyRole(roles, CONSOLE_ROLES) && !employmentBlocksStaff(status);
}

export function canAccessFinancePortal(roles: readonly AppRole[] | null | undefined) {
  return hasAnyRole(roles, ["finance_admin", "super_admin"]);
}

export function isFinancePortalOnly(roles: readonly AppRole[] | null | undefined) {
  return hasAnyRole(roles, ["finance_admin"]) && !hasAnyRole(roles, ["super_admin"]);
}

export function canVerifyPayments(roles: readonly AppRole[] | null | undefined) {
  return hasAnyRole(roles, ["super_admin", "admin", "finance"]);
}

export function canManageBookings(roles: readonly AppRole[] | null | undefined) {
  return hasAnyRole(roles, ["super_admin", "admin", "manager", "operations"]);
}

export function canAddBookingNote(roles: readonly AppRole[] | null | undefined) {
  return hasAnyRole(roles, ["super_admin", "admin", "manager", "operations", "support"]);
}

export function canReviewEmployees(roles: readonly AppRole[] | null | undefined) {
  return hasAnyRole(roles, ["super_admin", "admin"]);
}

export function canViewEmployeeDirectory(roles: readonly AppRole[] | null | undefined) {
  return hasAnyRole(roles, ["super_admin", "admin", "manager"]);
}

export function canViewReports(roles: readonly AppRole[] | null | undefined) {
  return hasAnyRole(roles, ["super_admin", "admin", "manager", "finance", "operations", "support"]);
}

export function canPublishAnnouncements(roles: readonly AppRole[] | null | undefined) {
  return hasAnyRole(roles, ["super_admin", "admin", "manager"]);
}

export function canBroadcastAnnouncements(roles: readonly AppRole[] | null | undefined) {
  return hasAnyRole(roles, ["super_admin", "admin"]);
}

export function canManageTransfers(roles: readonly AppRole[] | null | undefined) {
  return hasAnyRole(roles, ["super_admin", "admin", "manager", "operations"]);
}

export function canDeleteTransfers(roles: readonly AppRole[] | null | undefined) {
  return hasAnyRole(roles, ["super_admin", "admin"]);
}

export function canSeeTransferPayments(roles: readonly AppRole[] | null | undefined) {
  return hasAnyRole(roles, ["super_admin", "admin", "finance", "manager"]);
}

export function canManageCargo(roles: readonly AppRole[] | null | undefined) {
  return hasAnyRole(roles, ["super_admin", "admin", "manager", "operations"]);
}

export function canDeleteCargo(roles: readonly AppRole[] | null | undefined) {
  return hasAnyRole(roles, ["super_admin", "admin"]);
}

export function canSeeCargoPayments(roles: readonly AppRole[] | null | undefined) {
  return hasAnyRole(roles, ["super_admin", "admin", "finance", "manager"]);
}

export function canManageCustomerAccounts(roles: readonly AppRole[] | null | undefined) {
  return hasAnyRole(roles, ["super_admin"]);
}

export function canSeeCustomerPayments(roles: readonly AppRole[] | null | undefined) {
  return hasAnyRole(roles, ["super_admin", "admin", "finance", "manager"]);
}

export function canSeeCustomerSupport(roles: readonly AppRole[] | null | undefined) {
  return hasAnyRole(roles, ["super_admin", "admin", "manager", "operations", "support"]);
}

export function canHandleSupport(roles: readonly AppRole[] | null | undefined) {
  return hasAnyRole(roles, ["super_admin", "admin", "manager", "support"]);
}

export function canAssignSupport(roles: readonly AppRole[] | null | undefined) {
  return hasAnyRole(roles, ["super_admin", "admin", "manager"]);
}

export function canManageServiceRequests(roles: readonly AppRole[] | null | undefined) {
  return hasAnyRole(roles, ["super_admin", "admin", "manager", "operations"]);
}

export function canAssignWork(roles: readonly AppRole[] | null | undefined) {
  return hasAnyRole(roles, ["super_admin", "admin", "manager", "operations"]);
}

export function isFieldRole(roles: readonly AppRole[] | null | undefined) {
  return hasAnyRole(roles, ["driver", "housekeeping"]) && !canAccessConsole(roles);
}

export function navItemVisible(path: string, roles: readonly AppRole[] | null | undefined) {
  if (hasAnyRole(roles, [...FULL_CONSOLE])) return true;
  const allowed = NAV_ROLES[path];
  if (!allowed) return false;
  return hasAnyRole(roles, allowed);
}
