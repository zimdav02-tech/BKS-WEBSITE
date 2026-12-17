import { useMemo, useState } from "react";
import { PlaneLanding, Search } from "lucide-react";
import { toast } from "sonner";
import { AdminPageHeading, AdminPanel, AdminSkeleton } from "@/components/admin/AdminUI";
import { money, StatusPill } from "@/components/portal/status";
import { Button } from "@/components/ui/button";
import { Input } from "@/components/ui/input";
import { Label } from "@/components/ui/label";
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
  useAdminTransfers,
  useTransferActions,
  useTransferHistory,
  type AdminTransfer,
} from "@/hooks/useTransferAdmin";
import {
  canAddBookingNote,
  canDeleteTransfers,
  canManageTransfers,
  canSeeTransferPayments,
} from "@/lib/access";
import {
  TRANSFER_STATUSES,
  TRANSFER_STATUS_LABEL,
  allowedStatusTargets,
  countTransfers,
  deriveTransferStatus,
  lusakaDate,
  lusakaDateTime,
  lusakaTime,
  numberDetail,
  pageOf,
  textDetail,
  transferInDateRange,
  type TransferStatus,
} from "@/lib/transfer-admin";

const PAGE_SIZE = 8;

function message(error: unknown) {
  return error instanceof Error ? error.message : "The transfer could not be saved";
}

function arrivalInput(value: string | null) {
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
  const part = (type: Intl.DateTimeFormatPartTypes) =>
    parts.find((item) => item.type === type)?.value ?? "";
  return `${part("year")}-${part("month")}-${part("day")}T${part("hour")}:${part("minute")}`;
}

export function TransfersDashboard() {
  const access = useMyRoles();
  const query = useAdminTransfers(access.roles);
  const actions = useTransferActions();
  const [from, setFrom] = useState("");
  const [to, setTo] = useState("");
  const [status, setStatus] = useState<TransferStatus | "all">("all");
  const [search, setSearch] = useState("");
  const [page, setPage] = useState(1);
  const [selectedId, setSelectedId] = useState<string | null>(null);
  const [confirm, setConfirm] = useState<{
    title: string;
    body: string;
    run: () => Promise<void>;
  } | null>(null);

  const manage = canManageTransfers(access.roles);
  const removeAllowed = canDeleteTransfers(access.roles);
  const seePayments = canSeeTransferPayments(access.roles);
  const noteAllowed = canAddBookingNote(access.roles);

  const dated = useMemo(() => {
    return (query.data?.transfers ?? []).filter((row) =>
      transferInDateRange(row.transfer.arrival_at, from, to),
    );
  }, [from, query.data?.transfers, to]);

  const counts = useMemo(
    () =>
      countTransfers(
        dated.map((row) => ({
          opsStatus: row.transfer.ops_status,
          bookingStatus: row.booking?.status,
          stage: row.transfer.stage,
          driverName: row.transfer.driver_name,
          vehicleId: row.transfer.vehicle_id,
          arrivalAt: row.transfer.arrival_at,
        })),
      ),
    [dated],
  );

  const filtered = useMemo(() => {
    const term = search.trim().toLowerCase();
    return dated.filter((row) => {
      const current = deriveTransferStatus({
        opsStatus: row.transfer.ops_status,
        bookingStatus: row.booking?.status,
        stage: row.transfer.stage,
        driverName: row.transfer.driver_name,
        vehicleId: row.transfer.vehicle_id,
      });
      if (status !== "all" && current !== status) return false;
      if (!term) return true;
      const destination = textDetail(row.service?.details, "destination");
      const haystack = [
        row.booking?.reference,
        row.customer?.full_name,
        row.customer?.email,
        row.customer?.phone,
        row.transfer.pickup_location,
        destination,
        row.transfer.airport,
        row.transfer.flight_number,
        row.transfer.driver_name,
        row.vehicle?.name,
        row.vehicle?.registration,
      ]
        .filter(Boolean)
        .join(" ")
        .toLowerCase();
      return haystack.includes(term);
    });
  }, [dated, search, status]);

  const paged = pageOf(filtered, page, PAGE_SIZE);
  const selected =
    filtered.find((row) => row.transfer.id === selectedId) ??
    (selectedId ? null : (filtered[0] ?? null));

  if (query.isLoading || access.loading) return <AdminSkeleton />;
  if (query.isError) {
    return (
      <AdminPanel>
        <p className="text-sm text-destructive">
          Transfers could not be loaded. {message(query.error)}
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
        eyebrow="Operations"
        title="Airport Transfers"
        description="Live transfer requests, assignments and pickup progress. Payment is shown from recorded payments and is not collected here."
      />

      {!manage && (
        <p className="rounded-lg border border-border bg-muted/40 px-4 py-3 text-sm text-muted-foreground">
          This view follows your role. Operational changes stay with Operations, Managers and
          Administrators.
        </p>
      )}

      <div className="grid gap-3 sm:grid-cols-2 lg:grid-cols-4">
        <FilterField
          label="From"
          value={from}
          onChange={(value) => {
            setFrom(value);
            setPage(1);
          }}
        />
        <FilterField
          label="To"
          value={to}
          onChange={(value) => {
            setTo(value);
            setPage(1);
          }}
        />
      </div>

      <div className="grid gap-3 sm:grid-cols-2 xl:grid-cols-4">
        <Stat
          label="Total transfers"
          value={counts.total}
          onClick={() => {
            setStatus("all");
            setPage(1);
          }}
          active={status === "all"}
        />
        <Stat
          label="Pending"
          value={counts.pending}
          onClick={() => {
            setStatus("pending");
            setPage(1);
          }}
          active={status === "pending"}
        />
        <Stat
          label="Confirmed"
          value={counts.confirmed}
          onClick={() => {
            setStatus("confirmed");
            setPage(1);
          }}
          active={status === "confirmed"}
        />
        <Stat
          label="Awaiting assignment"
          value={counts.awaiting_assignment}
          onClick={() => {
            setStatus("awaiting_assignment");
            setPage(1);
          }}
          active={status === "awaiting_assignment"}
        />
        <Stat label="Awaiting driver" value={counts.awaiting_driver} />
        <Stat label="Awaiting vehicle" value={counts.awaiting_vehicle} />
        <Stat
          label="In progress"
          value={counts.in_progress}
          onClick={() => {
            setStatus("in_progress");
            setPage(1);
          }}
          active={status === "in_progress"}
        />
        <Stat
          label="Completed"
          value={counts.completed}
          onClick={() => {
            setStatus("completed");
            setPage(1);
          }}
          active={status === "completed"}
        />
        <Stat
          label="Cancelled"
          value={counts.cancelled}
          onClick={() => {
            setStatus("cancelled");
            setPage(1);
          }}
          active={status === "cancelled"}
        />
        <Stat
          label="Assigned"
          value={counts.assigned}
          onClick={() => {
            setStatus("assigned");
            setPage(1);
          }}
          active={status === "assigned"}
        />
      </div>

      <AdminPanel>
        <div className="flex flex-col gap-3 lg:flex-row lg:items-end">
          <label className="relative block min-w-0 flex-1">
            <Search className="pointer-events-none absolute left-3 top-1/2 size-4 -translate-y-1/2 text-muted-foreground" />
            <Input
              className="pl-9"
              value={search}
              placeholder="Search reference, customer, flight, driver or vehicle"
              aria-label="Search transfers"
              onChange={(event) => {
                setSearch(event.target.value);
                setPage(1);
              }}
            />
          </label>
          <label className="grid gap-1 text-sm">
            <span className="text-xs font-semibold text-muted-foreground">Status</span>
            <select
              className="h-10 rounded-md border border-input bg-background px-3"
              value={status}
              onChange={(event) => {
                setStatus(event.target.value as TransferStatus | "all");
                setPage(1);
              }}
            >
              <option value="all">All statuses</option>
              {TRANSFER_STATUSES.map((item) => (
                <option key={item} value={item}>
                  {TRANSFER_STATUS_LABEL[item]}
                </option>
              ))}
            </select>
          </label>
        </div>

        {paged.rows.length === 0 ? (
          <div className="flex flex-col items-center py-14 text-center">
            <span className="grid size-12 place-items-center rounded-lg bg-accent">
              <PlaneLanding className="size-5" />
            </span>
            <h2 className="mt-4 font-display text-lg font-bold">No transfers match</h2>
            <p className="mt-1 max-w-md text-sm text-muted-foreground">
              Airport transfer requests appear here after a customer submits one. Nothing is
              invented for an empty list.
            </p>
          </div>
        ) : (
          <>
            <ul className="mt-5 space-y-3 lg:hidden">
              {paged.rows.map((row) => (
                <li key={row.transfer.id}>
                  <TransferCard
                    row={row}
                    selected={row.transfer.id === selected?.transfer.id}
                    onSelect={() => setSelectedId(row.transfer.id)}
                  />
                </li>
              ))}
            </ul>
            <div className="mt-5 hidden overflow-x-auto lg:block">
              <table className="w-full min-w-[72rem] text-sm">
                <thead className="text-left text-xs uppercase tracking-wide text-muted-foreground">
                  <tr>
                    {[
                      "Reference",
                      "Customer",
                      "Journey",
                      "Flight",
                      "When",
                      "Passengers",
                      "Driver",
                      "Vehicle",
                      "Price",
                      "Payment",
                      "Status",
                      "",
                    ].map((heading) => (
                      <th key={heading} className="px-2 py-2">
                        {heading}
                      </th>
                    ))}
                  </tr>
                </thead>
                <tbody>
                  {paged.rows.map((row) => {
                    const current = deriveTransferStatus({
                      opsStatus: row.transfer.ops_status,
                      bookingStatus: row.booking?.status,
                      stage: row.transfer.stage,
                      driverName: row.transfer.driver_name,
                      vehicleId: row.transfer.vehicle_id,
                    });
                    return (
                      <tr key={row.transfer.id} className="border-t border-border">
                        <td className="px-2 py-3 font-mono text-xs">
                          {row.booking?.reference ?? "—"}
                        </td>
                        <td className="px-2 py-3">
                          <p className="font-medium">
                            {row.customer?.full_name || "Unnamed customer"}
                          </p>
                          <p className="text-xs text-muted-foreground">
                            {row.customer?.phone || row.customer?.email || "No contact"}
                          </p>
                        </td>
                        <td className="px-2 py-3">
                          {row.transfer.pickup_location || "Pickup not set"} →{" "}
                          {textDetail(row.service?.details, "destination") || "Destination not set"}
                          <p className="text-xs text-muted-foreground">
                            {row.transfer.airport || "Airport not set"}
                          </p>
                        </td>
                        <td className="px-2 py-3">{row.transfer.flight_number || "—"}</td>
                        <td className="px-2 py-3">
                          {lusakaDate(row.transfer.arrival_at)}
                          <p className="text-xs text-muted-foreground">
                            {lusakaTime(row.transfer.arrival_at)}
                          </p>
                        </td>
                        <td className="px-2 py-3">
                          {numberDetail(row.service?.details, "passengers") ?? "—"}
                        </td>
                        <td className="px-2 py-3">{row.transfer.driver_name || "Unassigned"}</td>
                        <td className="px-2 py-3">
                          {row.vehicle
                            ? `${row.vehicle.name}${row.vehicle.registration ? ` · ${row.vehicle.registration}` : ""}`
                            : "Unassigned"}
                        </td>
                        <td className="px-2 py-3 tabular-nums">
                          {money(
                            row.service?.amount ?? row.booking?.total_amount ?? 0,
                            row.booking?.currency ?? "ZMW",
                          )}
                        </td>
                        <td className="px-2 py-3">
                          {seePayments ? (row.paymentStatus ?? "No payment") : "Hidden"}
                        </td>
                        <td className="px-2 py-3">
                          <StatusPill status={current} label={TRANSFER_STATUS_LABEL[current]} />
                        </td>
                        <td className="px-2 py-3">
                          <Button
                            size="sm"
                            variant="outline"
                            onClick={() => setSelectedId(row.transfer.id)}
                          >
                            Details
                          </Button>
                        </td>
                      </tr>
                    );
                  })}
                </tbody>
              </table>
            </div>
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
          </>
        )}
      </AdminPanel>

      {selected && (
        <TransferDetail
          key={`${selected.transfer.id}-${selected.transfer.updated_at}`}
          row={selected}
          drivers={query.data?.drivers ?? []}
          vehicles={query.data?.vehicles ?? []}
          manage={manage}
          removeAllowed={removeAllowed}
          seePayments={seePayments}
          noteAllowed={noteAllowed}
          busy={
            actions.status.isPending ||
            actions.details.isPending ||
            actions.assign.isPending ||
            actions.note.isPending ||
            actions.remove.isPending
          }
          onStatus={(next) => {
            setConfirm({
              title: `Mark this transfer ${TRANSFER_STATUS_LABEL[next].toLowerCase()}?`,
              body: "The status is saved on the transfer. It does not mark a payment as approved.",
              run: async () => {
                await actions.status.mutateAsync({ id: selected.transfer.id, status: next });
                toast.success("Status saved");
              },
            });
          }}
          onSave={async (values) => {
            try {
              await actions.details.mutateAsync({ id: selected.transfer.id, ...values });
              toast.success("Transfer details saved");
            } catch (error) {
              toast.error("Details were not saved", { description: message(error) });
            }
          }}
          onAssign={async (driverId, vehicleId) => {
            try {
              await actions.assign.mutateAsync({ id: selected.transfer.id, driverId, vehicleId });
              toast.success("Assignment saved");
            } catch (error) {
              toast.error("Assignment was not saved", { description: message(error) });
            }
          }}
          onNote={async (body) => {
            if (!selected.booking) return;
            try {
              await actions.note.mutateAsync({ bookingId: selected.booking.id, body });
              toast.success("Note added");
            } catch (error) {
              toast.error("Note was not added", { description: message(error) });
            }
          }}
          onDelete={() => {
            setConfirm({
              title: "Delete this transfer?",
              body: "Only an administrator can delete a transfer. Cancellation is the usual way to stop one.",
              run: async () => {
                await actions.remove.mutateAsync(selected.transfer.id);
                setSelectedId(null);
                toast.success("Transfer deleted");
              },
            });
          }}
        />
      )}

      <AlertDialog open={confirm !== null} onOpenChange={(open) => !open && setConfirm(null)}>
        <AlertDialogContent>
          <AlertDialogHeader>
            <AlertDialogTitle>{confirm?.title}</AlertDialogTitle>
            <AlertDialogDescription>{confirm?.body}</AlertDialogDescription>
          </AlertDialogHeader>
          <AlertDialogFooter>
            <AlertDialogCancel>Back</AlertDialogCancel>
            <AlertDialogAction
              onClick={() => {
                const pending = confirm;
                setConfirm(null);
                if (!pending) return;
                pending.run().catch((error: unknown) => {
                  toast.error("The change was refused", { description: message(error) });
                });
              }}
            >
              Confirm
            </AlertDialogAction>
          </AlertDialogFooter>
        </AlertDialogContent>
      </AlertDialog>
    </div>
  );
}

function FilterField({
  label,
  value,
  onChange,
}: {
  label: string;
  value: string;
  onChange: (value: string) => void;
}) {
  return (
    <label className="grid gap-1 text-sm">
      <span className="text-xs font-semibold text-muted-foreground">{label}</span>
      <Input type="date" value={value} onChange={(event) => onChange(event.target.value)} />
    </label>
  );
}

function Stat({
  label,
  value,
  onClick,
  active,
}: {
  label: string;
  value: number;
  onClick?: () => void;
  active?: boolean;
}) {
  const className = `rounded-lg border bg-card p-4 text-left shadow-soft ${active ? "border-primary" : "border-border"} ${onClick ? "hover:border-primary" : ""}`;
  const body = (
    <>
      <p className="text-xs font-semibold text-muted-foreground">{label}</p>
      <p className="mt-1 font-display text-2xl font-bold">{value}</p>
    </>
  );
  if (!onClick) return <div className={className}>{body}</div>;
  return (
    <button type="button" className={className} onClick={onClick}>
      {body}
    </button>
  );
}

function TransferCard({
  row,
  selected,
  onSelect,
}: {
  row: AdminTransfer;
  selected: boolean;
  onSelect: () => void;
}) {
  const current = deriveTransferStatus({
    opsStatus: row.transfer.ops_status,
    bookingStatus: row.booking?.status,
    stage: row.transfer.stage,
    driverName: row.transfer.driver_name,
    vehicleId: row.transfer.vehicle_id,
  });
  return (
    <button
      type="button"
      onClick={onSelect}
      className={`w-full rounded-lg border p-3 text-left ${selected ? "border-primary" : "border-border"}`}
    >
      <div className="flex items-start justify-between gap-2">
        <p className="font-mono text-xs font-bold">{row.booking?.reference ?? "No reference"}</p>
        <StatusPill status={current} label={TRANSFER_STATUS_LABEL[current]} />
      </div>
      <p className="mt-2 text-sm font-medium">{row.customer?.full_name || "Unnamed customer"}</p>
      <p className="text-xs text-muted-foreground">
        {row.transfer.flight_number || "No flight"} · {lusakaDateTime(row.transfer.arrival_at)}
      </p>
    </button>
  );
}

function TransferDetail({
  row,
  drivers,
  vehicles,
  manage,
  removeAllowed,
  seePayments,
  noteAllowed,
  busy,
  onStatus,
  onSave,
  onAssign,
  onNote,
  onDelete,
}: {
  row: AdminTransfer;
  drivers: { id: string; full_name: string | null; phone: string | null }[];
  vehicles: { id: string; name: string; registration: string | null }[];
  manage: boolean;
  removeAllowed: boolean;
  seePayments: boolean;
  noteAllowed: boolean;
  busy: boolean;
  onStatus: (status: TransferStatus) => void;
  onSave: (values: {
    pickup: string;
    airport: string;
    flight: string;
    arrival: string;
    emergency: string;
    destination: string;
    passengers: number | null;
  }) => Promise<void>;
  onAssign: (driverId: string | null, vehicleId: string | null) => Promise<void>;
  onNote: (body: string) => Promise<void>;
  onDelete: () => void;
}) {
  const history = useTransferHistory(row.transfer.id, row.booking?.id ?? null, true);
  const current = deriveTransferStatus({
    opsStatus: row.transfer.ops_status,
    bookingStatus: row.booking?.status,
    stage: row.transfer.stage,
    driverName: row.transfer.driver_name,
    vehicleId: row.transfer.vehicle_id,
  });
  const [pickup, setPickup] = useState(row.transfer.pickup_location ?? "");
  const [airport, setAirport] = useState(row.transfer.airport ?? "");
  const [flight, setFlight] = useState(row.transfer.flight_number ?? "");
  const [arrival, setArrival] = useState(arrivalInput(row.transfer.arrival_at));
  const [emergency, setEmergency] = useState(row.transfer.emergency_contact ?? "");
  const [destination, setDestination] = useState(textDetail(row.service?.details, "destination"));
  const [passengers, setPassengers] = useState(
    String(numberDetail(row.service?.details, "passengers") ?? ""),
  );
  const [driverId, setDriverId] = useState(row.driverId ?? "");
  const [vehicleId, setVehicleId] = useState(row.transfer.vehicle_id ?? "");
  const [note, setNote] = useState("");
  const locked = current === "completed" || current === "cancelled";
  const nextStatuses = allowedStatusTargets(current);

  return (
    <AdminPanel>
      <div className="flex flex-wrap items-start justify-between gap-3">
        <div>
          <p className="font-mono text-xs font-bold text-muted-foreground">
            {row.booking?.reference ?? "No booking reference"}
          </p>
          <h2 className="mt-1 font-display text-xl font-bold">Transfer details</h2>
        </div>
        <StatusPill status={current} label={TRANSFER_STATUS_LABEL[current]} />
      </div>

      <div className="mt-5 grid gap-4 md:grid-cols-2">
        <Info
          title="Customer"
          lines={[
            row.customer?.full_name || "Unnamed customer",
            row.customer?.email || "No email",
            row.customer?.phone || "No phone",
          ]}
        />
        <Info
          title="Schedule"
          lines={[
            `Date ${lusakaDate(row.transfer.arrival_at)}`,
            `Pickup time ${lusakaTime(row.transfer.arrival_at)}`,
            `Requested ${lusakaDateTime(row.transfer.created_at)}`,
          ]}
        />
        <Info
          title="Assignment"
          lines={[
            row.transfer.driver_name || "No driver",
            row.transfer.driver_phone || "No driver phone",
            row.vehicle
              ? `${row.vehicle.name}${row.vehicle.registration ? ` · ${row.vehicle.registration}` : ""}`
              : "No vehicle",
          ]}
        />
        <Info
          title="Price"
          lines={[
            money(
              row.service?.amount ?? row.booking?.total_amount ?? 0,
              row.booking?.currency ?? "ZMW",
            ),
            seePayments
              ? `Payment ${row.paymentStatus ?? "none recorded"}`
              : "Payment details are limited to finance and administrators",
            "The catalogue price is not edited here",
          ]}
        />
      </div>

      {manage && !locked && (
        <form
          className="mt-6 grid gap-3 sm:grid-cols-2"
          onSubmit={(event) => {
            event.preventDefault();
            const count = passengers.trim() ? Number(passengers) : null;
            if (count !== null && (!Number.isInteger(count) || count < 1 || count > 30)) {
              toast.error("Passengers must be a whole number from 1 to 30");
              return;
            }
            void onSave({
              pickup,
              airport,
              flight,
              arrival,
              emergency,
              destination,
              passengers: count,
            });
          }}
        >
          <Field label="Pickup" value={pickup} onChange={setPickup} />
          <Field label="Destination" value={destination} onChange={setDestination} />
          <Field label="Airport" value={airport} onChange={setAirport} />
          <Field label="Flight number" value={flight} onChange={setFlight} />
          <label className="grid gap-1 text-sm">
            <span className="text-xs font-semibold text-muted-foreground">
              Pickup date and time
            </span>
            <Input
              type="datetime-local"
              value={arrival}
              onChange={(event) => setArrival(event.target.value)}
            />
          </label>
          <Field label="Passengers" value={passengers} onChange={setPassengers} />
          <Field label="Emergency contact" value={emergency} onChange={setEmergency} />
          <div className="sm:col-span-2">
            <Button type="submit" variant="gold" disabled={busy}>
              Save details
            </Button>
          </div>
        </form>
      )}

      {manage && !locked && (
        <form
          className="mt-6 grid gap-3 sm:grid-cols-2"
          onSubmit={(event) => {
            event.preventDefault();
            void onAssign(driverId || null, vehicleId || null);
          }}
        >
          <label className="grid gap-1 text-sm">
            <span className="text-xs font-semibold text-muted-foreground">Driver</span>
            <select
              className="h-10 rounded-md border border-input bg-background px-3"
              value={driverId}
              onChange={(event) => setDriverId(event.target.value)}
            >
              <option value="">Unassigned</option>
              {drivers.map((driver) => (
                <option key={driver.id} value={driver.id}>
                  {driver.full_name || "Driver"}
                  {driver.phone ? ` · ${driver.phone}` : ""}
                </option>
              ))}
            </select>
          </label>
          <label className="grid gap-1 text-sm">
            <span className="text-xs font-semibold text-muted-foreground">Vehicle</span>
            <select
              className="h-10 rounded-md border border-input bg-background px-3"
              value={vehicleId}
              onChange={(event) => setVehicleId(event.target.value)}
            >
              <option value="">Unassigned</option>
              {vehicles.map((vehicle) => (
                <option key={vehicle.id} value={vehicle.id}>
                  {vehicle.name}
                  {vehicle.registration ? ` · ${vehicle.registration}` : ""}
                </option>
              ))}
            </select>
          </label>
          <div className="sm:col-span-2">
            <Button type="submit" variant="outline" disabled={busy}>
              Save assignment
            </Button>
            {drivers.length === 0 && (
              <p className="mt-2 text-xs text-muted-foreground">
                No active driver records are visible for your role.
              </p>
            )}
          </div>
        </form>
      )}

      {manage && (
        <div className="mt-6 flex flex-wrap gap-2">
          {nextStatuses.map((next) => (
            <Button
              key={next}
              type="button"
              variant={next === "cancelled" ? "outline" : "gold"}
              disabled={busy}
              onClick={() => onStatus(next)}
            >
              {TRANSFER_STATUS_LABEL[next]}
            </Button>
          ))}
          {removeAllowed && (
            <Button type="button" variant="outline" disabled={busy} onClick={onDelete}>
              Delete
            </Button>
          )}
        </div>
      )}

      {noteAllowed && row.booking && (
        <form
          className="mt-6 grid gap-2"
          onSubmit={(event) => {
            event.preventDefault();
            if (!note.trim()) return;
            void onNote(note).then(() => setNote(""));
          }}
        >
          <Label htmlFor="transfer-note">Internal note</Label>
          <Textarea
            id="transfer-note"
            value={note}
            onChange={(event) => setNote(event.target.value)}
            rows={3}
          />
          <Button type="submit" variant="outline" disabled={busy || !note.trim()}>
            Add note
          </Button>
        </form>
      )}

      <div className="mt-6 grid gap-4 lg:grid-cols-2">
        <div>
          <h3 className="text-sm font-bold">Notes</h3>
          <ul className="mt-2 space-y-2 text-sm">
            {(history.data?.notes ?? []).length === 0 && (
              <li className="text-muted-foreground">No internal notes yet.</li>
            )}
            {(history.data?.notes ?? []).map((item) => (
              <li key={item.id} className="rounded-md border border-border p-2">
                <p>{item.body}</p>
                <p className="mt-1 text-xs text-muted-foreground">
                  {lusakaDateTime(item.created_at)}
                </p>
              </li>
            ))}
          </ul>
        </div>
        <div>
          <h3 className="text-sm font-bold">Activity</h3>
          <ul className="mt-2 space-y-2 text-sm">
            {(history.data?.audit ?? []).length === 0 && (
              <li className="text-muted-foreground">
                No recorded activity for this transfer is visible to your role.
              </li>
            )}
            {(history.data?.audit ?? []).map((item) => (
              <li key={item.id} className="rounded-md border border-border p-2">
                <p className="font-medium">{item.action.replace(/_/g, " ")}</p>
                <p className="text-xs text-muted-foreground">
                  {item.actor_email || "System"} · {lusakaDateTime(item.created_at)}
                </p>
              </li>
            ))}
          </ul>
        </div>
      </div>
    </AdminPanel>
  );
}

function Info({ title, lines }: { title: string; lines: string[] }) {
  return (
    <div className="rounded-lg border border-border p-3">
      <p className="text-xs font-bold uppercase tracking-wide text-muted-foreground">{title}</p>
      {lines.map((line, index) => (
        <p key={`${title}-${index}`} className="mt-1 text-sm">
          {line}
        </p>
      ))}
    </div>
  );
}

function Field({
  label,
  value,
  onChange,
}: {
  label: string;
  value: string;
  onChange: (value: string) => void;
}) {
  return (
    <label className="grid gap-1 text-sm">
      <span className="text-xs font-semibold text-muted-foreground">{label}</span>
      <Input value={value} onChange={(event) => onChange(event.target.value)} />
    </label>
  );
}
