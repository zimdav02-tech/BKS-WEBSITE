import { useState } from "react";
import { useMutation, useQuery, useQueryClient } from "@tanstack/react-query";
import { toast } from "sonner";
import { supabase } from "@/integrations/supabase/client";
import type { Database } from "@/integrations/supabase/types";
import { useMyRoles } from "@/hooks/useAdmin";
import { canReviewEmployees } from "@/lib/access";
import { AdminPageHeading, AdminPanel } from "@/components/admin/AdminUI";
import { Button } from "@/components/ui/button";
import { Input } from "@/components/ui/input";
import { Label } from "@/components/ui/label";

type Department = Database["public"]["Enums"]["staff_department"];
type AppRole = Database["public"]["Enums"]["app_role"];

const DEPARTMENTS: Department[] = [
  "finance",
  "operations",
  "support",
  "housekeeping",
  "administration",
];
const ASSIGNABLE: AppRole[] = [
  "manager",
  "finance",
  "operations",
  "support",
  "driver",
  "housekeeping",
  "admin",
];

type EmployeeRow = Database["public"]["Tables"]["employee_profiles"]["Row"] & {
  profiles: { full_name: string | null; email: string } | null;
};

export function EmployeeAdmin() {
  const { roles, isSuperAdmin, department } = useMyRoles();
  const reviewer = canReviewEmployees(roles);
  const queryClient = useQueryClient();
  const [roleChoice, setRoleChoice] = useState<Record<string, AppRole>>({});
  const [departmentChoice, setDepartmentChoice] = useState<Record<string, Department>>({});

  const employees = useQuery({
    queryKey: ["admin", "employees"],
    queryFn: async () => {
      const { data, error } = await supabase
        .from("employee_profiles")
        .select("*")
        .order("created_at", { ascending: false });
      if (error) throw error;
      const ids = (data ?? []).map((row) => row.user_id);
      const people = ids.length
        ? await supabase.from("profiles").select("id, full_name, email").in("id", ids)
        : { data: [] };
      const names = new Map((people.data ?? []).map((person) => [person.id, person]));
      return (data ?? []).map((row) => ({
        ...row,
        profiles: names.get(row.user_id) ?? null,
      })) as EmployeeRow[];
    },
  });

  const review = useMutation({
    mutationFn: async (input: {
      userId: string;
      decision: "approved" | "rejected" | "suspended";
      department: Department;
      role: AppRole;
    }) => {
      const { error } = await supabase.rpc("review_employee_application", {
        _user_id: input.userId,
        _decision: input.decision,
        _department: input.department,
        _role: input.role,
      });
      if (error) throw error;
    },
    onSuccess: () => {
      toast.success("Employee record updated");
      void queryClient.invalidateQueries({ queryKey: ["admin", "employees"] });
    },
    onError: (error: Error) =>
      toast.error("Could not update the employee", { description: error.message }),
  });

  const saveNote = useMutation({
    mutationFn: async (input: { userId: string; note: string }) => {
      const { error } = await supabase
        .from("employee_profiles")
        .update({ staff_note: input.note })
        .eq("user_id", input.userId);
      if (error) throw error;
    },
    onSuccess: () => {
      toast.success("Staff note saved");
      void queryClient.invalidateQueries({ queryKey: ["admin", "employees"] });
    },
    onError: (error: Error) =>
      toast.error("Could not save the note", { description: error.message }),
  });

  const rows = employees.data ?? [];

  return (
    <div className="space-y-7">
      <AdminPageHeading
        eyebrow="People"
        title="Employees"
        description={
          reviewer
            ? "Approve or reject applications, then assign a department and role. Pending accounts stay out of the admin console."
            : `You can see approved staff in ${department ?? "your department"} and update their staff notes. Role changes stay with an administrator.`
        }
      />
      <AdminPanel>
        {employees.isLoading ? (
          <p className="text-sm text-muted-foreground">Loading employee records…</p>
        ) : employees.isError ? (
          <p className="text-sm text-destructive">
            Employee records are not available yet. Apply the latest database migration, then reload
            this page.
          </p>
        ) : rows.length === 0 ? (
          <p className="text-sm text-muted-foreground">
            No employee records are visible to this account.
          </p>
        ) : (
          <ul className="divide-y divide-border">
            {rows.map((row) => {
              const selectedRole = roleChoice[row.user_id] ?? row.requested_role ?? "operations";
              const selectedDepartment =
                departmentChoice[row.user_id] ?? row.department ?? "operations";
              return (
                <li
                  key={row.user_id}
                  className="grid gap-3 py-4 lg:grid-cols-[minmax(0,1.4fr)_minmax(0,1fr)]"
                >
                  <div className="min-w-0">
                    <p className="font-semibold">
                      {row.profiles?.full_name || row.profiles?.email || "Employee"}
                    </p>
                    <p className="text-sm text-muted-foreground">{row.profiles?.email}</p>
                    <p className="mt-1 text-sm">
                      {row.employment_status} · {row.department ?? "No department"} ·{" "}
                      {row.requested_role ?? "No role"}
                    </p>
                    {row.application_note && (
                      <p className="mt-2 text-sm text-muted-foreground">{row.application_note}</p>
                    )}
                  </div>
                  <div className="space-y-2">
                    {reviewer ? (
                      <>
                        <div className="grid gap-2 sm:grid-cols-2">
                          <div>
                            <Label htmlFor={`dept-${row.user_id}`}>Department</Label>
                            <select
                              id={`dept-${row.user_id}`}
                              className="mt-1 h-11 w-full rounded-md border border-input bg-background px-3 text-sm"
                              value={selectedDepartment}
                              onChange={(event) =>
                                setDepartmentChoice((current) => ({
                                  ...current,
                                  [row.user_id]: event.target.value as Department,
                                }))
                              }
                            >
                              {DEPARTMENTS.filter(
                                (item) => isSuperAdmin || item !== "administration",
                              ).map((item) => (
                                <option key={item} value={item}>
                                  {item}
                                </option>
                              ))}
                            </select>
                          </div>
                          <div>
                            <Label htmlFor={`role-${row.user_id}`}>Role</Label>
                            <select
                              id={`role-${row.user_id}`}
                              className="mt-1 h-11 w-full rounded-md border border-input bg-background px-3 text-sm"
                              value={selectedRole}
                              onChange={(event) =>
                                setRoleChoice((current) => ({
                                  ...current,
                                  [row.user_id]: event.target.value as AppRole,
                                }))
                              }
                            >
                              {ASSIGNABLE.filter((item) => isSuperAdmin || item !== "admin").map(
                                (item) => (
                                  <option key={item} value={item}>
                                    {item}
                                  </option>
                                ),
                              )}
                            </select>
                          </div>
                        </div>
                        <div className="flex flex-wrap gap-2">
                          <Button
                            size="sm"
                            disabled={review.isPending}
                            onClick={() =>
                              review.mutate({
                                userId: row.user_id,
                                decision: "approved",
                                department: selectedDepartment,
                                role: selectedRole,
                              })
                            }
                          >
                            Approve
                          </Button>
                          <Button
                            size="sm"
                            variant="outline"
                            disabled={review.isPending}
                            onClick={() =>
                              review.mutate({
                                userId: row.user_id,
                                decision: "rejected",
                                department: selectedDepartment,
                                role: selectedRole,
                              })
                            }
                          >
                            Reject
                          </Button>
                          <Button
                            size="sm"
                            variant="destructive"
                            disabled={review.isPending}
                            onClick={() =>
                              review.mutate({
                                userId: row.user_id,
                                decision: "suspended",
                                department: selectedDepartment,
                                role: selectedRole,
                              })
                            }
                          >
                            Suspend
                          </Button>
                        </div>
                      </>
                    ) : (
                      <DepartmentNote
                        id={row.user_id}
                        initial={row.staff_note ?? ""}
                        pending={saveNote.isPending}
                        onSave={(note) => saveNote.mutate({ userId: row.user_id, note })}
                      />
                    )}
                  </div>
                </li>
              );
            })}
          </ul>
        )}
      </AdminPanel>
    </div>
  );
}

function DepartmentNote({
  id,
  initial,
  pending,
  onSave,
}: {
  id: string;
  initial: string;
  pending: boolean;
  onSave: (note: string) => void;
}) {
  const [note, setNote] = useState(initial);
  return (
    <form
      className="space-y-2"
      onSubmit={(event) => {
        event.preventDefault();
        onSave(note.trim());
      }}
    >
      <Label htmlFor={`staff-note-${id}`}>Staff note</Label>
      <Input
        id={`staff-note-${id}`}
        value={note}
        onChange={(event) => setNote(event.target.value)}
      />
      <Button type="submit" size="sm" variant="outline" disabled={pending}>
        Save note
      </Button>
    </form>
  );
}
