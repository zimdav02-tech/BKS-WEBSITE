import { useEffect, useMemo, useState } from "react";
import { useQueryClient } from "@tanstack/react-query";
import { Search, Users } from "lucide-react";
import { toast } from "sonner";
import { AdminPageHeading, AdminPanel, AdminSkeleton } from "@/components/admin/AdminUI";
import { money, StatusPill } from "@/components/portal/status";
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
import { supabase } from "@/integrations/supabase/client";
import { deleteCustomerAccount } from "@/lib/security.functions";
import { useMyRoles, type AppRole } from "@/hooks/useAdmin";
import {
  useCustomerActions,
  useCustomerDetail,
  useCustomerDirectory,
} from "@/hooks/useCustomerAdmin";
import {
  canManageCustomerAccounts,
  canSeeCustomerPayments,
  canSeeCustomerSupport,
} from "@/lib/access";
import { inDateRange, lusakaStamp, pageOf } from "@/lib/cargo-admin";
import {
  CUSTOMER_STATUS_LABEL,
  countCustomers,
  customerCsv,
  verifiedPaymentTotal,
  type CustomerRow,
  type CustomerStatus,
} from "@/lib/customer-admin";

const PAGE_SIZE = 8;

function message(error: unknown) {
  return error instanceof Error ? error.message : "The customer record could not be saved";
}

export function CustomersDashboard() {
  const access = useMyRoles();
  const query = useCustomerDirectory(access.roles);
  const actions = useCustomerActions();
  const queryClient = useQueryClient();
  const manage = canManageCustomerAccounts(access.roles);
  const [from, setFrom] = useState("");
  const [to, setTo] = useState("");
  const [search, setSearch] = useState("");
  const [status, setStatus] = useState<CustomerStatus | "all">("all");
  const [page, setPage] = useState(1);
  const [selectedId, setSelectedId] = useState<string | null>(null);

  const dated = useMemo(
    () => (query.data ?? []).filter((row) => inDateRange(row.created_at, from, to)),
    [from, query.data, to],
  );
  const counts = useMemo(() => countCustomers(dated), [dated]);
  const filtered = useMemo(() => {
    const term = search.trim().toLowerCase();
    return dated.filter((row) => {
      if (status !== "all" && row.status !== status) return false;
      if (!term) return true;
      return [row.full_name, row.email, row.phone, row.id]
        .filter(Boolean)
        .join(" ")
        .toLowerCase()
        .includes(term);
    });
  }, [dated, search, status]);
  const paged = pageOf(filtered, page, PAGE_SIZE);
  const selected = filtered.find((row) => row.id === selectedId) ?? filtered[0] ?? null;

  if (query.isLoading || access.loading) return <AdminSkeleton />;
  if (query.isError) {
    return (
      <AdminPanel>
        <p className="text-sm text-destructive">
          Customers could not be loaded. {message(query.error)}
        </p>
        <Button className="mt-4" variant="outline" onClick={() => void query.refetch()}>
          Try again
        </Button>
      </AdminPanel>
    );
  }

  return (
    <div className="space-y-6">
      <AdminPageHeading
        eyebrow="Administration"
        title="Customers"
        description="Registered customer accounts, booking history and account status. Staff accounts stay in Employees."
      />
      {!manage && (
        <p className="rounded-lg border border-border bg-muted/40 px-4 py-3 text-sm text-muted-foreground">
          Account changes, suspension and closure stay with the Super Administrator.
        </p>
      )}
      <div className="grid gap-3 sm:grid-cols-2 lg:grid-cols-4">
        <label className="grid gap-1 text-sm">
          <span className="text-xs font-semibold text-muted-foreground">Registered from</span>
          <Input
            type="date"
            value={from}
            onChange={(event) => {
              setFrom(event.target.value);
              setPage(1);
            }}
          />
        </label>
        <label className="grid gap-1 text-sm">
          <span className="text-xs font-semibold text-muted-foreground">Registered to</span>
          <Input
            type="date"
            value={to}
            onChange={(event) => {
              setTo(event.target.value);
              setPage(1);
            }}
          />
        </label>
      </div>
      <div className="grid gap-3 sm:grid-cols-2 xl:grid-cols-4">
        <Stat label="Registered customers" value={counts.total} />
        <Stat label="Active customers" value={counts.active} />
        <Stat label="Suspended customers" value={counts.suspended} />
        <Stat label="New in the last 30 days" value={counts.recent} />
        <Stat label="With an active booking" value={counts.withActive} />
        <Stat label="With a completed booking" value={counts.withCompleted} />
        <Stat label="With a pending booking" value={counts.withPending} />
      </div>
      <AdminPanel>
        <div className="flex flex-col gap-3 lg:flex-row lg:items-end">
          <label className="relative block min-w-0 flex-1">
            <Search className="pointer-events-none absolute left-3 top-1/2 size-4 -translate-y-1/2 text-muted-foreground" />
            <Input
              className="pl-9"
              value={search}
              aria-label="Search customers"
              placeholder="Search name, email or phone"
              onChange={(event) => {
                setSearch(event.target.value);
                setPage(1);
              }}
            />
          </label>
          <label className="grid gap-1 text-sm">
            <span className="text-xs font-semibold text-muted-foreground">Account status</span>
            <select
              className="h-10 rounded-md border border-input bg-background px-3"
              value={status}
              onChange={(event) => {
                setStatus(event.target.value as CustomerStatus | "all");
                setPage(1);
              }}
            >
              <option value="all">All statuses</option>
              {Object.entries(CUSTOMER_STATUS_LABEL).map(([id, label]) => (
                <option key={id} value={id}>
                  {label}
                </option>
              ))}
            </select>
          </label>
          <Button
            variant="outline"
            onClick={() => {
              const blob = new Blob([customerCsv(filtered)], { type: "text/csv" });
              const url = URL.createObjectURL(blob);
              const link = document.createElement("a");
              link.href = url;
              link.download = "bks-customers.csv";
              link.click();
              URL.revokeObjectURL(url);
            }}
          >
            Export
          </Button>
        </div>
        {paged.rows.length === 0 ? (
          <div className="flex flex-col items-center py-14 text-center">
            <span className="grid size-12 place-items-center rounded-lg bg-accent">
              <Users className="size-5" />
            </span>
            <h2 className="mt-4 font-display text-lg font-bold">No customers match</h2>
            <p className="mt-1 max-w-md text-sm text-muted-foreground">
              The directory lists accounts that have the customer role and no staff role.
            </p>
          </div>
        ) : (
          <ul className="mt-5 space-y-3">
            {paged.rows.map((row) => (
              <li key={row.id}>
                <button
                  type="button"
                  onClick={() => setSelectedId(row.id)}
                  className={`w-full rounded-lg border p-3 text-left ${selected?.id === row.id ? "border-primary" : "border-border"}`}
                >
                  <div className="flex flex-wrap items-start justify-between gap-2">
                    <p className="font-medium">{row.full_name || "Unnamed customer"}</p>
                    <StatusPill
                      status={row.status}
                      label={CUSTOMER_STATUS_LABEL[row.status as CustomerStatus] ?? row.status}
                    />
                  </div>
                  <p className="mt-1 text-sm text-muted-foreground">
                    {row.email}
                    {row.phone ? ` · ${row.phone}` : ""}
                  </p>
                  <p className="mt-1 text-xs text-muted-foreground">
                    {row.booking_count} bookings · Joined {lusakaStamp(row.created_at)}
                    {row.latest_booking_at
                      ? ` · Latest booking ${lusakaStamp(row.latest_booking_at)}`
                      : ""}
                  </p>
                </button>
              </li>
            ))}
          </ul>
        )}
        <div className="mt-4 flex items-center justify-between text-sm">
          <p className="text-muted-foreground">
            Page {paged.current} of {paged.pages}
          </p>
          <div className="flex gap-2">
            <Button
              variant="outline"
              size="sm"
              disabled={paged.current <= 1}
              onClick={() => setPage((value) => value - 1)}
            >
              Previous
            </Button>
            <Button
              variant="outline"
              size="sm"
              disabled={paged.current >= paged.pages}
              onClick={() => setPage((value) => value + 1)}
            >
              Next
            </Button>
          </div>
        </div>
      </AdminPanel>
      {selected && (
        <CustomerProfile
          key={`${selected.id}-${selected.status}-${selected.full_name}`}
          customer={selected}
          manage={manage}
          roles={access.roles ?? []}
          seePayments={canSeeCustomerPayments(access.roles)}
          seeSupport={canSeeCustomerSupport(access.roles)}
          busy={actions.update.isPending || actions.status.isPending || actions.close.isPending}
          onSave={async (name, phone) => {
            try {
              await actions.update.mutateAsync({ id: selected.id, name, phone });
              toast.success("Customer profile saved");
            } catch (error) {
              toast.error("The profile was not saved", { description: message(error) });
            }
          }}
          onStatus={async (next, reason) => {
            try {
              await actions.status.mutateAsync({ id: selected.id, status: next, reason });
              toast.success(next === "suspended" ? "Customer suspended" : "Customer reactivated");
            } catch (error) {
              toast.error("The account status was not changed", { description: message(error) });
            }
          }}
          onDeleteAccount={async (password, confirmEmail) => {
            const result = await deleteCustomerAccount({
              data: { customerId: selected.id, password, confirmEmail },
            });
            if (!result.ok) {
              toast.error("The account was not deleted", { description: result.message });
              return;
            }
            toast.success(result.message);
            setSelectedId(null);
            await queryClient.invalidateQueries({ queryKey: ["admin", "customers"] });
          }}
          onCloseAccount={async (reason) => {
            try {
              await actions.close.mutateAsync({ id: selected.id, reason });
              toast.success("Customer account closed");
            } catch (error) {
              toast.error("The account was not closed", { description: message(error) });
            }
          }}
        />
      )}
    </div>
  );
}

function CustomerProfile({
  customer,
  roles,
  manage,
  seePayments,
  seeSupport,
  busy,
  onSave,
  onStatus,
  onCloseAccount,
  onDeleteAccount,
}: {
  customer: CustomerRow;
  roles: readonly AppRole[];
  manage: boolean;
  seePayments: boolean;
  seeSupport: boolean;
  busy: boolean;
  onSave: (name: string, phone: string) => Promise<void>;
  onStatus: (status: "active" | "suspended", reason: string) => Promise<void>;
  onCloseAccount: (reason: string) => Promise<void>;
  onDeleteAccount: (password: string, confirmEmail: string) => Promise<void>;
}) {
  const detail = useCustomerDetail(customer.id, roles);
  const [section, setSection] = useState<
    "personal" | "bookings" | "transfers" | "cargo" | "payments" | "support" | "activity"
  >("personal");
  const [name, setName] = useState(customer.full_name ?? "");
  const [phone, setPhone] = useState(customer.phone ?? "");
  const [reason, setReason] = useState("");
  const [confirm, setConfirm] = useState<"suspend" | "reactivate" | "close" | null>(null);
  const [deleteOpen, setDeleteOpen] = useState(false);
  const [deletePassword, setDeletePassword] = useState("");
  const [deleteEmail, setDeleteEmail] = useState("");
  const [deleteAck, setDeleteAck] = useState(false);
  const closed = customer.status === "anonymised";

  useEffect(() => {
    void supabase.rpc("note_customer_profile_view", { _customer_id: customer.id });
  }, [customer.id]);

  const verified = verifiedPaymentTotal(detail.data?.payments ?? []);
  const sections = [
    ["personal", "Personal"],
    ["bookings", "Bookings"],
    ["transfers", "Transfers"],
    ["cargo", "Cargo"],
    ["payments", "Payments"],
    ["support", "Support"],
    ["activity", "Activity"],
  ] as const;

  return (
    <AdminPanel>
      <div className="flex flex-wrap items-start justify-between gap-3">
        <div>
          <p className="font-mono text-xs text-muted-foreground">{customer.id}</p>
          <h2 className="mt-1 font-display text-xl font-bold">
            {customer.full_name || "Unnamed customer"}
          </h2>
        </div>
        <StatusPill
          status={customer.status}
          label={CUSTOMER_STATUS_LABEL[customer.status as CustomerStatus] ?? customer.status}
        />
      </div>
      <div className="mt-4 flex flex-wrap gap-2">
        {sections.map(([id, label]) => (
          <Button
            key={id}
            size="sm"
            variant={section === id ? "gold" : "outline"}
            onClick={() => setSection(id)}
          >
            {label}
          </Button>
        ))}
      </div>
      {detail.isLoading && (
        <p className="mt-4 text-sm text-muted-foreground">Loading this customer…</p>
      )}
      {section === "personal" && (
        <div className="mt-4 space-y-3 text-sm">
          <p>
            <span className="font-semibold">Email. </span>
            {customer.email}
          </p>
          <p>
            <span className="font-semibold">Phone. </span>
            {customer.phone || "No phone recorded"}
          </p>
          <p>
            <span className="font-semibold">Address. </span>No address is stored on the customer
            profile.
          </p>
          <p>
            <span className="font-semibold">Joined. </span>
            {lusakaStamp(customer.created_at)}
          </p>
          {manage && !closed && (
            <form
              className="grid gap-3 sm:grid-cols-2"
              onSubmit={(event) => {
                event.preventDefault();
                if (!name.trim()) {
                  toast.error("A customer name is required");
                  return;
                }
                void onSave(name, phone);
              }}
            >
              <label className="grid gap-1">
                <span className="text-xs font-semibold text-muted-foreground">Full name</span>
                <Input value={name} onChange={(event) => setName(event.target.value)} />
              </label>
              <label className="grid gap-1">
                <span className="text-xs font-semibold text-muted-foreground">Phone</span>
                <Input value={phone} onChange={(event) => setPhone(event.target.value)} />
              </label>
              <div className="sm:col-span-2">
                <Button type="submit" variant="gold" disabled={busy}>
                  Save profile
                </Button>
              </div>
            </form>
          )}
          {manage && (
            <div className="space-y-2">
              <label className="grid gap-1">
                <span className="text-xs font-semibold text-muted-foreground">Reason</span>
                <Textarea
                  value={reason}
                  onChange={(event) => setReason(event.target.value)}
                  rows={2}
                />
              </label>
              <div className="flex flex-wrap gap-2">
                {customer.status === "active" && (
                  <Button variant="outline" disabled={busy} onClick={() => setConfirm("suspend")}>
                    Suspend
                  </Button>
                )}
                {customer.status === "suspended" && (
                  <Button variant="gold" disabled={busy} onClick={() => setConfirm("reactivate")}>
                    Reactivate
                  </Button>
                )}
                {!closed && (
                  <Button variant="outline" disabled={busy} onClick={() => setConfirm("close")}>
                    Close account
                  </Button>
                )}
                <Button variant="destructive" disabled={busy} onClick={() => setDeleteOpen(true)}>
                  Delete Account
                </Button>
              </div>
            </div>
          )}
        </div>
      )}
      {section === "bookings" && (
        <HistoryList
          empty="No bookings for this customer."
          rows={(detail.data?.bookings ?? []).map((booking) => {
            const services = (detail.data?.services ?? [])
              .filter((service) => service.booking_id === booking.id)
              .map((service) => service.label)
              .join(", ");
            return {
              id: booking.id,
              title: booking.reference,
              body: `${booking.title || "Booking"}${services ? ` · ${services}` : ""} · ${booking.status} · ${booking.start_date || "No start date"} · ${money(booking.total_amount, booking.currency)}`,
            };
          })}
        />
      )}
      {section === "transfers" && (
        <HistoryList
          empty="No airport transfers for this customer."
          rows={(detail.data?.transfers ?? []).map((transfer) => {
            const vehicle = detail.data?.vehicles.find((item) => item.id === transfer.vehicle_id);
            return {
              id: transfer.id,
              title: transfer.airport || "Transfer",
              body: `${transfer.pickup_location || "Pickup not set"} · ${lusakaStamp(transfer.arrival_at)} · ${transfer.ops_status} · ${transfer.driver_name || "No driver"} · ${vehicle?.registration || vehicle?.name || "No vehicle"}`,
            };
          })}
        />
      )}
      {section === "cargo" && (
        <HistoryList
          empty="No cargo orders for this customer."
          rows={(detail.data?.cargo ?? []).map((order) => {
            const shipment = detail.data?.shipments.find(
              (item) => item.cargo_order_id === order.id,
            );
            return {
              id: order.id,
              title: order.reference,
              body: `${order.collection_address} → ${order.delivery_address} · ${order.status}${shipment ? ` · ${shipment.reference} · ${shipment.status}` : ""}`,
            };
          })}
        />
      )}
      {section === "payments" &&
        (seePayments ? (
          <div className="mt-4 space-y-3">
            <p className="text-sm">
              <span className="font-semibold">Verified total. </span>
              {money(verified)}
            </p>
            <HistoryList
              empty="No payment records for this customer."
              rows={(detail.data?.payments ?? []).map((payment) => ({
                id: payment.id,
                title: payment.reference || "Payment",
                body: `${money(payment.amount, payment.currency)} · ${payment.status} · ${lusakaStamp(payment.created_at)}`,
              }))}
            />
          </div>
        ) : (
          <p className="mt-4 text-sm text-muted-foreground">
            Payment records are hidden for this role.
          </p>
        ))}
      {section === "support" &&
        (seeSupport ? (
          <div className="mt-4 space-y-4">
            <HistoryList
              empty="No support requests for this customer."
              rows={(detail.data?.requests ?? []).map((request) => ({
                id: request.id,
                title: request.reference,
                body: `${request.subject} · ${request.type} · ${request.status}`,
              }))}
            />
            <HistoryList
              empty="No conversations for this customer."
              rows={(detail.data?.conversations ?? []).map((conversation) => ({
                id: conversation.id,
                title: conversation.subject,
                body: `Last message ${lusakaStamp(conversation.last_message_at)}`,
              }))}
            />
          </div>
        ) : (
          <p className="mt-4 text-sm text-muted-foreground">
            Support history is hidden for this role.
          </p>
        ))}
      {section === "activity" && (
        <HistoryList
          empty="No account activity is visible for this role."
          rows={(detail.data?.audit ?? []).map((event) => ({
            id: event.id,
            title: event.action.replaceAll("_", " ").replaceAll(".", " "),
            body: `${event.actor_email || "System"} · ${lusakaStamp(event.created_at)}`,
          }))}
        />
      )}
      <AlertDialog open={confirm !== null} onOpenChange={(open) => !open && setConfirm(null)}>
        <AlertDialogContent>
          <AlertDialogHeader>
            <AlertDialogTitle>
              {confirm === "suspend"
                ? "Suspend this customer?"
                : confirm === "reactivate"
                  ? "Reactivate this customer?"
                  : "Close this customer account?"}
            </AlertDialogTitle>
            <AlertDialogDescription>
              {confirm === "close"
                ? "The name, phone and profile email are removed. Bookings, payments, transfers and cargo stay. The sign-in record is kept so those histories are not deleted."
                : "The customer's bookings and payments stay as they are."}
            </AlertDialogDescription>
          </AlertDialogHeader>
          <AlertDialogFooter>
            <AlertDialogCancel>Back</AlertDialogCancel>
            <AlertDialogAction
              onClick={() => {
                const pending = confirm;
                setConfirm(null);
                if (pending === "suspend") void onStatus("suspended", reason);
                if (pending === "reactivate") void onStatus("active", reason);
                if (pending === "close") void onCloseAccount(reason);
              }}
            >
              Confirm
            </AlertDialogAction>
          </AlertDialogFooter>
        </AlertDialogContent>
      </AlertDialog>
      <AlertDialog open={deleteOpen} onOpenChange={setDeleteOpen}>
        <AlertDialogContent>
          <AlertDialogHeader>
            <AlertDialogTitle>Delete this customer account?</AlertDialogTitle>
            <AlertDialogDescription>
              {customer.full_name || "Unnamed customer"} · {customer.email}. This removes the
              sign-in record. Bookings, payments and cargo stay, with personal contact details
              removed.
            </AlertDialogDescription>
          </AlertDialogHeader>
          <div className="grid gap-3">
            <label className="grid gap-1 text-sm">
              Type the customer email to confirm
              <Input value={deleteEmail} onChange={(event) => setDeleteEmail(event.target.value)} />
            </label>
            <label className="grid gap-1 text-sm">
              Your password
              <Input
                type="password"
                value={deletePassword}
                onChange={(event) => setDeletePassword(event.target.value)}
                autoComplete="current-password"
              />
            </label>
            <label className="flex items-center gap-2 text-sm">
              <input
                type="checkbox"
                checked={deleteAck}
                onChange={(event) => setDeleteAck(event.target.checked)}
              />
              I understand this permanently deletes the customer sign-in.
            </label>
          </div>
          <AlertDialogFooter>
            <AlertDialogCancel>Back</AlertDialogCancel>
            <AlertDialogAction
              disabled={
                !deleteAck ||
                deleteEmail.trim().toLowerCase() !== (customer.email ?? "").toLowerCase() ||
                !deletePassword
              }
              onClick={() => {
                const password = deletePassword;
                const email = deleteEmail;
                setDeleteOpen(false);
                setDeletePassword("");
                setDeleteEmail("");
                setDeleteAck(false);
                void onDeleteAccount(password, email);
              }}
            >
              Delete Account
            </AlertDialogAction>
          </AlertDialogFooter>
        </AlertDialogContent>
      </AlertDialog>
    </AdminPanel>
  );
}

function HistoryList({
  rows,
  empty,
}: {
  rows: { id: string; title: string; body: string }[];
  empty: string;
}) {
  if (rows.length === 0) return <p className="mt-4 text-sm text-muted-foreground">{empty}</p>;
  return (
    <ul className="mt-4 space-y-2 text-sm">
      {rows.map((row) => (
        <li key={row.id} className="rounded-md border border-border p-3">
          <p className="font-medium">{row.title}</p>
          <p className="text-muted-foreground">{row.body}</p>
        </li>
      ))}
    </ul>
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
