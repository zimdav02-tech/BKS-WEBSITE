import { useMutation, useQuery, useQueryClient } from "@tanstack/react-query";
import { supabase } from "@/integrations/supabase/client";
import type { AppRole } from "@/hooks/useAdmin";
import { canReviewEmployees, canViewEmployeeDirectory } from "@/lib/access";
import type { Database } from "@/integrations/supabase/types";

export type EmployeeRecord = Database["public"]["Tables"]["employee_profiles"]["Row"] & {
  full_name: string | null;
  email: string | null;
  phone: string | null;
  account_status: string | null;
  profile_updated_at: string | null;
  roles: string[];
};

function failure(error: { message: string } | null) {
  if (error) throw new Error(error.message);
}

export function useEmployeeDirectory(roles: AppRole[] | null) {
  return useQuery({
    queryKey: ["admin", "employees"],
    enabled: roles !== null && canViewEmployeeDirectory(roles),
    queryFn: async () => {
      const [employees, profiles, roleRows, departments, history] = await Promise.all([
        supabase.from("employee_profiles").select("*").order("created_at", { ascending: false }),
        supabase.from("profiles").select("id, full_name, email, phone, status, updated_at"),
        supabase.from("user_roles").select("user_id, role"),
        supabase
          .from("department_details")
          .select("department, label, summary, updated_at")
          .order("label"),
        supabase
          .from("audit_logs")
          .select("id, action, actor_email, created_at, entity_id, details")
          .eq("entity_type", "employee_profiles")
          .order("created_at", { ascending: false })
          .limit(80),
      ]);
      failure(employees.error);
      failure(profiles.error);
      failure(roleRows.error);
      failure(departments.error);
      const people = new Map((profiles.data ?? []).map((person) => [person.id, person]));
      const rolesByUser = new Map<string, string[]>();
      for (const row of roleRows.data ?? []) {
        const list = rolesByUser.get(row.user_id) ?? [];
        list.push(row.role);
        rolesByUser.set(row.user_id, list);
      }
      return {
        employees: (employees.data ?? []).map((row) => {
          const person = people.get(row.user_id);
          return {
            ...row,
            full_name: person?.full_name ?? null,
            email: person?.email ?? null,
            phone: person?.phone ?? null,
            account_status: person?.status ?? null,
            profile_updated_at: person?.updated_at ?? null,
            roles: rolesByUser.get(row.user_id) ?? [],
          };
        }) as EmployeeRecord[],
        departments: departments.error ? [] : (departments.data ?? []),
        history: history.error ? [] : (history.data ?? []),
      };
    },
  });
}

export function useEmployeeActions(roles: AppRole[] | null) {
  const queryClient = useQueryClient();
  const refresh = () => queryClient.invalidateQueries({ queryKey: ["admin", "employees"] });
  const review = canReviewEmployees(roles);

  const decide = useMutation({
    mutationFn: async (input: {
      userId: string;
      decision: "approved" | "rejected" | "suspended" | "reactivated";
      department: Database["public"]["Enums"]["staff_department"];
      role: AppRole;
      reason: string;
    }) => {
      if (!review) throw new Error("Only an administrator can review employee applications.");
      const { error } = await supabase.rpc("manage_employee_account", {
        _user_id: input.userId,
        _decision: input.decision,
        _department: input.department,
        _role: input.role,
        _reason: input.reason,
      });
      failure(error);
    },
    onSuccess: refresh,
  });

  const saveDetails = useMutation({
    mutationFn: async (input: { userId: string; jobTitle: string; note: string }) => {
      const { error } = await supabase.rpc("update_employee_details", {
        _user_id: input.userId,
        _job_title: input.jobTitle,
        _staff_note: input.note,
      });
      failure(error);
    },
    onSuccess: refresh,
  });

  const saveDepartment = useMutation({
    mutationFn: async (input: {
      department: Database["public"]["Enums"]["staff_department"];
      summary: string;
    }) => {
      if (!review) throw new Error("Only an administrator can update a department.");
      const { error } = await supabase.rpc("update_department_summary", {
        _department: input.department,
        _summary: input.summary,
      });
      failure(error);
    },
    onSuccess: refresh,
  });

  return { decide, saveDetails, saveDepartment };
}
