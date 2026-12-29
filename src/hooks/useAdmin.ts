import { useEffect, useState } from "react";
import { supabase } from "@/integrations/supabase/client";
import type { Database } from "@/integrations/supabase/types";
import { canAccessConsole, canAccessFinancePortal, isFinancePortalOnly } from "@/lib/access";

export type AppRole = Database["public"]["Enums"]["app_role"];

export const STAFF_ROLES: AppRole[] = [
  "super_admin",
  "admin",
  "manager",
  "support",
  "finance",
  "operations",
];

export type EmploymentStatus = "pending" | "approved" | "rejected" | "suspended";

export type StaffAccess = {
  roles: AppRole[];
  isStaff: boolean;
  isSuperAdmin: boolean;
  isFinanceAdmin: boolean;
  employmentStatus: EmploymentStatus | null;
  department: string | null;
};

export function destinationForAccess(access: StaffAccess): "/admin" | "/portal" | "/finance" {
  if (access.isFinanceAdmin && !access.isSuperAdmin) return "/finance";
  return access.isStaff ? "/admin" : "/portal";
}

/**
 * Claims the designated Super Admin role if the signed-in auth email matches,
 * then reads user_roles. Safe for normal customers: the RPC is a no-op for
 * every other account.
 */
export async function loadMyStaffAccess(): Promise<StaffAccess> {
  const { data: auth } = await supabase.auth.getUser();
  if (!auth.user) {
    return {
      roles: [],
      isStaff: false,
      isSuperAdmin: false,
      isFinanceAdmin: false,
      employmentStatus: null,
      department: null,
    };
  }

  const { error: claimError } = await supabase.rpc("ensure_designated_super_admin");
  if (claimError) {
    console.warn("ensure_designated_super_admin:", claimError.message);
  }
  const { error: financeClaimError } = await supabase.rpc("ensure_designated_finance_admin");
  if (financeClaimError) {
    console.warn("ensure_designated_finance_admin:", financeClaimError.message);
  }

  const { data, error } = await supabase
    .from("user_roles")
    .select("role")
    .eq("user_id", auth.user.id);
  if (error) {
    console.error("user_roles:", error.message);
  }

  const roles = (data ?? []).map((row) => row.role as AppRole);
  const employment = await supabase
    .from("employee_profiles")
    .select("employment_status, department")
    .eq("user_id", auth.user.id)
    .maybeSingle();
  const employmentMissing =
    !!employment.error && /employee_profiles|schema cache|PGRST/i.test(employment.error.message);
  const employmentStatus = employmentMissing
    ? null
    : ((employment.data?.employment_status as EmploymentStatus | undefined) ?? null);
  return {
    roles,
    isStaff: canAccessConsole(roles, employmentStatus),
    isSuperAdmin: roles.includes("super_admin"),
    isFinanceAdmin: isFinancePortalOnly(roles) || canAccessFinancePortal(roles),
    employmentStatus,
    department: employmentMissing ? null : (employment.data?.department ?? null),
  };
}

export function useMyRoles() {
  const [access, setAccess] = useState<StaffAccess | null>(null);

  useEffect(() => {
    let active = true;
    (async () => {
      const next = await loadMyStaffAccess();
      if (active) setAccess(next);
    })();
    return () => {
      active = false;
    };
  }, []);

  return {
    roles: access?.roles ?? null,
    loading: access === null,
    isSuperAdmin: !!access?.isSuperAdmin,
    isFinanceAdmin: !!access?.isFinanceAdmin,
    isStaff: !!access?.isStaff,
    employmentStatus: access?.employmentStatus ?? null,
    department: access?.department ?? null,
  };
}
