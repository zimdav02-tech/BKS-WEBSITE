import { useEffect, useMemo, useState } from "react";
import { Bar, BarChart, CartesianGrid, XAxis, YAxis } from "recharts";
import { Download, FileSpreadsheet, FileText } from "lucide-react";
import { toast } from "sonner";
import { Button } from "@/components/ui/button";
import { Input } from "@/components/ui/input";
import {
  ChartContainer,
  ChartTooltip,
  ChartTooltipContent,
  type ChartConfig,
} from "@/components/ui/chart";
import { AdminPageHeading, AdminPanel, AdminSkeleton } from "@/components/admin/AdminUI";
import { useRealtimeInvalidate } from "@/hooks/useRealtime";
import { exportAdminReport, useAdminReport, type ReportQuery } from "@/hooks/useReportsAdmin";
import { DEPARTMENT_LABEL } from "@/lib/employee-admin";
import { pageOf } from "@/lib/cargo-admin";
import {
  REPORT_PRESETS,
  REPORT_SECTIONS,
  SERVICE_CATEGORY_LABEL,
  STATUS_FILTERS,
  buildReportDocument,
  formatPeriod,
  groupedAmounts,
  labelFor,
  lusakaGeneratedAt,
  num,
  numOrNull,
  periodChange,
  reportMoney,
  reportPresetRange,
  verifiedAmounts,
  type ReportPayload,
  type ReportPreset,
  type ReportSectionId,
} from "@/lib/reports-admin";
import { reportCsv, reportFilename, reportPdf, reportXlsx } from "@/lib/reports-export";

const FIELD = "h-10 w-full rounded-md border border-input bg-background px-3 text-sm";
const PAGE_SIZE = 8;
const chartConfig = {
  value: { label: "Value", color: "#FED320" },
} satisfies ChartConfig;

const LIVE_TABLES = [
  "bookings",
  "booking_services",
  "payments",
  "airport_transfers",
  "cargo_orders",
  "cargo_shipments",
  "conversations",
  "service_requests",
  "profiles",
  "employee_profiles",
] as const;

function errorText(error: unknown) {
  if (error && typeof error === "object" && "message" in error) return String(error.message);
  return "The report could not be loaded.";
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

function Stat({ label, value, hint }: { label: string; value: string; hint: string }) {
  return (
    <div className="min-w-0 rounded-lg border border-border bg-card p-4 shadow-soft">
      <p className="text-xs font-semibold text-muted-foreground">{label}</p>
      <p className="mt-2 break-words font-display text-2xl font-bold leading-tight">{value}</p>
      <p className="mt-1 text-[11px] font-semibold leading-snug text-muted-foreground">{hint}</p>
    </div>
  );
}

function Bars({ data }: { data: { label: string; value: number }[] }) {
  if (!data.length) {
    return <p className="text-sm text-muted-foreground">No records in this period.</p>;
  }
  return (
    <ChartContainer config={chartConfig} className="aspect-auto h-64 w-full">
      <BarChart data={data} margin={{ left: 0, right: 8, top: 8 }}>
        <CartesianGrid vertical={false} />
        <XAxis
          dataKey="label"
          tickLine={false}
          axisLine={false}
          interval={0}
          angle={-25}
          height={60}
          textAnchor="end"
        />
        <YAxis allowDecimals={false} width={36} tickLine={false} axisLine={false} />
        <ChartTooltip content={<ChartTooltipContent />} />
        <Bar dataKey="value" fill="var(--color-value)" radius={4} />
      </BarChart>
    </ChartContainer>
  );
}

function RecordTable({
  columns,
  rows,
}: {
  columns: { key: string; label: string }[];
  rows: Record<string, unknown>[];
}) {
  const [search, setSearch] = useState("");
  const [page, setPage] = useState(1);
  const filtered = useMemo(() => {
    const needle = search.trim().toLowerCase();
    if (!needle) return rows;
    return rows.filter((row) =>
      columns.some((column) =>
        String(row[column.key] ?? "")
          .toLowerCase()
          .includes(needle),
      ),
    );
  }, [columns, rows, search]);
  const view = pageOf(filtered, page, PAGE_SIZE);

  useEffect(() => {
    setPage(1);
  }, [search]);

  if (!rows.length)
    return <p className="text-sm text-muted-foreground">No records in this period.</p>;

  return (
    <div className="space-y-3">
      <Input
        value={search}
        placeholder="Search these records"
        onChange={(event) => setSearch(event.target.value)}
      />
      <div className="max-w-full overflow-x-auto">
        <table className="w-full min-w-[640px] text-left text-sm">
          <thead>
            <tr className="border-b border-border text-xs uppercase tracking-wide text-muted-foreground">
              {columns.map((column) => (
                <th key={column.key} className="px-2 py-2 font-semibold">
                  {column.label}
                </th>
              ))}
            </tr>
          </thead>
          <tbody>
            {view.rows.map((row, index) => (
              <tr key={index} className="border-b border-border/70">
                {columns.map((column) => (
                  <td key={column.key} className="px-2 py-2 align-top">
                    {String(row[column.key] ?? "")}
                  </td>
                ))}
              </tr>
            ))}
          </tbody>
        </table>
      </div>
      <div className="flex items-center justify-between text-xs text-muted-foreground">
        <span>
          Page {view.current} of {view.pages}
        </span>
        <div className="flex gap-2">
          <Button
            type="button"
            variant="outline"
            size="sm"
            disabled={view.current <= 1}
            onClick={() => setPage(view.current - 1)}
          >
            Previous
          </Button>
          <Button
            type="button"
            variant="outline"
            size="sm"
            disabled={view.current >= view.pages}
            onClick={() => setPage(view.current + 1)}
          >
            Next
          </Button>
        </div>
      </div>
    </div>
  );
}

function ExecutiveSection({ report }: { report: ReportPayload }) {
  const executive = report.executive ?? {};
  const cards = [
    [
      "Bookings",
      executive.bookings,
      periodChange(num(executive.bookings), numOrNull(executive.previousBookings)),
    ],
    ["Confirmed", executive.confirmed, "Approved or in progress"],
    ["Pending", executive.pending, "Still waiting for a decision"],
    ["Completed", executive.completed, "Finished bookings"],
    ["Cancelled", executive.cancelled, "Cancelled bookings"],
    ["Airport transfers", executive.transfers, "Transfer records in this period"],
    ["Cargo orders", executive.cargoOrders, "Cargo orders in this period"],
    [
      "Registered customers",
      executive.customers,
      `${num(executive.newCustomers)} new in this period`,
    ],
    [
      "Approved employees",
      executive.approvedEmployees,
      `${num(executive.pendingEmployees)} pending`,
    ],
    ["Operational activity", executive.activity, "Records opened in this period"],
  ].filter((card) => card[1] != null);

  const bars = [
    ["Pending", executive.pending],
    ["Confirmed", executive.confirmed],
    ["Completed", executive.completed],
    ["Cancelled", executive.cancelled],
  ]
    .filter((item) => item[1] != null)
    .map(([label, value]) => ({ label: String(label), value: num(value) }));
  const departments = Array.isArray(executive.departments) ? executive.departments : [];

  return (
    <div className="space-y-5">
      <div className="grid gap-3 sm:grid-cols-2 xl:grid-cols-4">
        {cards.map(([label, value, hint]) => (
          <Stat
            key={String(label)}
            label={String(label)}
            value={String(num(value))}
            hint={String(hint)}
          />
        ))}
      </div>
      <div className="grid gap-4 xl:grid-cols-2">
        <AdminPanel>
          <h2 className="font-display text-lg font-bold">Booking status</h2>
          <div className="mt-4">
            <Bars data={bars} />
          </div>
        </AdminPanel>
        <AdminPanel>
          <h2 className="font-display text-lg font-bold">Department activity</h2>
          <p className="mt-1 text-xs text-muted-foreground">
            A booking that includes more than one department is counted in each of those
            departments. The booking total above counts it once.
          </p>
          <div className="mt-4">
            <RecordTable
              columns={[
                { key: "department", label: "Department" },
                { key: "bookings", label: "Bookings" },
                { key: "transfers", label: "Transfers" },
                { key: "cargoOrders", label: "Cargo" },
                { key: "openTickets", label: "Open tickets" },
              ]}
              rows={departments.map((row) => ({
                department: labelFor(String(row.department ?? "")),
                bookings: row.bookings == null ? "—" : num(row.bookings),
                transfers: row.transfers == null ? "—" : num(row.transfers),
                cargoOrders: row.cargoOrders == null ? "—" : num(row.cargoOrders),
                openTickets: row.openTickets == null ? "—" : num(row.openTickets),
              }))}
            />
          </div>
        </AdminPanel>
      </div>
    </div>
  );
}

function FinanceSection({ report }: { report: ReportPayload }) {
  const finance = report.finance ?? {};
  const amounts = verifiedAmounts(report);
  const trend = (Array.isArray(finance.trend) ? finance.trend : []).map((row) => ({
    label: `${String(row.day ?? "")} ${String(row.currency ?? "")}`.trim(),
    value: num(row.amount),
  }));
  return (
    <div className="space-y-5">
      <div className="grid gap-3 sm:grid-cols-2 xl:grid-cols-3">
        {amounts.length === 0 && (
          <Stat
            label="Verified payments"
            value="None"
            hint="No verified payment was recorded in this period"
          />
        )}
        {amounts.map((row) => (
          <Stat
            key={row.currency}
            label={`Verified ${row.currency}`}
            value={reportMoney(row.verified, row.currency)}
            hint={periodChange(row.verified, row.previous)}
          />
        ))}
        {amounts.map((row) => (
          <Stat
            key={`${row.currency}-pending`}
            label={`Pending ${row.currency}`}
            value={reportMoney(row.pending, row.currency)}
            hint="Pending and under review. Not received revenue."
          />
        ))}
        {amounts.map((row) => (
          <Stat
            key={`${row.currency}-refunded`}
            label={`Refunded ${row.currency}`}
            value={reportMoney(row.refunded, row.currency)}
            hint="Refunded amounts are kept separate from received revenue."
          />
        ))}
        {(Array.isArray(finance.quotedByCurrency) && finance.quotedByCurrency.length
          ? finance.quotedByCurrency
          : [{ currency: "ZMW", amount: finance.quoted }]
        ).map((row) => (
          <Stat
            key={`quoted-${String(row.currency)}`}
            label={`Quoted ${String(row.currency ?? "ZMW")}`}
            value={
              row.amount == null
                ? "None"
                : reportMoney(num(row.amount), String(row.currency ?? "ZMW"))
            }
            hint="Booking totals opened in this period. Not money received."
          />
        ))}
        {(Array.isArray(finance.outstandingByCurrency) && finance.outstandingByCurrency.length
          ? finance.outstandingByCurrency
          : [{ currency: "ZMW", amount: finance.outstanding }]
        ).map((row) => (
          <Stat
            key={`outstanding-${String(row.currency)}`}
            label={`Outstanding ${String(row.currency ?? "ZMW")}`}
            value={
              row.amount == null
                ? "None"
                : reportMoney(num(row.amount), String(row.currency ?? "ZMW"))
            }
            hint="Quoted total minus verified payments in the same currency."
          />
        ))}
      </div>
      <div className="grid gap-4 xl:grid-cols-2">
        <AdminPanel>
          <h2 className="font-display text-lg font-bold">Verified revenue by day</h2>
          <div className="mt-4">
            <Bars data={trend} />
          </div>
        </AdminPanel>
        <AdminPanel>
          <h2 className="font-display text-lg font-bold">Revenue by service</h2>
          <p className="mt-1 text-xs text-muted-foreground">
            A payment on a booking with more than one service is counted once, under mixed services.
          </p>
          <div className="mt-4 space-y-2 text-sm">
            {groupedAmounts(finance.byCategory).map((row) => (
              <div
                key={`${row.currency}-${row.label}`}
                className="flex items-center justify-between gap-3 border-b border-border/70 py-2"
              >
                <span>{row.label}</span>
                <span className="font-semibold">
                  {reportMoney(row.amount, row.currency || "ZMW")}
                </span>
              </div>
            ))}
            {groupedAmounts(finance.byCategory).length === 0 && (
              <p className="text-muted-foreground">No verified payments in this period.</p>
            )}
          </div>
        </AdminPanel>
      </div>
      <AdminPanel>
        <h2 className="font-display text-lg font-bold">Revenue by department</h2>
        <div className="mt-4 space-y-2 text-sm">
          {groupedAmounts(finance.byDepartment).map((row) => (
            <div
              key={`${row.currency}-${row.label}`}
              className="flex items-center justify-between gap-3 border-b border-border/70 py-2"
            >
              <span>{row.label}</span>
              <span className="font-semibold">
                {reportMoney(row.amount, row.currency || "ZMW")}
              </span>
            </div>
          ))}
          {groupedAmounts(finance.byDepartment).length === 0 && (
            <p className="text-muted-foreground">No verified payments in this period.</p>
          )}
        </div>
      </AdminPanel>
      <AdminPanel>
        <h2 className="mb-4 font-display text-lg font-bold">Payment history</h2>
        <RecordTable
          columns={[
            { key: "recordedOn", label: "Recorded" },
            { key: "reference", label: "Reference" },
            { key: "customer", label: "Customer" },
            { key: "bookingReference", label: "Booking" },
            { key: "status", label: "Status" },
            { key: "currency", label: "Currency" },
            { key: "amount", label: "Amount" },
          ]}
          rows={Array.isArray(finance.rows) ? finance.rows : []}
        />
      </AdminPanel>
    </div>
  );
}

function SimpleSection({
  cards,
  chart,
  columns,
  rows,
}: {
  cards: { label: string; value: string; hint: string }[];
  chart?: { title: string; data: { label: string; value: number }[]; note?: string };
  columns: { key: string; label: string }[];
  rows: Record<string, unknown>[];
}) {
  return (
    <div className="space-y-5">
      <div className="grid gap-3 sm:grid-cols-2 xl:grid-cols-4">
        {cards.map((card) => (
          <Stat key={card.label} {...card} />
        ))}
      </div>
      {chart && (
        <AdminPanel>
          <h2 className="font-display text-lg font-bold">{chart.title}</h2>
          {chart.note && <p className="mt-1 text-xs text-muted-foreground">{chart.note}</p>}
          <div className="mt-4">
            <Bars data={chart.data} />
          </div>
        </AdminPanel>
      )}
      <AdminPanel>
        <RecordTable columns={columns} rows={rows} />
      </AdminPanel>
    </div>
  );
}

function SectionBody({ section, report }: { section: ReportSectionId; report: ReportPayload }) {
  if (section === "executive") return <ExecutiveSection report={report} />;
  if (section === "finance") return <FinanceSection report={report} />;
  if (section === "bookings") {
    const bookings = report.bookings ?? {};
    return (
      <SimpleSection
        cards={[
          {
            label: "Bookings",
            value: String(num(bookings.total)),
            hint: periodChange(num(bookings.total), numOrNull(bookings.previousTotal)),
          },
          {
            label: "Confirmed",
            value: String(num(bookings.confirmed)),
            hint: "Approved or in progress",
          },
          {
            label: "Pending",
            value: String(num(bookings.pending)),
            hint: "Waiting for a decision",
          },
          { label: "Completed", value: String(num(bookings.completed)), hint: "Finished" },
          { label: "Cancelled", value: String(num(bookings.cancelled)), hint: "Cancelled" },
        ]}
        chart={{
          title: "Bookings by service",
          note: "A booking with two services is counted in each service. The booking total counts it once.",
          data: groupedAmounts(bookings.byCategory).map((row) => ({
            label: row.label,
            value: row.bookings,
          })),
        }}
        columns={[
          { key: "openedOn", label: "Opened" },
          { key: "reference", label: "Reference" },
          { key: "customer", label: "Customer" },
          { key: "services", label: "Services" },
          { key: "status", label: "Status" },
          { key: "quotedAmount", label: "Quoted" },
        ]}
        rows={Array.isArray(bookings.rows) ? bookings.rows : []}
      />
    );
  }
  if (section === "transfers") {
    const transfers = report.transfers ?? {};
    return (
      <SimpleSection
        cards={[
          {
            label: "Transfers",
            value: String(num(transfers.total)),
            hint: "Airport transfer records",
          },
          { label: "Pending", value: String(num(transfers.pending)), hint: "Not yet confirmed" },
          {
            label: "Confirmed",
            value: String(num(transfers.confirmed)),
            hint: "Confirmed and not finished",
          },
          {
            label: "Completed",
            value: String(num(transfers.completed)),
            hint: "Finished transfers",
          },
          {
            label: "Cancelled",
            value: String(num(transfers.cancelled)),
            hint: "Cancelled transfers",
          },
          {
            label: "Driver assigned",
            value: String(num(transfers.withDriver)),
            hint: "Transfers with a driver name",
          },
          {
            label: "Vehicle assigned",
            value: String(num(transfers.withVehicle)),
            hint: "Transfers with a vehicle",
          },
        ]}
        chart={{
          title: "Transfer status",
          data: [
            { label: "Pending", value: num(transfers.pending) },
            { label: "Confirmed", value: num(transfers.confirmed) },
            { label: "Assigned", value: num(transfers.assigned) },
            { label: "In progress", value: num(transfers.inProgress) },
            { label: "Completed", value: num(transfers.completed) },
            { label: "Cancelled", value: num(transfers.cancelled) },
          ],
        }}
        columns={[
          { key: "openedOn", label: "Opened" },
          { key: "flight", label: "Flight" },
          { key: "airport", label: "Airport" },
          { key: "pickup", label: "Pickup" },
          { key: "status", label: "Status" },
          { key: "driver", label: "Driver" },
          { key: "vehicle", label: "Vehicle" },
        ]}
        rows={Array.isArray(transfers.rows) ? transfers.rows : []}
      />
    );
  }
  if (section === "cargo") {
    const cargo = report.cargo ?? {};
    return (
      <SimpleSection
        cards={[
          {
            label: "Cargo orders",
            value: String(num(cargo.orders)),
            hint: "Orders opened in this period",
          },
          {
            label: "Awaiting collection",
            value: String(num(cargo.awaitingCollection)),
            hint: "Orders still waiting to be collected",
          },
          {
            label: "In transit",
            value: String(num(cargo.inTransit)),
            hint: "Dispatched, in transit or out for delivery",
          },
          { label: "Delivered", value: String(num(cargo.delivered)), hint: "Delivered shipments" },
          {
            label: "Failed or returned",
            value: String(num(cargo.failedOrReturned)),
            hint: "Failed delivery or returned shipments",
          },
        ]}
        chart={{
          title: "Delivery performance",
          data: [
            { label: "Collection", value: num(cargo.awaitingCollection) },
            { label: "In transit", value: num(cargo.inTransit) },
            { label: "Delivered", value: num(cargo.delivered) },
            { label: "Failed or returned", value: num(cargo.failedOrReturned) },
          ],
        }}
        columns={[
          { key: "openedOn", label: "Opened" },
          { key: "reference", label: "Reference" },
          { key: "orderStatus", label: "Order" },
          { key: "shipmentStatus", label: "Shipment" },
          { key: "packages", label: "Packages" },
        ]}
        rows={Array.isArray(cargo.rows) ? cargo.rows : []}
      />
    );
  }
  if (section === "customers") {
    const customers = report.customers ?? {};
    return (
      <SimpleSection
        cards={[
          {
            label: "Registered customers",
            value: String(num(customers.registered)),
            hint: "Customers registered by the end of this period",
          },
          {
            label: "New registrations",
            value: String(num(customers.newRegistrations)),
            hint: "Profiles created in this period",
          },
          {
            label: "Active customers",
            value: String(num(customers.activeInPeriod)),
            hint: "Customers with a booking in this period",
          },
        ]}
        columns={[
          { key: "registeredOn", label: "Registered" },
          { key: "customer", label: "Customer" },
          { key: "status", label: "Status" },
          { key: "bookingsInPeriod", label: "Bookings" },
        ]}
        rows={Array.isArray(customers.rows) ? customers.rows : []}
      />
    );
  }
  if (section === "employees") {
    const employees = report.employees ?? {};
    const people = Array.isArray(employees.rows) ? employees.rows : [];
    return (
      <SimpleSection
        cards={[
          {
            label: "Approved employees",
            value: String(num(employees.approved)),
            hint: "Approved and on record by the end of this period",
          },
          {
            label: "Pending employees",
            value: String(num(employees.pending)),
            hint: "Applications still waiting",
          },
          {
            label: "Suspended",
            value: String(num(employees.suspended)),
            hint: "Suspended accounts",
          },
          {
            label: "New in period",
            value: String(num(employees.newInPeriod)),
            hint: "Employee records created in this period",
          },
        ]}
        chart={{
          title: "Employees by department",
          data: groupedAmounts(
            (Array.isArray(employees.byDepartment) ? employees.byDepartment : []).map((row) => ({
              label: String(row.department ?? ""),
              bookings: row.approved,
            })),
          ).map((row) => ({ label: row.label, value: row.bookings })),
        }}
        columns={
          people.length
            ? [
                { key: "employee", label: "Employee" },
                { key: "reference", label: "Reference" },
                { key: "department", label: "Department" },
                { key: "role", label: "Role" },
                { key: "jobTitle", label: "Position" },
                { key: "status", label: "Status" },
              ]
            : [
                { key: "department", label: "Department" },
                { key: "approved", label: "Approved" },
                { key: "pending", label: "Pending" },
                { key: "total", label: "Total" },
              ]
        }
        rows={
          people.length
            ? people
            : Array.isArray(employees.byDepartment)
              ? employees.byDepartment
              : []
        }
      />
    );
  }
  const support = report.support ?? {};
  const average = numOrNull(support.averageResolutionHours);
  return (
    <SimpleSection
      cards={[
        {
          label: "Tickets",
          value: String(num(support.total)),
          hint: "Conversations opened in this period",
        },
        { label: "Open", value: String(num(support.open)), hint: "Not resolved or closed" },
        {
          label: "Resolved",
          value: String(num(support.resolved)),
          hint: `${num(support.closed)} closed`,
        },
        { label: "Escalated", value: String(num(support.escalated)), hint: "Marked escalated" },
        {
          label: "Average resolution",
          value: average == null ? "Not available" : `${average} h`,
          hint: "Uses the last update on resolved or closed tickets",
        },
      ]}
      chart={{
        title: "Tickets by department",
        data: (Array.isArray(support.byDepartment) ? support.byDepartment : []).map((row) => ({
          label: labelFor(String(row.department ?? "")),
          value: num(row.tickets),
        })),
      }}
      columns={[
        { key: "openedOn", label: "Opened" },
        { key: "reference", label: "Reference" },
        { key: "subject", label: "Subject" },
        { key: "category", label: "Category" },
        { key: "department", label: "Department" },
        { key: "status", label: "Status" },
        { key: "priority", label: "Priority" },
      ]}
      rows={Array.isArray(support.rows) ? support.rows : []}
    />
  );
}

export function ReportsDashboard() {
  const initial = reportPresetRange("month");
  const [preset, setPreset] = useState<ReportPreset>("month");
  const [from, setFrom] = useState(initial.from);
  const [to, setTo] = useState(initial.to);
  const [department, setDepartment] = useState("all");
  const [category, setCategory] = useState("all");
  const [status, setStatus] = useState("all");
  const [section, setSection] = useState<ReportSectionId>("executive");
  const [exporting, setExporting] = useState<string | null>(null);
  const range = preset === "custom" ? { from, to } : reportPresetRange(preset);
  const query = useMemo<ReportQuery>(
    () => ({
      from: range.from,
      to: range.to,
      department,
      category,
      status,
    }),
    [range.from, range.to, department, category, status],
  );
  const reportQuery = useAdminReport(query);
  const report = reportQuery.data;
  useRealtimeInvalidate("admin-reports", LIVE_TABLES);

  useEffect(() => {
    if (!report?.allowed?.length) return;
    if (!report.allowed.includes(section)) {
      setSection(report.allowed[0] as ReportSectionId);
    }
  }, [report, section]);

  async function download(format: "pdf" | "xlsx" | "csv") {
    setExporting(format);
    try {
      const payload = await exportAdminReport(query, section, format);
      const document = buildReportDocument(
        payload,
        section,
        lusakaGeneratedAt(),
        category === "all" ? "" : category,
        status === "all" ? "" : status,
      );
      const extension = format === "xlsx" ? "xlsx" : format;
      const filename = reportFilename(section, extension, query.from, query.to);
      if (format === "csv") saveFile(reportCsv(document), filename, "text/csv;charset=utf-8");
      if (format === "xlsx") {
        saveFile(
          reportXlsx(document),
          filename,
          "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet",
        );
      }
      if (format === "pdf") saveFile(reportPdf(document), filename, "application/pdf");
      toast.success("Report downloaded");
    } catch (error) {
      toast.error(errorText(error));
    } finally {
      setExporting(null);
    }
  }

  const allowed = REPORT_SECTIONS.filter((item) => report?.allowed?.includes(item.id));
  const locked = Boolean(report?.lockedDepartment);

  return (
    <div className="space-y-6">
      <AdminPageHeading
        eyebrow="BKS Investment Group"
        title="Reports & Analytics"
        description="Live operational and financial figures from the records already in the portal. Verified revenue counts approved payments only."
      />
      <AdminPanel>
        <div className="grid gap-3 md:grid-cols-2 xl:grid-cols-3">
          <label className="grid gap-1 text-sm">
            <span className="text-xs font-semibold text-muted-foreground">Period</span>
            <select
              className={FIELD}
              value={preset}
              onChange={(event) => {
                const next = event.target.value as ReportPreset;
                setPreset(next);
                if (next !== "custom") {
                  const bounds = reportPresetRange(next);
                  setFrom(bounds.from);
                  setTo(bounds.to);
                }
              }}
            >
              {REPORT_PRESETS.map((item) => (
                <option key={item.id} value={item.id}>
                  {item.label}
                </option>
              ))}
            </select>
          </label>
          {preset === "custom" && (
            <>
              <label className="grid gap-1 text-sm">
                <span className="text-xs font-semibold text-muted-foreground">From</span>
                <Input type="date" value={from} onChange={(event) => setFrom(event.target.value)} />
              </label>
              <label className="grid gap-1 text-sm">
                <span className="text-xs font-semibold text-muted-foreground">To</span>
                <Input type="date" value={to} onChange={(event) => setTo(event.target.value)} />
              </label>
            </>
          )}
          <label className="grid gap-1 text-sm">
            <span className="text-xs font-semibold text-muted-foreground">Department</span>
            <select
              className={FIELD}
              value={locked ? report?.appliedDepartment || department : department}
              disabled={locked}
              onChange={(event) => setDepartment(event.target.value)}
            >
              {!locked && <option value="all">All departments</option>}
              {Object.entries(DEPARTMENT_LABEL).map(([value, label]) => (
                <option key={value} value={value}>
                  {label}
                </option>
              ))}
            </select>
          </label>
          <label className="grid gap-1 text-sm">
            <span className="text-xs font-semibold text-muted-foreground">Service category</span>
            <select
              className={FIELD}
              value={category}
              onChange={(event) => setCategory(event.target.value)}
            >
              <option value="all">All service categories</option>
              {Object.entries(SERVICE_CATEGORY_LABEL)
                .filter(([value]) => !["mixed", "unallocated", "unassigned"].includes(value))
                .map(([value, label]) => (
                  <option key={value} value={value}>
                    {label}
                  </option>
                ))}
            </select>
          </label>
          <label className="grid gap-1 text-sm">
            <span className="text-xs font-semibold text-muted-foreground">Record status</span>
            <select
              className={FIELD}
              value={status}
              onChange={(event) => setStatus(event.target.value)}
            >
              <option value="all">All statuses</option>
              {STATUS_FILTERS.map((value) => (
                <option key={value} value={value}>
                  {labelFor(value)}
                </option>
              ))}
            </select>
          </label>
        </div>
        <p className="mt-4 text-sm font-semibold">
          {formatPeriod(query.from, query.to)}
          {report?.previousPeriod?.from && report.previousPeriod.to
            ? `. Compared with ${report.previousPeriod.from} to ${report.previousPeriod.to}.`
            : ""}
        </p>
      </AdminPanel>

      {reportQuery.isLoading && <AdminSkeleton />}
      {reportQuery.isError && (
        <AdminPanel>
          <h2 className="font-display text-lg font-bold">This report could not be loaded</h2>
          <p className="mt-2 text-sm text-muted-foreground">{errorText(reportQuery.error)}</p>
          <Button className="mt-4" variant="gold" onClick={() => void reportQuery.refetch()}>
            Try again
          </Button>
        </AdminPanel>
      )}
      {report && (
        <>
          <div className="flex gap-2 overflow-x-auto pb-1">
            {allowed.map((item) => (
              <Button
                key={item.id}
                type="button"
                variant={section === item.id ? "gold" : "outline"}
                className="shrink-0"
                onClick={() => setSection(item.id)}
              >
                {item.title.replace(" report", "").replace(" performance", "")}
              </Button>
            ))}
          </div>
          <div className="flex flex-wrap gap-2">
            <Button
              type="button"
              variant="outline"
              disabled={Boolean(exporting)}
              onClick={() => void download("pdf")}
            >
              <FileText className="size-4" />
              {exporting === "pdf" ? "Preparing PDF" : "Download PDF"}
            </Button>
            <Button
              type="button"
              variant="outline"
              disabled={Boolean(exporting)}
              onClick={() => void download("xlsx")}
            >
              <FileSpreadsheet className="size-4" />
              {exporting === "xlsx" ? "Preparing Excel" : "Download Excel"}
            </Button>
            <Button
              type="button"
              variant="outline"
              disabled={Boolean(exporting)}
              onClick={() => void download("csv")}
            >
              <Download className="size-4" />
              {exporting === "csv" ? "Preparing CSV" : "Download CSV"}
            </Button>
          </div>
          <SectionBody key={section} section={section} report={report} />
        </>
      )}
    </div>
  );
}
