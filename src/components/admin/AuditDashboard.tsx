import { useState } from "react";
import { Download, FileSpreadsheet, FileText, ShieldCheck } from "lucide-react";
import { toast } from "sonner";
import { Button } from "@/components/ui/button";
import { AdminPageHeading, AdminPanel, AdminSkeleton } from "@/components/admin/AdminUI";
import { useRealtimeInvalidate } from "@/hooks/useRealtime";
import { useMyRoles } from "@/hooks/useAdmin";
import { exportAuditLog, useAuditLog } from "@/hooks/useAuditAdmin";
import { canExportAudit } from "@/lib/access";
import {
  AUDIT_MODULES,
  AUDIT_PAGE_SIZE,
  changedFields,
  EMPTY_AUDIT_QUERY,
  formatAuditWhen,
  moduleLabel,
  type AuditQuery,
  type AuditRow,
} from "@/lib/audit-admin";
import { auditCsv, auditPdf, auditXlsx } from "@/lib/audit-export";
import { cn } from "@/lib/utils";

const FIELD = "h-10 w-full rounded-md border border-input bg-background px-3 text-sm";

function errorText(error: unknown) {
  if (error && typeof error === "object" && "message" in error) return String(error.message);
  return "The audit log could not be loaded.";
}

function saveFile(bytes: ArrayBuffer | string, filename: string, type: string) {
  const blob = new Blob([bytes], { type });
  const url = URL.createObjectURL(blob);
  const link = document.createElement("a");
  link.href = url;
  link.download = filename;
  link.click();
  URL.revokeObjectURL(url);
}

export function AuditDashboard() {
  const access = useMyRoles();
  const [query, setQuery] = useState<AuditQuery>(EMPTY_AUDIT_QUERY);
  const [selected, setSelected] = useState<AuditRow | null>(null);
  const [exporting, setExporting] = useState<string | null>(null);
  const audit = useAuditLog(query);
  useRealtimeInvalidate("admin-audit", ["audit_logs"]);
  const exporter = canExportAudit(access.roles);
  const totals = audit.data?.totals;
  const pages = Math.max(1, Math.ceil((audit.data?.total ?? 0) / AUDIT_PAGE_SIZE));

  const patch = (next: Partial<AuditQuery>) => {
    setSelected(null);
    setQuery((current) => ({ ...current, ...next, page: next.page ?? 0 }));
  };

  const download = async (format: "pdf" | "xlsx" | "csv") => {
    setExporting(format);
    try {
      const payload = await exportAuditLog(query, format);
      const document = {
        title: "Audit log",
        generatedAt: formatAuditWhen(new Date().toISOString()),
        period:
          query.from || query.to
            ? `${query.from || "start"} to ${query.to || "today"}`
            : "All dates",
        filters:
          [
            query.module && moduleLabel(query.module),
            query.actor && `actor ${query.actor}`,
            query.action && query.action,
            query.reference && query.reference,
            query.security && "security",
          ]
            .filter(Boolean)
            .join(", ") || "None",
        generatedBy: "Authorised administrator",
        rows: payload.rows,
      };
      const stamp = document.generatedAt.replace(/[^\dA-Za-z]+/g, "-");
      if (format === "csv") saveFile(auditCsv(document), `bks-audit-log-${stamp}.csv`, "text/csv");
      if (format === "xlsx") {
        saveFile(
          auditXlsx(document),
          `bks-audit-log-${stamp}.xlsx`,
          "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet",
        );
      }
      if (format === "pdf")
        saveFile(auditPdf(document), `bks-audit-log-${stamp}.pdf`, "application/pdf");
      toast.success("Audit export recorded");
    } catch (error) {
      toast.error("Export was not created", { description: errorText(error) });
    } finally {
      setExporting(null);
    }
  };

  return (
    <div className="space-y-6">
      <AdminPageHeading
        eyebrow="Administration"
        title="Audit Logs"
        description="Append-only history of bookings, transfers, cargo, customers, support, employees, payments, reports and announcements."
      />
      <div className="grid gap-3 sm:grid-cols-2 xl:grid-cols-4">
        <Metric
          label="All events"
          value={totals?.all}
          hint="Visible to your role"
          onClick={() => patch({ module: "", security: false })}
        />
        <Metric
          label="Today"
          value={totals?.today}
          hint="Lusaka calendar day"
          onClick={() => patch({ from: lusakaToday(), to: lusakaToday() })}
        />
        <Metric
          label="This week"
          value={totals?.week}
          hint="Monday to today"
          onClick={() => patch({ from: "", to: "" })}
        />
        <Metric
          label="This month"
          value={totals?.month}
          hint="Lusaka month"
          onClick={() => patch({ from: "", to: "" })}
        />
        <Metric
          label="Account changes"
          value={totals?.accounts}
          hint="Profiles and roles"
          onClick={() => patch({ module: "employees" })}
        />
        <Metric
          label="Financial"
          value={totals?.financial}
          hint="Payment records"
          onClick={() => patch({ module: "payments" })}
        />
        <Metric
          label="Administrative"
          value={totals?.administrative}
          hint="Reports and announcements"
          onClick={() => patch({ module: "notifications" })}
        />
        <Metric
          label="Security"
          value={totals?.security}
          hint="Roles, suspension, access"
          onClick={() => patch({ security: true })}
        />
      </div>

      <AdminPanel>
        <div className="grid gap-3 md:grid-cols-2 xl:grid-cols-4">
          <input
            className={FIELD}
            type="date"
            aria-label="From date"
            value={query.from}
            onChange={(event) => patch({ from: event.target.value })}
          />
          <input
            className={FIELD}
            type="date"
            aria-label="To date"
            value={query.to}
            onChange={(event) => patch({ to: event.target.value })}
          />
          <input
            className={FIELD}
            placeholder="User email"
            aria-label="User"
            value={query.actor}
            onChange={(event) => patch({ actor: event.target.value })}
          />
          <input
            className={FIELD}
            placeholder="Role"
            aria-label="Role"
            value={query.role}
            onChange={(event) => patch({ role: event.target.value })}
          />
          <select
            className={FIELD}
            aria-label="Department"
            value={query.department}
            onChange={(event) => patch({ department: event.target.value })}
          >
            <option value="">All departments</option>
            <option value="administration">Administration</option>
            <option value="finance">Finance</option>
            <option value="operations">Operations</option>
            <option value="support">Support</option>
            <option value="housekeeping">Housekeeping</option>
          </select>
          <select
            className={FIELD}
            aria-label="Module"
            value={query.module}
            onChange={(event) => patch({ module: event.target.value })}
          >
            {AUDIT_MODULES.map((item) => (
              <option key={item.id || "all"} value={item.id}>
                {item.label}
              </option>
            ))}
          </select>
          <input
            className={FIELD}
            placeholder="Action"
            aria-label="Action"
            value={query.action}
            onChange={(event) => patch({ action: event.target.value })}
          />
          <input
            className={FIELD}
            placeholder="Record reference"
            aria-label="Record reference"
            value={query.reference}
            onChange={(event) => patch({ reference: event.target.value })}
          />
          <select
            className={FIELD}
            aria-label="Outcome"
            value={query.outcome}
            onChange={(event) => patch({ outcome: event.target.value })}
          >
            <option value="">Any outcome</option>
            <option value="recorded">Recorded</option>
            <option value="failed">Failed</option>
          </select>
          <input
            className={FIELD}
            placeholder="Search"
            aria-label="Search audit"
            value={query.search}
            onChange={(event) => patch({ search: event.target.value })}
          />
          <select
            className={FIELD}
            aria-label="Sort"
            value={query.sort}
            onChange={(event) => patch({ sort: event.target.value as "asc" | "desc" })}
          >
            <option value="desc">Newest first</option>
            <option value="asc">Oldest first</option>
          </select>
          <label className="flex items-center gap-2 text-sm">
            <input
              type="checkbox"
              checked={query.security}
              onChange={(event) => patch({ security: event.target.checked })}
            />
            Security events
          </label>
        </div>
        <div className="mt-3 flex flex-wrap gap-2">
          <Button type="button" variant="outline" onClick={() => patch(EMPTY_AUDIT_QUERY)}>
            Clear filters
          </Button>
          {exporter && (
            <>
              <Button
                type="button"
                variant="outline"
                disabled={exporting !== null}
                onClick={() => void download("pdf")}
              >
                <FileText /> PDF
              </Button>
              <Button
                type="button"
                variant="outline"
                disabled={exporting !== null}
                onClick={() => void download("xlsx")}
              >
                <FileSpreadsheet /> Excel
              </Button>
              <Button
                type="button"
                variant="outline"
                disabled={exporting !== null}
                onClick={() => void download("csv")}
              >
                <Download /> CSV
              </Button>
            </>
          )}
        </div>
      </AdminPanel>

      <AdminPanel>
        {audit.isLoading ? (
          <AdminSkeleton />
        ) : audit.isError ? (
          <p className="py-8 text-sm text-destructive">{errorText(audit.error)}</p>
        ) : (audit.data?.rows.length ?? 0) === 0 ? (
          <div className="flex flex-col items-center py-12 text-center">
            <span className="grid size-12 place-items-center rounded-lg bg-[#FED320] text-[#020202]">
              <ShieldCheck className="size-5" />
            </span>
            <p className="mt-3 font-semibold">No audit events in this view</p>
            <p className="mt-1 text-sm text-muted-foreground">
              Events appear when a recorded change is committed.
            </p>
          </div>
        ) : (
          <div className="overflow-x-auto">
            <table className="w-full min-w-[52rem] text-left text-sm">
              <thead className="text-xs uppercase tracking-wide text-muted-foreground">
                <tr>
                  <th className="px-2 py-2">When</th>
                  <th className="px-2 py-2">Actor</th>
                  <th className="px-2 py-2">Action</th>
                  <th className="px-2 py-2">Module</th>
                  <th className="px-2 py-2">Record</th>
                  <th className="px-2 py-2">Outcome</th>
                </tr>
              </thead>
              <tbody>
                {audit.data?.rows.map((row) => (
                  <tr
                    key={row.id}
                    className={cn(
                      "cursor-pointer border-t",
                      selected?.id === row.id && "bg-[#FEED62]/40",
                    )}
                    onClick={() => setSelected(row)}
                  >
                    <td className="px-2 py-3 whitespace-nowrap">
                      {formatAuditWhen(row.createdAt)}
                    </td>
                    <td className="px-2 py-3">
                      <p className="font-medium">{row.actorEmail ?? "System"}</p>
                      <p className="text-xs text-muted-foreground">
                        {[row.actorRole, row.department].filter(Boolean).join(" · ")}
                      </p>
                    </td>
                    <td className="px-2 py-3">{row.action}</td>
                    <td className="px-2 py-3">{moduleLabel(row.entityType)}</td>
                    <td className="max-w-40 truncate px-2 py-3">{row.entityId}</td>
                    <td className="px-2 py-3 capitalize">{row.outcome}</td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        )}
        <div className="mt-4 flex items-center justify-between">
          <p className="text-xs text-muted-foreground">{audit.data?.total ?? 0} matching events</p>
          <div className="flex gap-2">
            <Button
              type="button"
              size="sm"
              variant="outline"
              disabled={query.page === 0}
              onClick={() => patch({ page: query.page - 1 })}
            >
              Previous
            </Button>
            <Button
              type="button"
              size="sm"
              variant="outline"
              disabled={query.page + 1 >= pages}
              onClick={() => patch({ page: query.page + 1 })}
            >
              Next
            </Button>
          </div>
        </div>
      </AdminPanel>

      {selected && <EventDetail row={selected} onClose={() => setSelected(null)} />}
    </div>
  );
}

function Metric({
  label,
  value,
  hint,
  onClick,
}: {
  label: string;
  value?: number;
  hint: string;
  onClick: () => void;
}) {
  return (
    <button
      type="button"
      onClick={onClick}
      className="rounded-lg border border-border bg-card p-4 text-left shadow-soft"
    >
      <p className="text-xs font-semibold text-muted-foreground">{label}</p>
      <p className="mt-2 font-display text-2xl font-bold">{value ?? "—"}</p>
      <p className="mt-1 text-[11px] text-muted-foreground">{hint}</p>
    </button>
  );
}

function EventDetail({ row, onClose }: { row: AuditRow; onClose: () => void }) {
  const changes = changedFields(row.details);
  return (
    <AdminPanel>
      <div className="flex items-start justify-between gap-3">
        <div>
          <p className="text-xs font-bold uppercase tracking-[0.16em] text-muted-foreground">
            Event {row.id}
          </p>
          <h2 className="mt-1 font-display text-xl font-bold">{row.action}</h2>
          <p className="mt-1 text-sm text-muted-foreground">
            {row.actorEmail ?? "System"} · {formatAuditWhen(row.createdAt)} Lusaka · {row.outcome}
          </p>
        </div>
        <Button type="button" variant="ghost" onClick={onClose}>
          Close
        </Button>
      </div>
      <dl className="mt-4 grid gap-3 sm:grid-cols-2">
        <div>
          <dt className="text-xs text-muted-foreground">Module</dt>
          <dd>{moduleLabel(row.entityType)}</dd>
        </div>
        <div>
          <dt className="text-xs text-muted-foreground">Record</dt>
          <dd className="break-all">{row.entityId ?? "—"}</dd>
        </div>
        <div>
          <dt className="text-xs text-muted-foreground">Role</dt>
          <dd>{row.actorRole ?? "Not captured"}</dd>
        </div>
        <div>
          <dt className="text-xs text-muted-foreground">Department</dt>
          <dd className="capitalize">{row.department ?? "Not captured"}</dd>
        </div>
      </dl>
      {changes.length > 0 ? (
        <div className="mt-4 overflow-x-auto">
          <table className="w-full text-left text-sm">
            <thead>
              <tr className="text-xs uppercase text-muted-foreground">
                <th className="py-2">Field</th>
                <th className="py-2">Previous</th>
                <th className="py-2">New</th>
              </tr>
            </thead>
            <tbody>
              {changes.map((change) => (
                <tr key={change.field} className="border-t">
                  <td className="py-2 capitalize">{change.field}</td>
                  <td className="py-2">{change.before}</td>
                  <td className="py-2">{change.after}</td>
                </tr>
              ))}
            </tbody>
          </table>
        </div>
      ) : (
        <p className="mt-4 text-sm text-muted-foreground">
          This event has no field-by-field comparison.
        </p>
      )}
    </AdminPanel>
  );
}

function lusakaToday() {
  return new Intl.DateTimeFormat("en-CA", { timeZone: "Africa/Lusaka" }).format(new Date());
}
