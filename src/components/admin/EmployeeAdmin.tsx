import { useEffect, useMemo, useState } from "react";
import { Search } from "lucide-react";
import { toast } from "sonner";
import { AdminPageHeading, AdminPanel, AdminSkeleton } from "@/components/admin/AdminUI";
import { StatusPill } from "@/components/portal/status";
import { Button } from "@/components/ui/button";
import { Input } from "@/components/ui/input";
import { Textarea } from "@/components/ui/textarea";
import {
  AlertDialog,
  AlertDialogAction,
  AlertDialogCancel,
  AlertDialogContent,
  AlertDialogDescription,
  AlertDialogFooter,
  AlertDialogHeader,
  AlertDialogTitle,
} from "@/components/ui/alert-dialog";
import { useMyRoles, type AppRole } from "@/hooks/useAdmin";
import {
  useEmployeeActions,
  useEmployeeDirectory,
  type EmployeeRecord,
} from "@/hooks/useEmployeeAdmin";
import { canReviewEmployees, canViewEmployeeDirectory } from "@/lib/access";
import { lusakaStamp, pageOf } from "@/lib/cargo-admin";
import {
  ASSIGNABLE_ROLES,
  DEPARTMENT_LABEL,
  EMPLOYEE_STATUS_LABEL,
  EMPLOYEE_STATUSES,
  countEmployees,
  roleFitsDepartment,
  type EmployeeStatus,
} from "@/lib/employee-admin";
import type { Database } from "@/integrations/supabase/types";

const PAGE_SIZE = 8;
const FIELD = "h-10 w-full rounded-md border border-input bg-background px-3 text-sm";
type Department = Database["public"]["Enums"]["staff_department"];
type Tab = "overview" | "directory" | "pending" | "departments";
type Decision = "approved" | "rejected" | "suspended" | "reactivated";

function message(error: unknown) {
  return error instanceof Error ? error.message : "The employee record could not be saved";
}

export function EmployeeAdmin() {
  const access = useMyRoles();
  const allowed = canViewEmployeeDirectory(access.roles);
  const review = canReviewEmployees(access.roles);
  const query = useEmployeeDirectory(access.roles);
  const actions = useEmployeeActions(access.roles);
  const [tab, setTab] = useState<Tab>("overview");
  const [search, setSearch] = useState("");
  const [department, setDepartment] = useState("all");
  const [role, setRole] = useState("all");
  const [status, setStatus] = useState<EmployeeStatus | "all">("all");
  const [page, setPage] = useState(1);
  const [selectedId, setSelectedId] = useState<string | null>(null);

  const rows = useMemo(() => query.data?.employees ?? [], [query.data?.employees]);
  const counts = useMemo(() => countEmployees(rows), [rows]);
  const filtered = useMemo(() => {
    const term = search.trim().toLowerCase();
    return rows.filter((row) => {
      if (tab === "pending" && row.employment_status !== "pending") return false;
      if (status !== "all" && row.employment_status !== status) return false;
      if (department !== "all" && row.department !== department) return false;
      if (role !== "all" && !row.roles.includes(role) && row.requested_role !== role) return false;
      if (!term) return true;
      return [row.employee_ref, row.full_name, row.email, row.phone, row.job_title]
        .filter(Boolean)
        .join(" ")
        .toLowerCase()
        .includes(term);
    });
  }, [department, role, rows, search, status, tab]);
  const paged = pageOf(filtered, page, PAGE_SIZE);
  const selected = rows.find((row) => row.user_id === selectedId) ?? null;

  if (access.loading || (allowed && query.isLoading)) return <AdminSkeleton />;
  if (!allowed) {
    return (
      <AdminPanel>
        <p className="text-sm text-muted-foreground">
          Employee management is limited to administrators and department managers.
        </p>
      </AdminPanel>
    );
  }
  if (query.isError) {
    return (
      <AdminPanel>
        <p className="text-sm text-destructive">{message(query.error)}</p>
      </AdminPanel>
    );
  }

  return (
    <div className="space-y-6">
      <AdminPageHeading
        eyebrow="People"
        title="Employees"
        description={
          review
            ? "Employee accounts, approvals and departments. A registration stays pending until an administrator assigns a role."
            : `Approved staff in ${access.department ? (DEPARTMENT_LABEL[access.department] ?? access.department) : "your department"}. Role changes stay with an administrator.`
        }
      />
      <div className="flex flex-wrap gap-2">
        {(
          [
            ["overview", "Overview"],
            ["directory", "Directory"],
            ["pending", "Pending approvals"],
            ["departments", "Departments"],
          ] as const
        ).map(([key, label]) => (
          <Button
            key={key}
            variant={tab === key ? "gold" : "outline"}
            onClick={() => {
              setTab(key);
              setPage(1);
              if (key === "pending") setStatus("pending");
              if (key === "directory") setStatus("all");
            }}
          >
            {label}
          </Button>
        ))}
      </div>
      {tab === "overview" && (
        <Overview
          counts={counts}
          departmentTotal={query.data?.departments.length ?? counts.departments}
        />
      )}
      {tab !== "departments" && tab !== "overview" && (
        <div className="grid gap-6 xl:grid-cols-[minmax(0,1.15fr)_minmax(0,0.85fr)]">
          <AdminPanel>
            <Filters
              search={search}
              department={department}
              role={role}
              status={status}
              onChange={(patch) => {
                if (patch.search !== undefined) setSearch(patch.search);
                if (patch.department !== undefined) setDepartment(patch.department);
                if (patch.role !== undefined) setRole(patch.role);
                if (patch.status !== undefined) setStatus(patch.status);
                setPage(1);
              }}
            />
            <EmployeeTable rows={paged.rows} onSelect={setSelectedId} />
            {filtered.length === 0 && (
              <p className="px-2 py-8 text-sm text-muted-foreground">
                No employees match these filters.
              </p>
            )}
            <Pager page={paged.current} pages={paged.pages} onPage={setPage} />
          </AdminPanel>
          {selected ? (
            <EmployeeProfile
              employee={selected}
              review={review}
              superAdmin={access.isSuperAdmin}
              history={(query.data?.history ?? []).filter(
                (item) => item.entity_id === selected.user_id,
              )}
              pending={actions.decide.isPending || actions.saveDetails.isPending}
              onDecide={async (input) => {
                try {
                  await actions.decide.mutateAsync(input);
                  toast.success("Employee record updated");
                } catch (error) {
                  toast.error(message(error));
                }
              }}
              onSaveDetails={async (jobTitle, note) => {
                try {
                  await actions.saveDetails.mutateAsync({
                    userId: selected.user_id,
                    jobTitle,
                    note,
                  });
                  toast.success("Employee details saved");
                } catch (error) {
                  toast.error(message(error));
                }
              }}
            />
          ) : (
            <AdminPanel>
              <p className="text-sm text-muted-foreground">
                Select an employee to open the profile.
              </p>
            </AdminPanel>
          )}
        </div>
      )}
      {tab === "departments" && (
        <DepartmentBoard
          departments={query.data?.departments ?? []}
          employees={rows}
          review={review}
          pending={actions.saveDepartment.isPending}
          onSave={async (departmentId, summary) => {
            try {
              await actions.saveDepartment.mutateAsync({ department: departmentId, summary });
              toast.success("Department summary saved");
            } catch (error) {
              toast.error(message(error));
            }
          }}
        />
      )}
    </div>
  );
}

function Overview({
  counts,
  departmentTotal,
}: {
  counts: ReturnType<typeof countEmployees>;
  departmentTotal: number;
}) {
  return (
    <div className="space-y-4">
      <div className="grid gap-3 sm:grid-cols-2 xl:grid-cols-4">
        <Stat label="Employees" value={counts.total} />
        <Stat label="Approved" value={counts.approved} />
        <Stat label="Pending approval" value={counts.pending} />
        <Stat label="Suspended" value={counts.suspended} />
        <Stat label="Rejected" value={counts.rejected} />
        <Stat label="Departments" value={departmentTotal} />
      </div>
      <div className="grid gap-4 lg:grid-cols-2">
        <AdminPanel>
          <h2 className="font-display text-lg font-bold">By department</h2>
          <Distribution rows={counts.byDepartment} total={counts.total} labels={DEPARTMENT_LABEL} />
        </AdminPanel>
        <AdminPanel>
          <h2 className="font-display text-lg font-bold">By role</h2>
          <Distribution rows={counts.byRole} total={counts.total} labels={{}} />
        </AdminPanel>
      </div>
    </div>
  );
}

function Filters({
  search,
  department,
  role,
  status,
  onChange,
}: {
  search: string;
  department: string;
  role: string;
  status: EmployeeStatus | "all";
  onChange: (patch: {
    search?: string;
    department?: string;
    role?: string;
    status?: EmployeeStatus | "all";
  }) => void;
}) {
  return (
    <div className="mb-4 grid gap-3 md:grid-cols-2">
      <label className="grid gap-1 text-sm md:col-span-2">
        <span className="text-xs font-semibold text-muted-foreground">Search</span>
        <div className="relative">
          <Search className="absolute left-3 top-1/2 h-4 w-4 -translate-y-1/2 text-muted-foreground" />
          <Input
            className="pl-9"
            value={search}
            placeholder="Name, email, phone or reference"
            onChange={(event) => onChange({ search: event.target.value })}
          />
        </div>
      </label>
      <label className="grid gap-1 text-sm">
        <span className="text-xs font-semibold text-muted-foreground">Department</span>
        <select
          className={FIELD}
          value={department}
          onChange={(event) => onChange({ department: event.target.value })}
        >
          <option value="all">All departments</option>
          {Object.entries(DEPARTMENT_LABEL).map(([value, label]) => (
            <option key={value} value={value}>
              {label}
            </option>
          ))}
        </select>
      </label>
      <label className="grid gap-1 text-sm">
        <span className="text-xs font-semibold text-muted-foreground">Role</span>
        <select
          className={FIELD}
          value={role}
          onChange={(event) => onChange({ role: event.target.value })}
        >
          <option value="all">All roles</option>
          {ASSIGNABLE_ROLES.map((value) => (
            <option key={value} value={value}>
              {value}
            </option>
          ))}
        </select>
      </label>
      <label className="grid gap-1 text-sm">
        <span className="text-xs font-semibold text-muted-foreground">Employment status</span>
        <select
          className={FIELD}
          value={status}
          onChange={(event) => onChange({ status: event.target.value as EmployeeStatus | "all" })}
        >
          <option value="all">All statuses</option>
          {EMPLOYEE_STATUSES.map((value) => (
            <option key={value} value={value}>
              {EMPLOYEE_STATUS_LABEL[value]}
            </option>
          ))}
        </select>
      </label>
    </div>
  );
}

function EmployeeTable({
  rows,
  onSelect,
}: {
  rows: EmployeeRecord[];
  onSelect: (id: string) => void;
}) {
  return (
    <div className="overflow-x-auto">
      <table className="w-full min-w-[720px] text-left text-sm">
        <thead className="text-xs uppercase tracking-wide text-muted-foreground">
          <tr>
            <th className="px-2 py-2">Employee</th>
            <th className="px-2 py-2">Department</th>
            <th className="px-2 py-2">Role</th>
            <th className="px-2 py-2">Status</th>
            <th className="px-2 py-2">Registered</th>
          </tr>
        </thead>
        <tbody>
          {rows.map((row) => (
            <tr
              key={row.user_id}
              className="cursor-pointer border-t border-border hover:bg-muted/40"
              onClick={() => onSelect(row.user_id)}
            >
              <td className="px-2 py-3">
                <p className="font-medium">{row.full_name || row.email || "Employee"}</p>
                <p className="text-xs text-muted-foreground">{row.employee_ref}</p>
              </td>
              <td className="px-2 py-3">
                {DEPARTMENT_LABEL[row.department ?? ""] ?? row.department ?? "Unassigned"}
              </td>
              <td className="px-2 py-3">{staffRoles(row).join(", ") || "None"}</td>
              <td className="px-2 py-3">
                <StatusPill
                  status={row.employment_status}
                  label={
                    EMPLOYEE_STATUS_LABEL[row.employment_status as EmployeeStatus] ??
                    row.employment_status
                  }
                />
              </td>
              <td className="px-2 py-3">{lusakaStamp(row.created_at)}</td>
            </tr>
          ))}
        </tbody>
      </table>
    </div>
  );
}

function EmployeeProfile({
  employee,
  review,
  superAdmin,
  history,
  pending,
  onDecide,
  onSaveDetails,
}: {
  employee: EmployeeRecord;
  review: boolean;
  superAdmin: boolean;
  history: { id: string; action: string; actor_email: string | null; created_at: string }[];
  pending: boolean;
  onDecide: (input: {
    userId: string;
    decision: Decision;
    department: Department;
    role: AppRole;
    reason: string;
  }) => Promise<void>;
  onSaveDetails: (jobTitle: string, note: string) => Promise<void>;
}) {
  const [department, setDepartment] = useState<Department>(employee.department ?? "operations");
  const [role, setRole] = useState<AppRole>(employee.requested_role ?? "operations");
  const [reason, setReason] = useState(employee.decision_reason ?? "");
  const [jobTitle, setJobTitle] = useState(employee.job_title ?? "");
  const [note, setNote] = useState(employee.staff_note ?? "");
  const [confirm, setConfirm] = useState<Decision | null>(null);
  useEffect(() => {
    setDepartment(employee.department ?? "operations");
    setRole(employee.requested_role ?? "operations");
    setReason(employee.decision_reason ?? "");
    setJobTitle(employee.job_title ?? "");
    setNote(employee.staff_note ?? "");
    setConfirm(null);
  }, [
    employee.user_id,
    employee.department,
    employee.requested_role,
    employee.decision_reason,
    employee.job_title,
    employee.staff_note,
  ]);
  const choices = ASSIGNABLE_ROLES.filter(
    (item) => (item !== "admin" || superAdmin) && roleFitsDepartment(item, department),
  );
  const selectedRole = choices.includes(role as (typeof choices)[number])
    ? role
    : (choices[0] ?? "operations");

  return (
    <AdminPanel className="space-y-4">
      <div>
        <p className="font-display text-lg font-bold">{employee.full_name || "Employee"}</p>
        <p className="text-sm text-muted-foreground">{employee.employee_ref}</p>
      </div>
      <dl className="grid gap-2 text-sm sm:grid-cols-2">
        <Detail label="Email" value={employee.email || "Not recorded"} />
        <Detail label="Phone" value={employee.phone || "Not recorded"} />
        <Detail label="Profile" value={employee.user_id} />
        <Detail label="Account status" value={employee.account_status || "Active"} />
        <Detail label="Position" value={employee.job_title || "Not recorded"} />
        <Detail label="Roles" value={staffRoles(employee).join(", ") || "None"} />
        <Detail
          label="Approved on"
          value={employee.reviewed_at ? lusakaStamp(employee.reviewed_at) : "Not approved"}
        />
        <Detail label="Updated" value={lusakaStamp(employee.updated_at)} />
      </dl>
      {employee.application_note && (
        <p className="text-sm text-muted-foreground">Application: {employee.application_note}</p>
      )}
      {history.length > 0 && (
        <ul className="space-y-1 text-xs text-muted-foreground">
          {history.slice(0, 8).map((item) => (
            <li key={item.id}>
              {item.action.replace("employee.", "").replaceAll("_", " ")} ·{" "}
              {item.actor_email || "Staff"} · {lusakaStamp(item.created_at)}
            </li>
          ))}
        </ul>
      )}
      <form
        className="grid gap-3"
        onSubmit={(event) => {
          event.preventDefault();
          void onSaveDetails(jobTitle, note);
        }}
      >
        <label className="grid gap-1 text-sm">
          <span className="text-xs font-semibold text-muted-foreground">Position</span>
          <Input value={jobTitle} onChange={(event) => setJobTitle(event.target.value)} />
        </label>
        <label className="grid gap-1 text-sm">
          <span className="text-xs font-semibold text-muted-foreground">Staff note</span>
          <Textarea value={note} onChange={(event) => setNote(event.target.value)} />
        </label>
        <Button type="submit" variant="outline" disabled={pending}>
          Save details
        </Button>
      </form>
      {review && (
        <div className="grid gap-3 border-t border-border pt-4">
          <label className="grid gap-1 text-sm">
            <span className="text-xs font-semibold text-muted-foreground">Department</span>
            <select
              className={FIELD}
              value={department}
              onChange={(event) => setDepartment(event.target.value as Department)}
            >
              {Object.entries(DEPARTMENT_LABEL).map(([value, label]) => (
                <option key={value} value={value}>
                  {label}
                </option>
              ))}
            </select>
          </label>
          <label className="grid gap-1 text-sm">
            <span className="text-xs font-semibold text-muted-foreground">Role</span>
            <select
              className={FIELD}
              value={selectedRole}
              onChange={(event) => setRole(event.target.value as AppRole)}
            >
              {choices.map((item) => (
                <option key={item} value={item}>
                  {item}
                </option>
              ))}
            </select>
          </label>
          <label className="grid gap-1 text-sm">
            <span className="text-xs font-semibold text-muted-foreground">Reason</span>
            <Textarea value={reason} onChange={(event) => setReason(event.target.value)} />
          </label>
          <div className="flex flex-wrap gap-2">
            {employee.employment_status !== "approved" &&
              employee.employment_status !== "suspended" && (
                <Button variant="gold" disabled={pending} onClick={() => setConfirm("approved")}>
                  Approve
                </Button>
              )}
            {employee.employment_status === "approved" && (
              <Button variant="gold" disabled={pending} onClick={() => setConfirm("approved")}>
                Save role
              </Button>
            )}
            {employee.employment_status === "suspended" && (
              <Button variant="gold" disabled={pending} onClick={() => setConfirm("reactivated")}>
                Reactivate
              </Button>
            )}
            {employee.employment_status === "pending" && (
              <Button
                variant="outline"
                disabled={pending || reason.trim() === ""}
                onClick={() => setConfirm("rejected")}
              >
                Reject
              </Button>
            )}
            {employee.employment_status === "approved" && (
              <Button
                variant="destructive"
                disabled={pending || reason.trim() === ""}
                onClick={() => setConfirm("suspended")}
              >
                Suspend
              </Button>
            )}
          </div>
          <AlertDialog open={confirm !== null} onOpenChange={(open) => !open && setConfirm(null)}>
            <AlertDialogContent>
              <AlertDialogHeader>
                <AlertDialogTitle>
                  {confirm === "approved"
                    ? "Save this employee role?"
                    : confirm === "reactivated"
                      ? "Reactivate this employee?"
                      : confirm === "rejected"
                        ? "Reject this application?"
                        : "Suspend this employee?"}
                </AlertDialogTitle>
                <AlertDialogDescription>
                  The profile and earlier records stay in place. Suspension closes staff access
                  without deleting the account.
                </AlertDialogDescription>
              </AlertDialogHeader>
              <AlertDialogFooter>
                <AlertDialogCancel>Back</AlertDialogCancel>
                <AlertDialogAction
                  onClick={(event) => {
                    event.preventDefault();
                    if (!confirm) return;
                    const nextDepartment =
                      confirm === "reactivated" ? (employee.department ?? department) : department;
                    const nextRole =
                      confirm === "reactivated"
                        ? (employee.requested_role ?? selectedRole)
                        : selectedRole;
                    void onDecide({
                      userId: employee.user_id,
                      decision: confirm,
                      department: nextDepartment,
                      role: nextRole,
                      reason,
                    }).then(() => setConfirm(null));
                  }}
                >
                  Confirm
                </AlertDialogAction>
              </AlertDialogFooter>
            </AlertDialogContent>
          </AlertDialog>
        </div>
      )}
    </AdminPanel>
  );
}

function DepartmentBoard({
  departments,
  employees,
  review,
  pending,
  onSave,
}: {
  departments: { department: Department; label: string; summary: string | null }[];
  employees: EmployeeRecord[];
  review: boolean;
  pending: boolean;
  onSave: (department: Department, summary: string) => Promise<void>;
}) {
  return (
    <div className="grid gap-4 lg:grid-cols-2">
      {departments.map((item) => {
        const members = employees.filter((row) => row.department === item.department);
        const managers = members.filter(
          (row) => row.employment_status === "approved" && row.roles.includes("manager"),
        );
        return (
          <DepartmentCard
            key={item.department}
            department={item}
            count={members.length}
            managers={managers.map((row) => row.full_name || row.email || "Manager")}
            review={review}
            pending={pending}
            onSave={onSave}
          />
        );
      })}
      {departments.length === 0 && (
        <AdminPanel>
          <p className="text-sm text-muted-foreground">Department records are not available yet.</p>
        </AdminPanel>
      )}
    </div>
  );
}

function DepartmentCard({
  department,
  count,
  managers,
  review,
  pending,
  onSave,
}: {
  department: { department: Department; label: string; summary: string | null };
  count: number;
  managers: string[];
  review: boolean;
  pending: boolean;
  onSave: (department: Department, summary: string) => Promise<void>;
}) {
  const [summary, setSummary] = useState(department.summary ?? "");
  useEffect(() => {
    setSummary(department.summary ?? "");
  }, [department.summary]);
  return (
    <AdminPanel className="space-y-3">
      <div className="flex items-start justify-between gap-3">
        <h2 className="font-display text-lg font-bold">{department.label}</h2>
        <p className="text-sm text-muted-foreground">{count} employees</p>
      </div>
      <p className="text-sm">
        Managers: {managers.length > 0 ? managers.join(", ") : "No manager assigned"}
      </p>
      {review ? (
        <form
          className="grid gap-2"
          onSubmit={(event) => {
            event.preventDefault();
            void onSave(department.department, summary);
          }}
        >
          <Textarea value={summary} onChange={(event) => setSummary(event.target.value)} />
          <Button type="submit" variant="outline" disabled={pending}>
            Save summary
          </Button>
        </form>
      ) : (
        <p className="text-sm text-muted-foreground">
          {department.summary || "No summary recorded."}
        </p>
      )}
    </AdminPanel>
  );
}

function staffRoles(row: EmployeeRecord) {
  const assigned = row.roles.filter((role) => role !== "customer");
  if (assigned.length > 0) return assigned;
  return row.requested_role ? [row.requested_role] : [];
}

function Detail({ label, value }: { label: string; value: string }) {
  return (
    <div className="min-w-0">
      <dt className="text-xs font-semibold text-muted-foreground">{label}</dt>
      <dd className="break-all">{value}</dd>
    </div>
  );
}

function Stat({ label, value }: { label: string; value: number }) {
  return (
    <div className="rounded-lg border border-border bg-card p-4 shadow-soft">
      <p className="text-xs font-semibold text-muted-foreground">{label}</p>
      <p className="mt-1 font-display text-2xl font-bold">{value}</p>
    </div>
  );
}

function Distribution({
  rows,
  total,
  labels,
}: {
  rows: [string, number][];
  total: number;
  labels: Record<string, string>;
}) {
  if (rows.length === 0)
    return <p className="mt-3 text-sm text-muted-foreground">No employees are visible.</p>;
  return (
    <ul className="mt-3 space-y-2">
      {rows.map(([key, value]) => (
        <li key={key}>
          <div className="flex justify-between text-sm">
            <span>{labels[key] ?? key}</span>
            <span>{value}</span>
          </div>
          <div className="mt-1 h-2 rounded-full bg-muted">
            <div
              className="h-2 rounded-full bg-[#FED320]"
              style={{
                width: `${total === 0 ? 0 : Math.max(8, Math.round((value / total) * 100))}%`,
              }}
            />
          </div>
        </li>
      ))}
    </ul>
  );
}

function Pager({
  page,
  pages,
  onPage,
}: {
  page: number;
  pages: number;
  onPage: (page: number) => void;
}) {
  if (pages <= 1) return null;
  return (
    <div className="mt-4 flex items-center justify-between text-sm">
      <Button variant="outline" disabled={page <= 1} onClick={() => onPage(page - 1)}>
        Previous
      </Button>
      <span>
        {page} / {pages}
      </span>
      <Button variant="outline" disabled={page >= pages} onClick={() => onPage(page + 1)}>
        Next
      </Button>
    </div>
  );
}
