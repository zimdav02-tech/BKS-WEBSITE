import { useMemo, useState } from "react";
import { PackageOpen, Search } from "lucide-react";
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
  searchCargoCustomers,
  useCargoActions,
  useCargoAdmin,
  useCargoHistory,
  type CargoDraft,
  type CargoRecord,
} from "@/hooks/useCargoAdmin";
import { canDeleteCargo, canManageCargo, canSeeCargoPayments } from "@/lib/access";
import {
  ORDER_STATUS_LABEL,
  SHIPMENT_STATUS_LABEL,
  allowedOrderTargets,
  allowedShipmentTargets,
  countCargo,
  deliveryRate,
  inDateRange,
  lusakaStamp,
  monthCounts,
  pageOf,
  verifiedRevenue,
  type CargoOrderStatus,
  type CargoShipmentStatus,
} from "@/lib/cargo-admin";

const PAGE_SIZE = 8;

function message(error: unknown) {
  return error instanceof Error ? error.message : "The cargo record could not be saved";
}

function localInput(value: string | null) {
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

export function LogisticsDashboard() {
  const access = useMyRoles();
  const query = useCargoAdmin(access.roles);
  const actions = useCargoActions();
  const manage = canManageCargo(access.roles);
  const removeAllowed = canDeleteCargo(access.roles);
  const seePayments = canSeeCargoPayments(access.roles);
  const [from, setFrom] = useState("");
  const [to, setTo] = useState("");
  const [view, setView] = useState<"overview" | "orders" | "shipments">("overview");
  const [search, setSearch] = useState("");
  const [orderStatus, setOrderStatus] = useState<CargoOrderStatus | "all">("all");
  const [shipmentStatus, setShipmentStatus] = useState<CargoShipmentStatus | "all">("all");
  const [page, setPage] = useState(1);
  const [selectedId, setSelectedId] = useState<string | null>(null);
  const [creating, setCreating] = useState(false);
  const [confirm, setConfirm] = useState<{
    title: string;
    body: string;
    run: () => Promise<void>;
  } | null>(null);

  const dated = useMemo(
    () => (query.data?.records ?? []).filter((row) => inDateRange(row.order.created_at, from, to)),
    [from, query.data?.records, to],
  );
  const counts = useMemo(
    () =>
      countCargo(
        dated.map((row) => row.order),
        dated.flatMap((row) => (row.shipment ? [row.shipment] : [])),
      ),
    [dated],
  );
  const revenue = useMemo(
    () =>
      verifiedRevenue(
        (query.data?.payments ?? []).filter((payment) =>
          dated.some((row) => row.order.booking_id === payment.booking_id),
        ),
      ),
    [dated, query.data?.payments],
  );
  const filtered = useMemo(() => {
    const term = search.trim().toLowerCase();
    return dated.filter((row) => {
      if (orderStatus !== "all" && row.order.status !== orderStatus) return false;
      if (shipmentStatus !== "all" && row.shipment?.status !== shipmentStatus) return false;
      if (!term) return true;
      return [
        row.order.reference,
        row.shipment?.reference,
        row.customer?.full_name,
        row.customer?.email,
        row.customer?.phone,
        row.order.description,
        row.order.collection_address,
        row.order.delivery_address,
        row.driver?.full_name,
        row.vehicle?.registration,
      ]
        .filter(Boolean)
        .join(" ")
        .toLowerCase()
        .includes(term);
    });
  }, [dated, orderStatus, search, shipmentStatus]);
  const paged = pageOf(filtered, page, PAGE_SIZE);
  const selected =
    filtered.find((row) => row.order.id === selectedId) ??
    (selectedId ? null : (filtered[0] ?? null));

  if (query.isLoading || access.loading) return <AdminSkeleton />;
  if (query.isError) {
    return (
      <AdminPanel>
        <p className="text-sm text-destructive">
          Cargo records could not be loaded. {message(query.error)}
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
        eyebrow="Business"
        title="Cargo & Logistics"
        description="Live cargo orders, shipments and delivery progress. Verified revenue comes from approved payment records."
      />
      {!manage && (
        <p className="rounded-lg border border-border bg-muted/40 px-4 py-3 text-sm text-muted-foreground">
          This view follows your role. Cargo changes stay with Operations, Managers and
          Administrators.
        </p>
      )}
      <div className="grid gap-3 sm:grid-cols-2 lg:grid-cols-4">
        <label className="grid gap-1 text-sm">
          <span className="text-xs font-semibold text-muted-foreground">From</span>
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
          <span className="text-xs font-semibold text-muted-foreground">To</span>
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
        <Stat label="Total cargo orders" value={counts.orders} />
        <Stat label="Pending orders" value={counts.pending} />
        <Stat label="Awaiting collection" value={counts.awaitingCollection} />
        <Stat label="Awaiting dispatch" value={counts.awaitingDispatch} />
        <Stat label="Active shipments" value={counts.active} />
        <Stat label="In transit" value={counts.inTransit} />
        <Stat label="Out for delivery" value={counts.outForDelivery} />
        <Stat label="Delivered" value={counts.delivered} />
        <Stat label="Failed deliveries" value={counts.failed} />
        <Stat label="Cancelled shipments" value={counts.cancelled} />
        <Stat label="Returned shipments" value={counts.returned} />
        <div className="rounded-lg border border-border bg-card p-4 shadow-soft">
          <p className="text-xs font-semibold text-muted-foreground">Verified revenue</p>
          <p className="mt-1 font-display text-2xl font-bold">
            {revenue.length === 0
              ? "ZMW 0.00"
              : revenue.map(([currency, amount]) => money(amount, currency)).join(" · ")}
          </p>
        </div>
      </div>
      <div className="flex flex-wrap gap-2">
        {(["overview", "orders", "shipments"] as const).map((item) => (
          <Button
            key={item}
            variant={view === item ? "gold" : "outline"}
            onClick={() => {
              setView(item);
              setPage(1);
            }}
          >
            {item === "overview" ? "Summary" : item === "orders" ? "Orders" : "Shipments"}
          </Button>
        ))}
        {manage && (
          <Button variant="outline" onClick={() => setCreating(true)}>
            New cargo order
          </Button>
        )}
      </div>

      {view === "overview" && <Overview records={dated} counts={counts} />}

      {view !== "overview" && (
        <AdminPanel>
          <div className="flex flex-col gap-3 lg:flex-row lg:items-end">
            <label className="relative block min-w-0 flex-1">
              <Search className="pointer-events-none absolute left-3 top-1/2 size-4 -translate-y-1/2 text-muted-foreground" />
              <Input
                className="pl-9"
                value={search}
                aria-label="Search cargo"
                placeholder="Search reference, customer, address, driver or vehicle"
                onChange={(event) => {
                  setSearch(event.target.value);
                  setPage(1);
                }}
              />
            </label>
            <SelectFilter
              label="Order status"
              value={orderStatus}
              options={[["all", "All orders"], ...Object.entries(ORDER_STATUS_LABEL)]}
              onChange={(value) => {
                setOrderStatus(value as CargoOrderStatus | "all");
                setPage(1);
              }}
            />
            <SelectFilter
              label="Shipment status"
              value={shipmentStatus}
              options={[["all", "All shipments"], ...Object.entries(SHIPMENT_STATUS_LABEL)]}
              onChange={(value) => {
                setShipmentStatus(value as CargoShipmentStatus | "all");
                setPage(1);
              }}
            />
          </div>
          {paged.rows.length === 0 ? (
            <div className="flex flex-col items-center py-14 text-center">
              <span className="grid size-12 place-items-center rounded-lg bg-accent">
                <PackageOpen className="size-5" />
              </span>
              <h2 className="mt-4 font-display text-lg font-bold">No cargo records match</h2>
              <p className="mt-1 max-w-md text-sm text-muted-foreground">
                Orders appear here after an authorised member of staff creates one from an existing
                customer.
              </p>
            </div>
          ) : (
            <ul className="mt-5 space-y-3">
              {paged.rows.map((row) => (
                <li key={row.order.id}>
                  <button
                    type="button"
                    onClick={() => setSelectedId(row.order.id)}
                    className={`w-full rounded-lg border p-3 text-left ${selected?.order.id === row.order.id ? "border-primary" : "border-border"}`}
                  >
                    <div className="flex flex-wrap items-start justify-between gap-2">
                      <p className="font-mono text-xs font-bold">{row.order.reference}</p>
                      <StatusPill
                        status={row.order.status}
                        label={
                          ORDER_STATUS_LABEL[row.order.status as CargoOrderStatus] ??
                          row.order.status
                        }
                      />
                    </div>
                    <p className="mt-2 text-sm font-medium">
                      {row.customer?.full_name || "Customer"} · {row.order.description}
                    </p>
                    <p className="text-xs text-muted-foreground">
                      {row.order.collection_address} → {row.order.delivery_address}
                    </p>
                    <p className="mt-1 text-xs text-muted-foreground">
                      {row.shipment
                        ? `${row.shipment.reference} · ${SHIPMENT_STATUS_LABEL[row.shipment.status as CargoShipmentStatus] ?? row.shipment.status}`
                        : "No shipment yet"}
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
      )}

      {creating && manage && (
        <OrderForm
          requests={query.data?.requests ?? []}
          services={query.data?.services ?? []}
          busy={actions.create.isPending}
          onClose={() => setCreating(false)}
          onSave={async (draft) => {
            try {
              await actions.create.mutateAsync(draft);
              toast.success("Cargo order saved");
              setCreating(false);
              setView("orders");
            } catch (error) {
              toast.error("The order was not saved", { description: message(error) });
            }
          }}
        />
      )}

      {selected && (
        <CargoDetail
          key={`${selected.order.id}-${selected.order.updated_at}-${selected.shipment?.updated_at ?? ""}`}
          row={selected}
          drivers={query.data?.drivers ?? []}
          vehicles={query.data?.vehicles ?? []}
          manage={manage}
          removeAllowed={removeAllowed}
          seePayments={seePayments}
          busy={
            actions.update.isPending ||
            actions.orderStatus.isPending ||
            actions.ship.isPending ||
            actions.shipmentStatus.isPending ||
            actions.assign.isPending ||
            actions.movement.isPending ||
            actions.remove.isPending
          }
          onSave={async (draft) => {
            try {
              await actions.update.mutateAsync({ ...draft, orderId: selected.order.id });
              toast.success("Cargo order updated");
            } catch (error) {
              toast.error("The order was not updated", { description: message(error) });
            }
          }}
          onOrderStatus={(status) =>
            setConfirm({
              title: `Mark this order ${ORDER_STATUS_LABEL[status].toLowerCase()}?`,
              body: "The order status is saved. It does not approve a payment.",
              run: async () => {
                await actions.orderStatus.mutateAsync({ id: selected.order.id, status });
                toast.success("Order status saved");
              },
            })
          }
          onShip={() =>
            setConfirm({
              title: "Create a shipment for this order?",
              body: "The shipment receives its own tracking reference and starts awaiting collection.",
              run: async () => {
                await actions.ship.mutateAsync(selected.order.id);
                toast.success("Shipment created");
              },
            })
          }
          onShipmentStatus={(status, failureReason) =>
            setConfirm({
              title: `Mark this shipment ${SHIPMENT_STATUS_LABEL[status].toLowerCase()}?`,
              body: "The tracking history records who made this change.",
              run: async () => {
                if (!selected.shipment) return;
                await actions.shipmentStatus.mutateAsync({
                  id: selected.shipment.id,
                  status,
                  failureReason,
                });
                toast.success("Shipment status saved");
              },
            })
          }
          onAssign={async (driverId, vehicleId) => {
            if (!selected.shipment) return;
            try {
              await actions.assign.mutateAsync({ id: selected.shipment.id, driverId, vehicleId });
              toast.success("Assignment saved");
            } catch (error) {
              toast.error("Assignment was not saved", { description: message(error) });
            }
          }}
          onMovement={async (values) => {
            if (!selected.shipment) return;
            try {
              await actions.movement.mutateAsync({ id: selected.shipment.id, ...values });
              toast.success("Collection and delivery details saved");
            } catch (error) {
              toast.error("Those details were not saved", { description: message(error) });
            }
          }}
          onDelete={() =>
            setConfirm({
              title: "Delete this cargo order?",
              body: "Only an administrator can delete a cargo order. The shipment and tracking history linked to it are removed with it.",
              run: async () => {
                await actions.remove.mutateAsync(selected.order.id);
                setSelectedId(null);
                toast.success("Cargo order deleted");
              },
            })
          }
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
                pending
                  ?.run()
                  .catch((error: unknown) =>
                    toast.error("The change was refused", { description: message(error) }),
                  );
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

function Overview({
  records,
  counts,
}: {
  records: CargoRecord[];
  counts: ReturnType<typeof countCargo>;
}) {
  const months = monthCounts(records.map((row) => row.order.created_at));
  const rate = deliveryRate(counts.delivered, counts.failed);
  const byVehicle = new Map<string, number>();
  for (const row of records) {
    if (!row.vehicle) continue;
    const label = row.vehicle.registration || row.vehicle.name;
    byVehicle.set(label, (byVehicle.get(label) ?? 0) + 1);
  }
  const orderGroups = Object.entries(ORDER_STATUS_LABEL).map(([status, label]) => ({
    label,
    value: records.filter((row) => row.order.status === status).length,
  }));
  const shipmentGroups = Object.entries(SHIPMENT_STATUS_LABEL).map(([status, label]) => ({
    label,
    value: records.filter((row) => row.shipment?.status === status).length,
  }));
  return (
    <div className="grid gap-4 lg:grid-cols-2">
      <Summary title="Orders by status" rows={orderGroups} />
      <Summary title="Shipments by status" rows={shipmentGroups} />
      <Summary
        title="Cargo volume by month"
        rows={months.map(([month, value]) => ({ label: month, value }))}
        empty="No orders in this date range."
      />
      <Summary
        title="Vehicle utilisation"
        rows={[...byVehicle.entries()].map(([label, value]) => ({ label, value }))}
        empty="No vehicle has been assigned on these orders."
      />
      <AdminPanel>
        <h2 className="font-display text-lg font-bold">Delivery performance</h2>
        <p className="mt-2 text-sm text-muted-foreground">
          {rate === null
            ? "No delivered or failed shipments in this date range."
            : `${rate}% of completed delivery attempts were delivered. ${counts.delivered} delivered, ${counts.failed} failed.`}
        </p>
      </AdminPanel>
    </div>
  );
}

function Summary({
  title,
  rows,
  empty = "Nothing to show yet.",
}: {
  title: string;
  rows: { label: string; value: number }[];
  empty?: string;
}) {
  const visible = rows.filter((row) => row.value > 0);
  return (
    <AdminPanel>
      <h2 className="font-display text-lg font-bold">{title}</h2>
      {visible.length === 0 ? (
        <p className="mt-2 text-sm text-muted-foreground">{empty}</p>
      ) : (
        <ul className="mt-3 space-y-2 text-sm">
          {visible.map((row) => (
            <li
              key={row.label}
              className="flex items-center justify-between gap-3 border-b border-border pb-2"
            >
              <span>{row.label}</span>
              <span className="font-semibold tabular-nums">{row.value}</span>
            </li>
          ))}
        </ul>
      )}
    </AdminPanel>
  );
}

function OrderForm({
  requests,
  services,
  busy,
  onClose,
  onSave,
}: {
  requests: { id: string; reference: string; subject: string; user_id: string | null }[];
  services: { id: string; booking_id: string; amount: number; kind: string; label: string }[];
  busy: boolean;
  onClose: () => void;
  onSave: (draft: CargoDraft) => Promise<void>;
}) {
  const [requestId] = useState(() => crypto.randomUUID());
  const [customerQuery, setCustomerQuery] = useState("");
  const [customers, setCustomers] = useState<
    { id: string; full_name: string | null; email: string | null; phone: string | null }[]
  >([]);
  const [customerId, setCustomerId] = useState("");
  const [description, setDescription] = useState("");
  const [category, setCategory] = useState("");
  const [packages, setPackages] = useState("1");
  const [weight, setWeight] = useState("");
  const [lengthCm, setLengthCm] = useState("");
  const [widthCm, setWidthCm] = useState("");
  const [heightCm, setHeightCm] = useState("");
  const [collectionAddress, setCollectionAddress] = useState("");
  const [deliveryAddress, setDeliveryAddress] = useState("");
  const [collectionContact, setCollectionContact] = useState("");
  const [collectionPhone, setCollectionPhone] = useState("");
  const [deliveryContact, setDeliveryContact] = useState("");
  const [deliveryPhone, setDeliveryPhone] = useState("");
  const [collectionAt, setCollectionAt] = useState("");
  const [deliveryDue, setDeliveryDue] = useState("");
  const [handling, setHandling] = useState("");
  const [estimated, setEstimated] = useState("");
  const [serviceRequestId, setServiceRequestId] = useState("");
  const [bookingId, setBookingId] = useState("");

  return (
    <AdminPanel>
      <div className="flex items-center justify-between gap-3">
        <h2 className="font-display text-xl font-bold">New cargo order</h2>
        <Button variant="outline" onClick={onClose}>
          Close
        </Button>
      </div>
      <form
        className="mt-4 grid gap-3 sm:grid-cols-2"
        onSubmit={(event) => {
          event.preventDefault();
          const count = Number(packages);
          if (!customerId) {
            toast.error("Choose an existing customer");
            return;
          }
          if (!Number.isInteger(count) || count < 1 || count > 500) {
            toast.error("Packages must be a whole number from 1 to 500");
            return;
          }
          void onSave({
            customerId,
            description,
            category,
            packages: count,
            weight: weight ? Number(weight) : null,
            lengthCm: lengthCm ? Number(lengthCm) : null,
            widthCm: widthCm ? Number(widthCm) : null,
            heightCm: heightCm ? Number(heightCm) : null,
            collectionAddress,
            deliveryAddress,
            collectionContact,
            collectionPhone,
            deliveryContact,
            deliveryPhone,
            collectionAt,
            deliveryDue,
            handling,
            estimatedAmount: bookingId ? null : estimated ? Number(estimated) : null,
            serviceRequestId: serviceRequestId || null,
            bookingId: bookingId || null,
            requestId,
          });
        }}
      >
        <label className="grid gap-1 text-sm sm:col-span-2">
          <span className="text-xs font-semibold text-muted-foreground">
            Find an existing customer
          </span>
          <Input
            value={customerQuery}
            placeholder="Name, email or phone"
            onChange={(event) => {
              const value = event.target.value;
              setCustomerQuery(value);
              void searchCargoCustomers(value)
                .then(setCustomers)
                .catch(() => setCustomers([]));
            }}
          />
        </label>
        <label className="grid gap-1 text-sm sm:col-span-2">
          <span className="text-xs font-semibold text-muted-foreground">Customer</span>
          <select
            className="h-10 rounded-md border border-input bg-background px-3"
            value={customerId}
            required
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
        <Field label="Description" value={description} onChange={setDescription} />
        <Field label="Category" value={category} onChange={setCategory} />
        <Field label="Packages" value={packages} onChange={setPackages} />
        <Field label="Weight kg" value={weight} onChange={setWeight} />
        <Field label="Length cm" value={lengthCm} onChange={setLengthCm} />
        <Field label="Width cm" value={widthCm} onChange={setWidthCm} />
        <Field label="Height cm" value={heightCm} onChange={setHeightCm} />
        <Field label="Estimated charge" value={estimated} onChange={setEstimated} />
        <Field
          label="Collection address"
          value={collectionAddress}
          onChange={setCollectionAddress}
        />
        <Field label="Delivery address" value={deliveryAddress} onChange={setDeliveryAddress} />
        <Field
          label="Collection contact"
          value={collectionContact}
          onChange={setCollectionContact}
        />
        <Field label="Collection phone" value={collectionPhone} onChange={setCollectionPhone} />
        <Field label="Delivery contact" value={deliveryContact} onChange={setDeliveryContact} />
        <Field label="Delivery phone" value={deliveryPhone} onChange={setDeliveryPhone} />
        <label className="grid gap-1 text-sm">
          <span className="text-xs font-semibold text-muted-foreground">Collection time</span>
          <Input
            type="datetime-local"
            value={collectionAt}
            onChange={(event) => setCollectionAt(event.target.value)}
          />
        </label>
        <label className="grid gap-1 text-sm">
          <span className="text-xs font-semibold text-muted-foreground">Expected delivery</span>
          <Input
            type="datetime-local"
            value={deliveryDue}
            onChange={(event) => setDeliveryDue(event.target.value)}
          />
        </label>
        <label className="grid gap-1 text-sm sm:col-span-2">
          <span className="text-xs font-semibold text-muted-foreground">
            Existing cargo request
          </span>
          <select
            className="h-10 rounded-md border border-input bg-background px-3"
            value={serviceRequestId}
            onChange={(event) => setServiceRequestId(event.target.value)}
          >
            <option value="">None</option>
            {requests.map((request) => (
              <option key={request.id} value={request.id}>
                {request.reference} · {request.subject}
              </option>
            ))}
          </select>
        </label>
        <label className="grid gap-1 text-sm sm:col-span-2">
          <span className="text-xs font-semibold text-muted-foreground">
            Linked booking service
          </span>
          <select
            className="h-10 rounded-md border border-input bg-background px-3"
            value={bookingId}
            onChange={(event) => setBookingId(event.target.value)}
          >
            <option value="">None</option>
            {services.map((service) => (
              <option key={service.id} value={service.booking_id}>
                {service.label} · {service.kind} · {service.amount}
              </option>
            ))}
          </select>
        </label>
        <label className="grid gap-1 text-sm sm:col-span-2">
          <Label htmlFor="handling">Special handling</Label>
          <Textarea
            id="handling"
            value={handling}
            onChange={(event) => setHandling(event.target.value)}
            rows={3}
          />
        </label>
        <div className="sm:col-span-2">
          <Button type="submit" variant="gold" disabled={busy}>
            Save cargo order
          </Button>
        </div>
      </form>
    </AdminPanel>
  );
}

function CargoDetail({
  row,
  drivers,
  vehicles,
  manage,
  removeAllowed,
  seePayments,
  busy,
  onSave,
  onOrderStatus,
  onShip,
  onShipmentStatus,
  onAssign,
  onMovement,
  onDelete,
}: {
  row: CargoRecord;
  drivers: { id: string; full_name: string | null; phone: string | null }[];
  vehicles: { id: string; name: string; registration: string | null }[];
  manage: boolean;
  removeAllowed: boolean;
  seePayments: boolean;
  busy: boolean;
  onSave: (draft: CargoDraft) => Promise<void>;
  onOrderStatus: (status: CargoOrderStatus) => void;
  onShip: () => void;
  onShipmentStatus: (status: CargoShipmentStatus, failureReason: string) => void;
  onAssign: (driverId: string | null, vehicleId: string | null) => Promise<void>;
  onMovement: (values: {
    collectedAt: string;
    deliveredAt: string;
    notes: string;
    failureReason: string;
  }) => Promise<void>;
  onDelete: () => void;
}) {
  const history = useCargoHistory(row.order.id, row.shipment?.id ?? null);
  const [description, setDescription] = useState(row.order.description);
  const [category, setCategory] = useState(row.order.category);
  const [packages, setPackages] = useState(String(row.order.packages));
  const [weight, setWeight] = useState(row.order.weight_kg?.toString() ?? "");
  const [collectionAddress, setCollectionAddress] = useState(row.order.collection_address);
  const [deliveryAddress, setDeliveryAddress] = useState(row.order.delivery_address);
  const [collectionContact, setCollectionContact] = useState(row.order.collection_contact ?? "");
  const [collectionPhone, setCollectionPhone] = useState(row.order.collection_phone ?? "");
  const [deliveryContact, setDeliveryContact] = useState(row.order.delivery_contact ?? "");
  const [deliveryPhone, setDeliveryPhone] = useState(row.order.delivery_phone ?? "");
  const [collectionAt, setCollectionAt] = useState(localInput(row.order.collection_at));
  const [deliveryDue, setDeliveryDue] = useState(localInput(row.order.delivery_due_at));
  const [handling, setHandling] = useState(row.order.handling_notes ?? "");
  const [estimated, setEstimated] = useState(String(row.order.estimated_amount ?? ""));
  const [driverId, setDriverId] = useState(row.shipment?.driver_id ?? "");
  const [vehicleId, setVehicleId] = useState(row.shipment?.vehicle_id ?? "");
  const [collectedAt, setCollectedAt] = useState(localInput(row.shipment?.collected_at ?? null));
  const [deliveredAt, setDeliveredAt] = useState(localInput(row.shipment?.delivered_at ?? null));
  const [notes, setNotes] = useState(row.shipment?.delivery_notes ?? "");
  const [failureReason, setFailureReason] = useState(row.shipment?.failure_reason ?? "");
  const closed = row.order.status === "cancelled" || row.order.status === "returned";
  const catalogueLocked = Boolean(row.order.booking_id);
  const nextOrders = allowedOrderTargets(row.order.status as CargoOrderStatus);
  const nextShipments = row.shipment
    ? allowedShipmentTargets(row.shipment.status as CargoShipmentStatus)
    : [];

  return (
    <AdminPanel>
      <div className="flex flex-wrap items-start justify-between gap-3">
        <div>
          <p className="font-mono text-xs font-bold text-muted-foreground">
            {row.order.reference}
            {row.shipment ? ` · ${row.shipment.reference}` : ""}
          </p>
          <h2 className="mt-1 font-display text-xl font-bold">Cargo details</h2>
        </div>
        <StatusPill
          status={row.shipment?.status ?? row.order.status}
          label={
            row.shipment
              ? SHIPMENT_STATUS_LABEL[row.shipment.status as CargoShipmentStatus]
              : ORDER_STATUS_LABEL[row.order.status as CargoOrderStatus]
          }
        />
      </div>
      <div className="mt-4 grid gap-3 md:grid-cols-2 text-sm">
        <p>
          <span className="font-semibold">Customer. </span>
          {row.customer?.full_name || "Unnamed"} ·{" "}
          {row.customer?.phone || row.customer?.email || "No contact"}
        </p>
        <p>
          <span className="font-semibold">Opened. </span>
          {lusakaStamp(row.order.created_at)} · {row.creator?.full_name || "Staff"}
        </p>
        <p>
          <span className="font-semibold">Charge. </span>
          {money(row.order.estimated_amount, row.order.currency)}
          {catalogueLocked ? " from the booking catalogue" : " estimated"}
        </p>
        <p>
          <span className="font-semibold">Payment. </span>
          {seePayments
            ? `${row.paymentStatus ?? "No payment record"} · verified ${money(row.verifiedAmount, row.order.currency)}`
            : "Hidden for this role"}
        </p>
      </div>
      {manage && !closed && (
        <form
          className="mt-5 grid gap-3 sm:grid-cols-2"
          onSubmit={(event) => {
            event.preventDefault();
            const count = Number(packages);
            if (!Number.isInteger(count) || count < 1) {
              toast.error("Packages must be a whole number from 1 to 500");
              return;
            }
            void onSave({
              customerId: row.order.user_id ?? "",
              description,
              category,
              packages: count,
              weight: weight ? Number(weight) : null,
              lengthCm: row.order.length_cm,
              widthCm: row.order.width_cm,
              heightCm: row.order.height_cm,
              collectionAddress,
              deliveryAddress,
              collectionContact,
              collectionPhone,
              deliveryContact,
              deliveryPhone,
              collectionAt,
              deliveryDue,
              handling,
              estimatedAmount: catalogueLocked ? null : estimated ? Number(estimated) : null,
              serviceRequestId: row.order.service_request_id,
              bookingId: row.order.booking_id,
              requestId: row.order.client_request_id ?? crypto.randomUUID(),
            });
          }}
        >
          <Field label="Description" value={description} onChange={setDescription} />
          <Field label="Category" value={category} onChange={setCategory} />
          <Field label="Packages" value={packages} onChange={setPackages} />
          <Field label="Weight kg" value={weight} onChange={setWeight} />
          <Field
            label="Collection address"
            value={collectionAddress}
            onChange={setCollectionAddress}
          />
          <Field label="Delivery address" value={deliveryAddress} onChange={setDeliveryAddress} />
          <Field
            label="Collection contact"
            value={collectionContact}
            onChange={setCollectionContact}
          />
          <Field label="Collection phone" value={collectionPhone} onChange={setCollectionPhone} />
          <Field label="Delivery contact" value={deliveryContact} onChange={setDeliveryContact} />
          <Field label="Delivery phone" value={deliveryPhone} onChange={setDeliveryPhone} />
          <label className="grid gap-1 text-sm">
            <span className="text-xs font-semibold text-muted-foreground">Collection time</span>
            <Input
              type="datetime-local"
              value={collectionAt}
              onChange={(event) => setCollectionAt(event.target.value)}
            />
          </label>
          <label className="grid gap-1 text-sm">
            <span className="text-xs font-semibold text-muted-foreground">Expected delivery</span>
            <Input
              type="datetime-local"
              value={deliveryDue}
              onChange={(event) => setDeliveryDue(event.target.value)}
            />
          </label>
          <Field
            label={catalogueLocked ? "Catalogue charge" : "Estimated charge"}
            value={estimated}
            readOnly={catalogueLocked}
            onChange={setEstimated}
          />
          <label className="grid gap-1 text-sm sm:col-span-2">
            <span className="text-xs font-semibold text-muted-foreground">Handling</span>
            <Textarea
              value={handling}
              onChange={(event) => setHandling(event.target.value)}
              rows={2}
            />
          </label>
          <div className="sm:col-span-2">
            <Button type="submit" variant="gold" disabled={busy}>
              Save order
            </Button>
          </div>
        </form>
      )}
      {manage && (
        <div className="mt-4 flex flex-wrap gap-2">
          {nextOrders.map((status) => (
            <Button
              key={status}
              variant={status === "cancelled" ? "outline" : "gold"}
              disabled={busy}
              onClick={() => onOrderStatus(status)}
            >
              {ORDER_STATUS_LABEL[status]}
            </Button>
          ))}
          {!row.shipment && row.order.status === "confirmed" && (
            <Button variant="outline" disabled={busy} onClick={onShip}>
              Create shipment
            </Button>
          )}
          {removeAllowed && (
            <Button variant="outline" disabled={busy} onClick={onDelete}>
              Delete
            </Button>
          )}
        </div>
      )}
      {row.shipment &&
        manage &&
        row.shipment.status !== "delivered" &&
        row.shipment.status !== "cancelled" &&
        row.shipment.status !== "returned" && (
          <form
            className="mt-5 grid gap-3 sm:grid-cols-2"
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
            </div>
          </form>
        )}
      {row.shipment && manage && (
        <form
          className="mt-5 grid gap-3 sm:grid-cols-2"
          onSubmit={(event) => {
            event.preventDefault();
            void onMovement({ collectedAt, deliveredAt, notes, failureReason });
          }}
        >
          <label className="grid gap-1 text-sm">
            <span className="text-xs font-semibold text-muted-foreground">Actual collection</span>
            <Input
              type="datetime-local"
              value={collectedAt}
              onChange={(event) => setCollectedAt(event.target.value)}
            />
          </label>
          <label className="grid gap-1 text-sm">
            <span className="text-xs font-semibold text-muted-foreground">Actual delivery</span>
            <Input
              type="datetime-local"
              value={deliveredAt}
              onChange={(event) => setDeliveredAt(event.target.value)}
            />
          </label>
          <label className="grid gap-1 text-sm sm:col-span-2">
            <span className="text-xs font-semibold text-muted-foreground">Delivery notes</span>
            <Textarea value={notes} onChange={(event) => setNotes(event.target.value)} rows={2} />
          </label>
          <Field label="Failed delivery reason" value={failureReason} onChange={setFailureReason} />
          <div className="sm:col-span-2">
            <Button type="submit" variant="outline" disabled={busy}>
              Save collection and delivery
            </Button>
          </div>
        </form>
      )}
      {manage && row.shipment && (
        <div className="mt-4 flex flex-wrap gap-2">
          {nextShipments.map((status) => (
            <Button
              key={status}
              variant={status === "cancelled" || status === "failed_delivery" ? "outline" : "gold"}
              disabled={busy}
              onClick={() => {
                if (status === "failed_delivery" && !failureReason.trim()) {
                  toast.error("Record why the delivery failed");
                  return;
                }
                onShipmentStatus(status, failureReason);
              }}
            >
              {SHIPMENT_STATUS_LABEL[status]}
            </Button>
          ))}
        </div>
      )}
      <div className="mt-6 grid gap-4 lg:grid-cols-2">
        <div>
          <h3 className="text-sm font-bold">Tracking</h3>
          <ul className="mt-2 space-y-2 text-sm">
            {(history.data?.events ?? []).length === 0 && (
              <li className="text-muted-foreground">No tracking events yet.</li>
            )}
            {(history.data?.events ?? []).map((event) => (
              <li key={event.id} className="rounded-md border border-border p-2">
                <p className="font-medium">{event.note || event.status}</p>
                <p className="text-xs text-muted-foreground">{lusakaStamp(event.created_at)}</p>
              </li>
            ))}
          </ul>
        </div>
        <div>
          <h3 className="text-sm font-bold">Activity</h3>
          <ul className="mt-2 space-y-2 text-sm">
            {(history.data?.audit ?? []).length === 0 && (
              <li className="text-muted-foreground">No audit rows are visible for this role.</li>
            )}
            {(history.data?.audit ?? []).map((event) => (
              <li key={event.id} className="rounded-md border border-border p-2">
                <p className="font-medium">{event.action.replace(/_/g, " ")}</p>
                <p className="text-xs text-muted-foreground">
                  {event.actor_email || "System"} · {lusakaStamp(event.created_at)}
                </p>
              </li>
            ))}
          </ul>
        </div>
      </div>
    </AdminPanel>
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

function SelectFilter({
  label,
  value,
  options,
  onChange,
}: {
  label: string;
  value: string;
  options: [string, string][];
  onChange: (value: string) => void;
}) {
  return (
    <label className="grid gap-1 text-sm">
      <span className="text-xs font-semibold text-muted-foreground">{label}</span>
      <select
        className="h-10 rounded-md border border-input bg-background px-3"
        value={value}
        onChange={(event) => onChange(event.target.value)}
      >
        {options.map(([id, name]) => (
          <option key={id} value={id}>
            {name}
          </option>
        ))}
      </select>
    </label>
  );
}

function Field({
  label,
  value,
  onChange,
  readOnly = false,
}: {
  label: string;
  value: string;
  onChange: (value: string) => void;
  readOnly?: boolean;
}) {
  return (
    <label className="grid gap-1 text-sm">
      <span className="text-xs font-semibold text-muted-foreground">{label}</span>
      <Input readOnly={readOnly} value={value} onChange={(event) => onChange(event.target.value)} />
    </label>
  );
}
