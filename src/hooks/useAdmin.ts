import { useEffect, useState } from "react";
import { supabase } from "@/integrations/supabase/client";
import type { Database } from "@/integrations/supabase/types";
import { canAccessConsole, isFinancePortalOnly } from "@/lib/access";
import { FINANCE_EMAIL } from "@/lib/finance";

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
  financeAccessDenied: boolean;
  financeAccessPending: boolean;
  employmentStatus: EmploymentStatus | null;
  department: string | null;
};

const emptyAccess = (): StaffAccess => ({
  roles: [],
  isStaff: false,
  isSuperAdmin: false,
  isFinanceAdmin: false,
  financeAccessDenied: false,
  financeAccessPending: false,
  employmentStatus: null,
  department: null,
});

function wait(ms: number) {
  return new Promise((resolve) => setTimeout(resolve, ms));
}

async function signedInUser() {
  for (let attempt = 0; attempt < 8; attempt += 1) {
    const { data, error } = await supabase.auth.getUser();
    if (data.user) return data.user;
    const { data: sessionData } = await supabase.auth.getSession();
    if (!sessionData.session && !error && attempt > 1) return null;
    await wait(120 * (attempt + 1));
  }
  const { data } = await supabase.auth.getUser();
  return data.user ?? null;
}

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
  let user = await signedInUser();
  if (!user) return emptyAccess();
  if (user.email?.toLowerCase() === FINANCE_EMAIL && !user.email_confirmed_at) {
    for (let attempt = 0; attempt < 4 && !user.email_confirmed_at; attempt += 1) {
      await wait(150 * (attempt + 1));
      const { data } = await supabase.auth.getUser();
      if (data.user) user = data.user;
    }
  }

  const { error: claimError } = await supabase.rpc("ensure_designated_super_admin");
  if (claimError) {
    console.warn("ensure_designated_super_admin:", claimError.message);
  }

  let roles: AppRole[] = [];
  let rolesReady = false;
  for (let attempt = 0; attempt < 5; attempt += 1) {
    const { data, error } = await supabase.from("user_roles").select("role").eq("user_id", user.id);
    if (!error) {
      roles = (data ?? []).map((row) => row.role as AppRole);
      rolesReady = true;
      if (roles.length > 0 || attempt === 4) break;
    }
    await wait(150 * (attempt + 1));
  }

  // Never grant a role on login. Finance access uses the Auth user id and the
  // provider's email confirmation, not a cached profile flag.
  const superAdmin = roles.includes("super_admin");
  const finance = isFinancePortalOnly(roles);
  const designated = user.email?.toLowerCase() === FINANCE_EMAIL;
  const verified = Boolean(user.email_confirmed_at);
  let allowed = false;
  let accessReady = !finance;
  if (finance) {
    for (let attempt = 0; attempt < 5; attempt += 1) {
      const result = await supabase.rpc("finance_portal_allowed", { _user_id: user.id });
      if (!result.error) {
        accessReady = true;
        allowed = result.data === true;
        if (allowed || attempt === 4) break;
      }
      await wait(150 * (attempt + 1));
    }
  }

  const employment = await supabase
    .from("employee_profiles")
    .select("employment_status, department")
    .eq("user_id", user.id)
    .maybeSingle();
  const employmentMissing =
    !!employment.error && /employee_profiles|schema cache|PGRST/i.test(employment.error.message);
  const employmentStatus = employmentMissing
    ? null
    : ((employment.data?.employment_status as EmploymentStatus | undefined) ?? null);
  const financeCandidate = !superAdmin && (designated || finance);
  const financeAccessPending = financeCandidate && (!rolesReady || (finance && !accessReady));
  const financeAccessDenied =
    financeCandidate &&
    !financeAccessPending &&
    (!verified || (rolesReady && !finance) || (accessReady && !allowed));
  return {
    roles,
    isStaff: canAccessConsole(roles, employmentStatus),
    isSuperAdmin: superAdmin,
    isFinanceAdmin: superAdmin || allowed,
    financeAccessDenied,
    financeAccessPending,
    employmentStatus,
    department: employmentMissing ? null : (employment.data?.department ?? null),
  };
}

export function useMyRoles() {
  const [access, setAccess] = useState<StaffAccess | null>(null);

  useEffect(() => {
    let active = true;
    (async () => {
      let next = await loadMyStaffAccess();
      for (let attempt = 0; next.financeAccessPending && attempt < 4 && active; attempt += 1) {
        await wait(200 * (attempt + 1));
        next = await loadMyStaffAccess();
      }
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
    financeAccessPending: !!access?.financeAccessPending,
    isStaff: !!access?.isStaff,
    employmentStatus: access?.employmentStatus ?? null,
    department: access?.department ?? null,
  };
}
