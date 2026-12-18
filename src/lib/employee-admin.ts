export const EMPLOYEE_STATUSES = ["pending", "approved", "rejected", "suspended"] as const;
export type EmployeeStatus = (typeof EMPLOYEE_STATUSES)[number];

export const EMPLOYEE_STATUS_LABEL: Record<EmployeeStatus, string> = {
  pending: "Pending approval",
  approved: "Approved",
  rejected: "Rejected",
  suspended: "Suspended",
};

export const DEPARTMENT_LABEL: Record<string, string> = {
  administration: "Administration",
  operations: "Operations",
  finance: "Finance",
  support: "Customer Support",
  housekeeping: "Housekeeping",
};

export const ASSIGNABLE_ROLES = [
  "admin",
  "manager",
  "finance",
  "operations",
  "support",
  "driver",
  "housekeeping",
] as const;

export function roleFitsDepartment(role: string, department: string) {
  if (role === "admin") return department === "administration";
  if (role === "finance") return department === "finance";
  if (role === "support") return department === "support";
  if (role === "housekeeping") return department === "housekeeping";
  if (role === "operations" || role === "driver") return department === "operations";
  if (role === "manager")
    return ["finance", "operations", "support", "housekeeping"].includes(department);
  return false;
}

export type EmployeeCountRow = {
  user_id: string;
  employment_status: string;
  department: string | null;
  roles: string[];
  requested_role: string | null;
};

export function countEmployees(rows: EmployeeCountRow[]) {
  const people = new Map(rows.map((row) => [row.user_id, row]));
  const unique = [...people.values()];
  const byDepartment = new Map<string, number>();
  const byRole = new Map<string, number>();
  for (const row of unique) {
    const department = row.department ?? "unassigned";
    byDepartment.set(department, (byDepartment.get(department) ?? 0) + 1);
    const roles = row.roles.filter((role) => role !== "customer");
    const shown = roles.length > 0 ? roles : row.requested_role ? [row.requested_role] : [];
    for (const role of new Set(shown)) byRole.set(role, (byRole.get(role) ?? 0) + 1);
  }
  return {
    total: unique.length,
    approved: unique.filter((row) => row.employment_status === "approved").length,
    pending: unique.filter((row) => row.employment_status === "pending").length,
    suspended: unique.filter((row) => row.employment_status === "suspended").length,
    rejected: unique.filter((row) => row.employment_status === "rejected").length,
    departments: byDepartment.size,
    byDepartment: [...byDepartment.entries()],
    byRole: [...byRole.entries()],
  };
}
