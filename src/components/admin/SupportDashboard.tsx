import { useEffect, useMemo, useState } from "react";
import { LifeBuoy, Search } from "lucide-react";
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
import { useMyRoles } from "@/hooks/useAdmin";
import {
  useSupportActions,
  useSupportCenter,
  type SupportRequest,
  type SupportTicket,
} from "@/hooks/useSupportAdmin";
import { canAssignSupport, canHandleSupport, canManageServiceRequests } from "@/lib/access";
import { inDateRange, lusakaStamp, pageOf } from "@/lib/cargo-admin";
import {
  SUPPORT_CATEGORIES,
  SUPPORT_PRIORITIES,
  SUPPORT_STATUS_LABEL,
  allowedSupportTargets,
  countSupport,
  type SupportStatus,
} from "@/lib/support-admin";

const PAGE_SIZE = 8;
const FIELD = "h-10 rounded-md border border-input bg-background px-3";
const DEPARTMENTS = ["administration", "finance", "operations", "support", "housekeeping"] as const;
const REQUEST_STATUSES = ["new", "in_review", "approved", "rejected", "closed"] as const;

type Tab = "overview" | "tickets" | "complaints" | "requests";

function message(error: unknown) {
  return error instanceof Error ? error.message : "The support record could not be saved";
}

function lusakaInput(value: string | null) {
  if (!value) return "";
  const parts = new Intl.DateTimeFormat("en-CA", {
    timeZone: "Africa/Lusaka",
    year: "numeric",
    month: "2-digit",
    day: "2-digit",
    hour: "2-digit",
    minute: "2-digit",
    hourCycle: "h23",
  }).formatToParts(new Date(value));
  const part = (type: string) => parts.find((item) => item.type === type)?.value ?? "";
  return `${part("year")}-${part("month")}-${part("day")}T${part("hour")}:${part("minute")}`;
}

export function SupportDashboard() {
  const access = useMyRoles();
  const query = useSupportCenter(access.roles);
  const actions = useSupportActions(access.roles);
  const handle = canHandleSupport(access.roles);
  const assign = canAssignSupport(access.roles);
  const manageRequests = canManageServiceRequests(access.roles);
  const financeOnly = (access.roles ?? []).includes("finance") && !handle && !manageRequests;
  const [tab, setTab] = useState<Tab>("overview");
  const [from, setFrom] = useState("");
  const [to, setTo] = useState("");
  const [search, setSearch] = useState("");
  const [status, setStatus] = useState<SupportStatus | "all">("all");
  const [priority, setPriority] = useState("all");
  const [department, setDepartment] = useState("all");
  const [assignment, setAssignment] = useState("all");
  const [page, setPage] = useState(1);
  const [selectedId, setSelectedId] = useState<string | null>(null);
  const [creating, setCreating] = useState(false);
  const [confirm, setConfirm] = useState<SupportStatus | null>(null);

  const dated = useMemo(() => {
    return (query.data?.tickets ?? []).filter((row) => {
      if (financeOnly && row.category !== "Payment Enquiry") return false;
      return inDateRange(row.created_at, from, to);
    });
  }, [financeOnly, from, query.data?.tickets, to]);
  const counts = useMemo(
    () => countSupport(dated, query.data?.me ?? null),
    [dated, query.data?.me],
  );
  const filtered = useMemo(() => {
    const term = search.trim().toLowerCase();
    return dated.filter((row) => {
      if (tab === "complaints" && row.category !== "Complaint") return false;
      if (status !== "all" && row.support_status !== status) return false;
      if (priority !== "all" && row.priority !== priority) return false;
      if (department !== "all" && row.department !== department) return false;
      if (assignment === "mine" && row.assigned_to !== query.data?.me) return false;
      if (assignment === "unassigned" && row.assigned_to) return false;
      if (!term) return true;
      const person = row.user_id ? query.data?.people.get(row.user_id) : undefined;
      return [
        row.reference,
        row.subject,
        row.category,
        person?.full_name,
        person?.email,
        person?.phone,
      ]
        .filter(Boolean)
        .join(" ")
        .toLowerCase()
        .includes(term);
    });
  }, [
    assignment,
    dated,
    department,
    priority,
    query.data?.me,
    query.data?.people,
    search,
    status,
    tab,
  ]);
  const paged = pageOf(filtered, page, PAGE_SIZE);
  const selected = filtered.find((row) => row.id === selectedId) ?? null;
  const requests = useMemo(() => {
    return (query.data?.requests ?? []).filter((row) => {
      if (!financeOnly) return true;
      return row.type === "get_cash" || row.type === "enquiry";
    });
  }, [financeOnly, query.data?.requests]);

  useEffect(() => {
    if (!selected) return;
    actions.markRead.mutate(selected.id);
    // Mark the open ticket once. The mutation identity changes after refresh.
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [selected?.id]);

  if (query.isLoading || access.loading) return <AdminSkeleton />;
  if (query.isError) {
    return (
      <AdminPanel>
        <p className="text-sm text-destructive">{message(query.error)}</p>
      </AdminPanel>
    );
  }

  const people = query.data?.people;
  const nameOf = (id: string | null) => {
    if (!id) return "Unassigned";
    const person = people?.get(id);
    return person?.full_name || person?.email || "Staff member";
  };

  return (
    <div className="space-y-6">
      <AdminPageHeading
        eyebrow="Administration"
        title="Support Centre"
        description="Live tickets, complaints and service requests. Customer conversations stay on the existing support records."
        action={
          handle ? (
            <Button variant="gold" onClick={() => setCreating((open) => !open)}>
              <LifeBuoy className="h-4 w-4" />
              New ticket
            </Button>
          ) : undefined
        }
      />
      <div className="flex flex-wrap gap-2">
        {(
          [
            ["overview", "Overview"],
            ["tickets", "Tickets"],
            ["complaints", "Complaints"],
            ["requests", "Service requests"],
          ] as const
        ).map(([key, label]) => (
          <Button
            key={key}
            variant={tab === key ? "gold" : "outline"}
            onClick={() => {
              setTab(key);
              setPage(1);
            }}
          >
            {label}
          </Button>
        ))}
      </div>
      <FilterBar
        from={from}
        to={to}
        search={search}
        status={status}
        priority={priority}
        department={department}
        assignment={assignment}
        onChange={(patch) => {
          if (patch.from !== undefined) setFrom(patch.from);
          if (patch.to !== undefined) setTo(patch.to);
          if (patch.search !== undefined) setSearch(patch.search);
          if (patch.status !== undefined) setStatus(patch.status);
          if (patch.priority !== undefined) setPriority(patch.priority);
          if (patch.department !== undefined) setDepartment(patch.department);
          if (patch.assignment !== undefined) setAssignment(patch.assignment);
          setPage(1);
        }}
      />
      {tab === "overview" && (
        <div className="grid gap-3 sm:grid-cols-2 xl:grid-cols-4">
          <Stat label="Total tickets" value={counts.total} />
          <Stat label="Open tickets" value={counts.open} />
          <Stat label="New tickets" value={counts.fresh} />
          <Stat label="Unassigned tickets" value={counts.unassigned} />
          <Stat label="Assigned to me" value={counts.mine} />
          <Stat label="Awaiting staff" value={counts.awaitingStaff} />
          <Stat label="Awaiting customer" value={counts.awaitingCustomer} />
          <Stat label="Resolved tickets" value={counts.resolved} />
          <Stat label="Closed tickets" value={counts.closed} />
          <Stat label="Escalated complaints" value={counts.escalatedComplaints} />
          <Stat label="Overdue tickets" value={counts.overdue} />
        </div>
      )}
      {creating && handle && (
        <CreateTicket
          customers={query.data?.customers ?? []}
          pending={actions.createTicket.isPending}
          onCreate={async (input) => {
            try {
              await actions.createTicket.mutateAsync(input);
              toast.success("Support ticket created");
              setCreating(false);
              setTab("tickets");
            } catch (error) {
              toast.error(message(error));
            }
          }}
        />
      )}
      {tab !== "requests" && (
        <div className="grid gap-6 xl:grid-cols-[minmax(0,1.2fr)_minmax(0,0.8fr)]">
          <AdminPanel>
            <div className="overflow-x-auto">
              <table className="w-full min-w-[720px] text-left text-sm">
                <thead className="text-xs uppercase tracking-wide text-muted-foreground">
                  <tr>
                    <th className="px-2 py-2">Reference</th>
                    <th className="px-2 py-2">Customer</th>
                    <th className="px-2 py-2">Subject</th>
                    <th className="px-2 py-2">Status</th>
                    <th className="px-2 py-2">Priority</th>
                    <th className="px-2 py-2">Assigned</th>
                  </tr>
                </thead>
                <tbody>
                  {paged.rows.map((row) => (
                    <tr
                      key={row.id}
                      className="cursor-pointer border-t border-border hover:bg-muted/40"
                      onClick={() => setSelectedId(row.id)}
                    >
                      <td className="px-2 py-3 font-medium">{row.reference}</td>
                      <td className="px-2 py-3">{nameOf(row.user_id)}</td>
                      <td className="px-2 py-3">{row.subject}</td>
                      <td className="px-2 py-3">
                        <StatusPill
                          status={row.support_status}
                          label={
                            SUPPORT_STATUS_LABEL[row.support_status as SupportStatus] ??
                            row.support_status
                          }
                        />
                      </td>
                      <td className="px-2 py-3 capitalize">{row.priority}</td>
                      <td className="px-2 py-3">{nameOf(row.assigned_to)}</td>
                    </tr>
                  ))}
                </tbody>
              </table>
            </div>
            {filtered.length === 0 && (
              <p className="px-2 py-8 text-sm text-muted-foreground">
                No support tickets match these filters.
              </p>
            )}
            <Pager page={paged.current} pages={paged.pages} onPage={setPage} />
          </AdminPanel>
          {selected ? (
            <TicketDetail
              ticket={selected}
              messages={(query.data?.messages ?? []).filter(
                (row) => row.conversation_id === selected.id,
              )}
              nameOf={nameOf}
              staff={query.data?.staff ?? []}
              me={query.data?.me ?? null}
              handle={handle}
              assign={assign}
              pending={actions.updateTicket.isPending || actions.sendMessage.isPending}
              onSave={async (input) => {
                try {
                  await actions.updateTicket.mutateAsync(input);
                  toast.success("Support ticket updated");
                  setConfirm(null);
                } catch (error) {
                  toast.error(message(error));
                }
              }}
              onReply={async (body, internal) => {
                try {
                  await actions.sendMessage.mutateAsync({
                    conversationId: selected.id,
                    body,
                    internal,
                  });
                  toast.success(internal ? "Internal note added" : "Reply sent");
                } catch (error) {
                  toast.error(message(error));
                }
              }}
              confirm={confirm}
              setConfirm={setConfirm}
              history={(query.data?.history ?? []).filter((row) => row.entity_id === selected.id)}
            />
          ) : (
            <AdminPanel>
              <p className="text-sm text-muted-foreground">
                Select a ticket to read the conversation.
              </p>
            </AdminPanel>
          )}
        </div>
      )}
      {tab === "requests" && (
        <RequestBoard
          requests={requests}
          nameOf={nameOf}
          staff={query.data?.staff ?? []}
          manage={manageRequests}
          pending={actions.updateRequest.isPending}
          onSave={async (input) => {
            try {
              await actions.updateRequest.mutateAsync(input);
              toast.success("Service request updated");
            } catch (error) {
              toast.error(message(error));
            }
          }}
        />
      )}
    </div>
  );
}

function FilterBar({
  from,
  to,
  search,
  status,
  priority,
  department,
  assignment,
  onChange,
}: {
  from: string;
  to: string;
  search: string;
  status: SupportStatus | "all";
  priority: string;
  department: string;
  assignment: string;
  onChange: (patch: {
    from?: string;
    to?: string;
    search?: string;
    status?: SupportStatus | "all";
    priority?: string;
    department?: string;
    assignment?: string;
  }) => void;
}) {
  return (
    <div className="grid gap-3 md:grid-cols-2 xl:grid-cols-4">
      <label className="grid gap-1 text-sm">
        <span className="text-xs font-semibold text-muted-foreground">From</span>
        <Input
          type="date"
          value={from}
          onChange={(event) => onChange({ from: event.target.value })}
        />
      </label>
      <label className="grid gap-1 text-sm">
        <span className="text-xs font-semibold text-muted-foreground">To</span>
        <Input type="date" value={to} onChange={(event) => onChange({ to: event.target.value })} />
      </label>
      <label className="grid gap-1 text-sm xl:col-span-2">
        <span className="text-xs font-semibold text-muted-foreground">Search</span>
        <div className="relative">
          <Search className="absolute left-3 top-1/2 h-4 w-4 -translate-y-1/2 text-muted-foreground" />
          <Input
            className="pl-9"
            value={search}
            placeholder="Reference, subject or customer"
            onChange={(event) => onChange({ search: event.target.value })}
          />
        </div>
      </label>
      <label className="grid gap-1 text-sm">
        <span className="text-xs font-semibold text-muted-foreground">Status</span>
        <select
          className={FIELD}
          value={status}
          onChange={(event) => onChange({ status: event.target.value as SupportStatus | "all" })}
        >
          <option value="all">All statuses</option>
          {Object.entries(SUPPORT_STATUS_LABEL).map(([value, label]) => (
            <option key={value} value={value}>
              {label}
            </option>
          ))}
        </select>
      </label>
      <label className="grid gap-1 text-sm">
        <span className="text-xs font-semibold text-muted-foreground">Priority</span>
        <select
          className={FIELD}
          value={priority}
          onChange={(event) => onChange({ priority: event.target.value })}
        >
          <option value="all">All priorities</option>
          {SUPPORT_PRIORITIES.map((value) => (
            <option key={value} value={value}>
              {value}
            </option>
          ))}
        </select>
      </label>
      <label className="grid gap-1 text-sm">
        <span className="text-xs font-semibold text-muted-foreground">Department</span>
        <select
          className={FIELD}
          value={department}
          onChange={(event) => onChange({ department: event.target.value })}
        >
          <option value="all">All departments</option>
          {DEPARTMENTS.map((value) => (
            <option key={value} value={value}>
              {value}
            </option>
          ))}
        </select>
      </label>
      <label className="grid gap-1 text-sm">
        <span className="text-xs font-semibold text-muted-foreground">Assignment</span>
        <select
          className={FIELD}
          value={assignment}
          onChange={(event) => onChange({ assignment: event.target.value })}
        >
          <option value="all">All assignments</option>
          <option value="mine">Assigned to me</option>
          <option value="unassigned">Unassigned</option>
        </select>
      </label>
    </div>
  );
}

function CreateTicket({
  customers,
  pending,
  onCreate,
}: {
  customers: { id: string; full_name: string | null; email: string; phone: string | null }[];
  pending: boolean;
  onCreate: (input: {
    customerId: string;
    subject: string;
    category: string;
    priority: string;
    department: string | null;
    body: string;
    requestId: string;
  }) => Promise<void>;
}) {
  const [requestId] = useState(() => crypto.randomUUID());
  const [customerId, setCustomerId] = useState("");
  const [subject, setSubject] = useState("");
  const [category, setCategory] = useState<string>(SUPPORT_CATEGORIES[0]);
  const [priority, setPriority] = useState("normal");
  const [department, setDepartment] = useState("support");
  const [body, setBody] = useState("");
  return (
    <AdminPanel>
      <form
        className="grid gap-3 md:grid-cols-2"
        onSubmit={(event) => {
          event.preventDefault();
          void onCreate({
            customerId,
            subject,
            category,
            priority,
            department: department || null,
            body,
            requestId,
          });
        }}
      >
        <label className="grid gap-1 text-sm md:col-span-2">
          <span className="text-xs font-semibold text-muted-foreground">Customer</span>
          <select
            className={FIELD}
            required
            value={customerId}
            onChange={(event) => setCustomerId(event.target.value)}
          >
            <option value="">Select a customer</option>
            {customers.map((customer) => (
              <option key={customer.id} value={customer.id}>
                {customer.full_name || "Customer"} ·{" "}
                {customer.email || customer.phone || "No contact"}
              </option>
            ))}
          </select>
        </label>
        <label className="grid gap-1 text-sm">
          <span className="text-xs font-semibold text-muted-foreground">Subject</span>
          <Input required value={subject} onChange={(event) => setSubject(event.target.value)} />
        </label>
        <label className="grid gap-1 text-sm">
          <span className="text-xs font-semibold text-muted-foreground">Category</span>
          <select
            className={FIELD}
            value={category}
            onChange={(event) => setCategory(event.target.value)}
          >
            {SUPPORT_CATEGORIES.map((value) => (
              <option key={value} value={value}>
                {value}
              </option>
            ))}
          </select>
        </label>
        <label className="grid gap-1 text-sm">
          <span className="text-xs font-semibold text-muted-foreground">Priority</span>
          <select
            className={FIELD}
            value={priority}
            onChange={(event) => setPriority(event.target.value)}
          >
            {SUPPORT_PRIORITIES.map((value) => (
              <option key={value} value={value}>
                {value}
              </option>
            ))}
          </select>
        </label>
        <label className="grid gap-1 text-sm">
          <span className="text-xs font-semibold text-muted-foreground">Department</span>
          <select
            className={FIELD}
            value={department}
            onChange={(event) => setDepartment(event.target.value)}
          >
            {DEPARTMENTS.map((value) => (
              <option key={value} value={value}>
                {value}
              </option>
            ))}
          </select>
        </label>
        <label className="grid gap-1 text-sm md:col-span-2">
          <span className="text-xs font-semibold text-muted-foreground">Description</span>
          <Textarea required value={body} onChange={(event) => setBody(event.target.value)} />
        </label>
        <div>
          <Button type="submit" variant="gold" disabled={pending}>
            Create ticket
          </Button>
        </div>
      </form>
    </AdminPanel>
  );
}

function TicketDetail({
  ticket,
  messages,
  nameOf,
  staff,
  me,
  handle,
  assign,
  pending,
  onSave,
  onReply,
  confirm,
  setConfirm,
  history,
}: {
  ticket: SupportTicket;
  messages: {
    id: string;
    sender_id: string | null;
    body: string | null;
    is_internal: boolean;
    attachment_name: string | null;
    created_at: string;
    read_at: string | null;
  }[];
  nameOf: (id: string | null) => string;
  staff: { id: string; full_name: string | null; email: string; department: string | null }[];
  me: string | null;
  handle: boolean;
  assign: boolean;
  pending: boolean;
  onSave: (input: {
    id: string;
    status: string;
    priority: string;
    category: string;
    department: string | null;
    assignee: string | null;
    resolution: string;
    dueAt: string | null;
  }) => Promise<void>;
  onReply: (body: string, internal: boolean) => Promise<void>;
  confirm: SupportStatus | null;
  setConfirm: (status: SupportStatus | null) => void;
  history: { id: string; action: string; actor_email: string | null; created_at: string }[];
}) {
  const [status, setStatus] = useState(ticket.support_status);
  const [priority, setPriority] = useState(ticket.priority);
  const [category, setCategory] = useState(ticket.category);
  const [department, setDepartment] = useState(ticket.department ?? "");
  const [assignee, setAssignee] = useState(ticket.assigned_to ?? "");
  const [resolution, setResolution] = useState(ticket.resolution_note ?? "");
  const [dueAt, setDueAt] = useState(lusakaInput(ticket.due_at));
  const [reply, setReply] = useState("");
  const [note, setNote] = useState("");
  useEffect(() => {
    setStatus(ticket.support_status);
    setPriority(ticket.priority);
    setCategory(ticket.category);
    setDepartment(ticket.department ?? "");
    setAssignee(ticket.assigned_to ?? "");
    setResolution(ticket.resolution_note ?? "");
    setDueAt(lusakaInput(ticket.due_at));
  }, [ticket]);
  const targets = allowedSupportTargets(ticket.support_status as SupportStatus);
  const assigneeChoices = assign
    ? staff
    : staff.filter((person) => person.id === me || person.id === ticket.assigned_to);
  const payload = {
    id: ticket.id,
    status,
    priority,
    category,
    department: department || null,
    assignee: assignee || null,
    resolution,
    dueAt: dueAt || null,
  };
  const customer = nameOf(ticket.user_id);
  return (
    <AdminPanel className="space-y-4">
      <div>
        <p className="font-display text-lg font-bold">{ticket.reference}</p>
        <p className="text-sm text-muted-foreground">{ticket.subject}</p>
      </div>
      <dl className="grid gap-2 text-sm sm:grid-cols-2">
        <Detail label="Customer" value={customer} />
        <Detail label="Category" value={ticket.category} />
        <Detail label="Opened" value={lusakaStamp(ticket.created_at)} />
        <Detail label="Updated" value={lusakaStamp(ticket.updated_at)} />
        <Detail
          label="Booking"
          value={ticket.booking_id ? ticket.booking_id.slice(0, 8) : "None"}
        />
        <Detail
          label="Cargo order"
          value={ticket.cargo_order_id ? ticket.cargo_order_id.slice(0, 8) : "None"}
        />
      </dl>
      {history.length > 0 && (
        <ul className="space-y-1 text-xs text-muted-foreground">
          {history.slice(0, 8).map((item) => (
            <li key={item.id}>
              {item.action.replace("conversations.", "").replaceAll("_", " ")} ·{" "}
              {item.actor_email || "Staff"} · {lusakaStamp(item.created_at)}
            </li>
          ))}
        </ul>
      )}
      <div className="max-h-80 space-y-3 overflow-y-auto pr-1">
        {messages.length === 0 && <p className="text-sm text-muted-foreground">No messages yet.</p>}
        {messages.map((item) => (
          <article
            key={item.id}
            className={
              item.is_internal
                ? "rounded-lg border border-[#FED320] bg-[#FEED62]/30 p-3"
                : "rounded-lg border border-border bg-background p-3"
            }
          >
            <p className="text-xs font-semibold">
              {nameOf(item.sender_id)}
              {item.is_internal ? " · Internal note" : ""}
              {item.sender_id === ticket.user_id ? " · Customer" : ""}
            </p>
            <p className="mt-1 whitespace-pre-wrap text-sm">{item.body}</p>
            {item.attachment_name && (
              <p className="mt-1 text-xs text-muted-foreground">
                Attachment: {item.attachment_name}
              </p>
            )}
            <p className="mt-1 text-xs text-muted-foreground">
              {lusakaStamp(item.created_at)}
              {item.read_at ? " · Read" : ""}
            </p>
          </article>
        ))}
      </div>
      {handle && (
        <>
          <form
            className="grid gap-2"
            onSubmit={(event) => {
              event.preventDefault();
              void onReply(reply, false).then(() => setReply(""));
            }}
          >
            <Textarea
              value={reply}
              placeholder="Reply the customer can see"
              onChange={(event) => setReply(event.target.value)}
            />
            <Button type="submit" variant="gold" disabled={pending || reply.trim() === ""}>
              Send reply
            </Button>
          </form>
          <form
            className="grid gap-2"
            onSubmit={(event) => {
              event.preventDefault();
              void onReply(note, true).then(() => setNote(""));
            }}
          >
            <Textarea
              value={note}
              placeholder="Private internal note"
              onChange={(event) => setNote(event.target.value)}
            />
            <Button type="submit" variant="outline" disabled={pending || note.trim() === ""}>
              Add internal note
            </Button>
          </form>
          <div className="grid gap-3 sm:grid-cols-2">
            <label className="grid gap-1 text-sm">
              <span className="text-xs font-semibold text-muted-foreground">Status</span>
              <select
                className={FIELD}
                value={status}
                onChange={(event) => setStatus(event.target.value)}
              >
                <option value={ticket.support_status}>
                  {SUPPORT_STATUS_LABEL[ticket.support_status as SupportStatus] ??
                    ticket.support_status}
                </option>
                {targets.map((value) => (
                  <option key={value} value={value}>
                    {SUPPORT_STATUS_LABEL[value]}
                  </option>
                ))}
              </select>
            </label>
            <label className="grid gap-1 text-sm">
              <span className="text-xs font-semibold text-muted-foreground">Priority</span>
              <select
                className={FIELD}
                value={priority}
                onChange={(event) => setPriority(event.target.value)}
              >
                {SUPPORT_PRIORITIES.map((value) => (
                  <option key={value} value={value}>
                    {value}
                  </option>
                ))}
              </select>
            </label>
            <label className="grid gap-1 text-sm sm:col-span-2">
              <span className="text-xs font-semibold text-muted-foreground">Category</span>
              <select
                className={FIELD}
                value={category}
                onChange={(event) => setCategory(event.target.value)}
              >
                {SUPPORT_CATEGORIES.map((value) => (
                  <option key={value} value={value}>
                    {value}
                  </option>
                ))}
              </select>
            </label>
            <label className="grid gap-1 text-sm">
              <span className="text-xs font-semibold text-muted-foreground">Department</span>
              <select
                className={FIELD}
                value={department}
                onChange={(event) => setDepartment(event.target.value)}
              >
                <option value="">No department</option>
                {DEPARTMENTS.map((value) => (
                  <option key={value} value={value}>
                    {value}
                  </option>
                ))}
              </select>
            </label>
            <label className="grid gap-1 text-sm">
              <span className="text-xs font-semibold text-muted-foreground">Assigned staff</span>
              <select
                className={FIELD}
                value={assignee}
                onChange={(event) => setAssignee(event.target.value)}
              >
                <option value="">Unassigned</option>
                {assignee && !assigneeChoices.some((person) => person.id === assignee) && (
                  <option value={assignee}>{nameOf(assignee)}</option>
                )}
                {me && !assign && <option value={me}>Assign to me</option>}
                {assigneeChoices.map((person) => (
                  <option key={person.id} value={person.id}>
                    {person.full_name || person.email}
                    {person.department ? ` · ${person.department}` : ""}
                  </option>
                ))}
              </select>
            </label>
            <label className="grid gap-1 text-sm sm:col-span-2">
              <span className="text-xs font-semibold text-muted-foreground">Due</span>
              <Input
                type="datetime-local"
                value={dueAt}
                onChange={(event) => setDueAt(event.target.value)}
              />
            </label>
            <label className="grid gap-1 text-sm sm:col-span-2">
              <span className="text-xs font-semibold text-muted-foreground">Resolution note</span>
              <Textarea
                value={resolution}
                onChange={(event) => setResolution(event.target.value)}
              />
            </label>
          </div>
          <Button
            variant="gold"
            disabled={pending || (status === "resolved" && resolution.trim() === "")}
            onClick={() => {
              if (status === "resolved" || status === "closed" || status === "escalated") {
                setConfirm(status as SupportStatus);
                return;
              }
              void onSave(payload);
            }}
          >
            Save ticket
          </Button>
          <AlertDialog open={confirm !== null} onOpenChange={(open) => !open && setConfirm(null)}>
            <AlertDialogContent>
              <AlertDialogHeader>
                <AlertDialogTitle>
                  {confirm === "resolved"
                    ? "Resolve this ticket?"
                    : confirm === "closed"
                      ? "Close this ticket?"
                      : "Escalate this ticket?"}
                </AlertDialogTitle>
                <AlertDialogDescription>
                  The conversation and earlier messages stay on the ticket.
                </AlertDialogDescription>
              </AlertDialogHeader>
              <AlertDialogFooter>
                <AlertDialogCancel>Back</AlertDialogCancel>
                <AlertDialogAction
                  onClick={(event) => {
                    event.preventDefault();
                    void onSave(payload);
                  }}
                >
                  Confirm
                </AlertDialogAction>
              </AlertDialogFooter>
            </AlertDialogContent>
          </AlertDialog>
        </>
      )}
    </AdminPanel>
  );
}

function RequestBoard({
  requests,
  nameOf,
  staff,
  manage,
  pending,
  onSave,
}: {
  requests: SupportRequest[];
  nameOf: (id: string | null) => string;
  staff: { id: string; full_name: string | null; email: string }[];
  manage: boolean;
  pending: boolean;
  onSave: (input: {
    id: string;
    status: SupportRequest["status"];
    assignee: string | null;
    notes: string;
  }) => Promise<void>;
}) {
  const [page, setPage] = useState(1);
  const paged = pageOf(requests, page, PAGE_SIZE);
  const [selected, setSelected] = useState<string | null>(null);
  const current = requests.find((row) => row.id === selected) ?? null;
  return (
    <div className="grid gap-6 xl:grid-cols-[minmax(0,1.1fr)_minmax(0,0.9fr)]">
      <AdminPanel>
        <div className="overflow-x-auto">
          <table className="w-full min-w-[680px] text-left text-sm">
            <thead className="text-xs uppercase tracking-wide text-muted-foreground">
              <tr>
                <th className="px-2 py-2">Reference</th>
                <th className="px-2 py-2">Customer</th>
                <th className="px-2 py-2">Type</th>
                <th className="px-2 py-2">Status</th>
                <th className="px-2 py-2">Opened</th>
              </tr>
            </thead>
            <tbody>
              {paged.rows.map((row) => (
                <tr
                  key={row.id}
                  className="cursor-pointer border-t border-border hover:bg-muted/40"
                  onClick={() => setSelected(row.id)}
                >
                  <td className="px-2 py-3 font-medium">{row.reference}</td>
                  <td className="px-2 py-3">{row.contact_name || nameOf(row.user_id)}</td>
                  <td className="px-2 py-3">{row.type.replaceAll("_", " ")}</td>
                  <td className="px-2 py-3">
                    <StatusPill status={row.status} label={row.status.replaceAll("_", " ")} />
                  </td>
                  <td className="px-2 py-3">{lusakaStamp(row.created_at)}</td>
                </tr>
              ))}
            </tbody>
          </table>
        </div>
        {requests.length === 0 && (
          <p className="px-2 py-8 text-sm text-muted-foreground">
            No service requests are waiting.
          </p>
        )}
        <Pager page={paged.current} pages={paged.pages} onPage={setPage} />
      </AdminPanel>
      <AdminPanel>
        {!current && <p className="text-sm text-muted-foreground">Select a service request.</p>}
        {current && (
          <RequestEditor
            request={current}
            staff={staff}
            manage={manage}
            pending={pending}
            nameOf={nameOf}
            onSave={onSave}
          />
        )}
      </AdminPanel>
    </div>
  );
}

function RequestEditor({
  request,
  staff,
  manage,
  pending,
  nameOf,
  onSave,
}: {
  request: SupportRequest;
  staff: { id: string; full_name: string | null; email: string }[];
  manage: boolean;
  pending: boolean;
  nameOf: (id: string | null) => string;
  onSave: (input: {
    id: string;
    status: SupportRequest["status"];
    assignee: string | null;
    notes: string;
  }) => Promise<void>;
}) {
  const [status, setStatus] = useState(request.status);
  const [assignee, setAssignee] = useState(request.assigned_to ?? "");
  const [notes, setNotes] = useState(request.staff_notes ?? "");
  useEffect(() => {
    setStatus(request.status);
    setAssignee(request.assigned_to ?? "");
    setNotes(request.staff_notes ?? "");
  }, [request]);
  return (
    <div className="space-y-3">
      <p className="font-display text-lg font-bold">{request.reference}</p>
      <p className="text-sm">{request.subject}</p>
      <p className="whitespace-pre-wrap text-sm text-muted-foreground">
        {request.message || "No description"}
      </p>
      <dl className="grid gap-2 text-sm sm:grid-cols-2">
        <Detail label="Customer" value={request.contact_name || nameOf(request.user_id)} />
        <Detail
          label="Contact"
          value={request.contact_email || request.contact_phone || "On the customer profile"}
        />
        <Detail label="Opened" value={lusakaStamp(request.created_at)} />
        <Detail label="Updated" value={lusakaStamp(request.updated_at)} />
      </dl>
      {manage ? (
        <form
          className="grid gap-3"
          onSubmit={(event) => {
            event.preventDefault();
            void onSave({ id: request.id, status, assignee: assignee || null, notes });
          }}
        >
          <label className="grid gap-1 text-sm">
            <span className="text-xs font-semibold text-muted-foreground">Status</span>
            <select
              className={FIELD}
              value={status}
              onChange={(event) => setStatus(event.target.value as SupportRequest["status"])}
            >
              {REQUEST_STATUSES.map((value) => (
                <option key={value} value={value}>
                  {value.replaceAll("_", " ")}
                </option>
              ))}
            </select>
          </label>
          <label className="grid gap-1 text-sm">
            <span className="text-xs font-semibold text-muted-foreground">Assigned staff</span>
            <select
              className={FIELD}
              value={assignee}
              onChange={(event) => setAssignee(event.target.value)}
            >
              <option value="">Unassigned</option>
              {staff.map((person) => (
                <option key={person.id} value={person.id}>
                  {person.full_name || person.email}
                </option>
              ))}
            </select>
          </label>
          <label className="grid gap-1 text-sm">
            <span className="text-xs font-semibold text-muted-foreground">Investigation notes</span>
            <Textarea value={notes} onChange={(event) => setNotes(event.target.value)} />
          </label>
          <Button type="submit" variant="gold" disabled={pending}>
            Save request
          </Button>
        </form>
      ) : (
        <p className="text-sm text-muted-foreground">
          Assigned to {nameOf(request.assigned_to)}. Status changes stay with operations and
          managers.
        </p>
      )}
    </div>
  );
}

function Detail({ label, value }: { label: string; value: string }) {
  return (
    <div>
      <dt className="text-xs font-semibold text-muted-foreground">{label}</dt>
      <dd>{value}</dd>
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
