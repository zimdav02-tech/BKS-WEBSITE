import { useMemo, useState } from "react";
import { createFileRoute, Link, useNavigate } from "@tanstack/react-router";
import {
  AlertTriangle,
  Building2,
  CalendarClock,
  Car,
  CircleDollarSign,
  ClipboardList,
  CreditCard,
  Radio,
  Ticket,
  Users,
} from "lucide-react";
import { Button } from "@/components/ui/button";
import {
  AdminPageHeading,
  AdminPanel,
  AdminSkeleton,
  KpiCard,
  StatusDot,
} from "@/components/admin/AdminUI";
import { StatusPill, money } from "@/components/portal/status";
import {
  useAdminApartments,
  useAdminBookings,
  useAdminCustomers,
  useAdminPayments,
  useAdminRealtime,
  useAdminRequests,
  useAdminTransfers,
  useAdminVehicles,
} from "@/hooks/useAdminData";
import { useProfile } from "@/hooks/usePortal";
import { greetingFor, summarizeHome, type AttentionItem, type HomePeriod } from "@/lib/admin-home";

export const Route = createFileRoute("/_authenticated/admin/")({
  head: () => ({
    meta: [
      { title: "Admin Dashboard | BKS" },
      {
        name: "description",
        content: "Live BKS bookings, payments, fleet and apartment position.",
      },
      { property: "og:title", content: "BKS Admin Dashboard" },
      {
        property: "og:description",
        content: "Live operational position for BKS Investment Group.",
      },
      { property: "og:type", content: "website" },
      { name: "twitter:card", content: "summary_large_image" },
    ],
  }),
  component: AdminDashboard,
});

const PERIODS: { id: HomePeriod; label: string }[] = [
  { id: "day", label: "Today" },
  { id: "week", label: "This week" },
  { id: "month", label: "This month" },
];

const STATUS_TONE: Record<string, "success" | "warning" | "danger" | "neutral"> = {
  approved: "success",
  in_progress: "success",
  completed: "success",
  pending: "warning",
  under_review: "warning",
  cancelled: "danger",
  rejected: "danger",
};

function paymentLabel(status: string) {
  if (status === "none") return "No payment";
  if (status === "pending") return "Awaiting verification";
  if (status === "under_review") return "Under review";
  if (status === "approved") return "Verified";
  return status.replaceAll("_", " ");
}

function AdminDashboard() {
  useAdminRealtime();
  const navigate = useNavigate();
  const profile = useProfile();
  const bookings = useAdminBookings();
  const payments = useAdminPayments();
  const customers = useAdminCustomers();
  const requests = useAdminRequests();
  const transfers = useAdminTransfers();
  const apartments = useAdminApartments();
  const vehicles = useAdminVehicles();
  const [period, setPeriod] = useState<HomePeriod>("day");

  const loading =
    bookings.isLoading ||
    payments.isLoading ||
    customers.isLoading ||
    requests.isLoading ||
    transfers.isLoading ||
    apartments.isLoading ||
    vehicles.isLoading;

  const failed =
    bookings.isError ||
    payments.isError ||
    customers.isError ||
    requests.isError ||
    transfers.isError ||
    apartments.isError ||
    vehicles.isError;

  const summary = useMemo(() => {
    if (loading || failed) return null;
    return summarizeHome({
      period,
      customers: (customers.data ?? []).map((person) => ({
        id: person.id,
        created_at: person.created_at,
        roles: person.roles,
      })),
      bookings: (bookings.data ?? []).map((booking) => ({
        id: booking.id,
        reference: booking.reference,
        status: booking.status,
        created_at: booking.created_at,
        start_date: booking.start_date,
        title: booking.title,
        profiles: booking.profiles
          ? { full_name: booking.profiles.full_name, email: booking.profiles.email }
          : null,
        booking_services: (booking.booking_services ?? []).map((service) => ({
          kind: service.kind,
          label: service.label,
          vehicle_id: service.vehicle_id,
        })),
      })),
      payments: (payments.data ?? []).map((payment) => ({
        id: payment.id,
        booking_id: payment.booking_id,
        amount: payment.amount,
        currency: payment.currency,
        status: payment.status,
        created_at: payment.created_at,
        reference: payment.reference,
      })),
      vehicles: (vehicles.data ?? []).map((vehicle) => {
        const row = vehicle as {
          status?: string | null;
          is_active: boolean;
          id: string;
          name: string;
          registration: string | null;
        };
        return {
          id: row.id,
          name: row.name,
          status: row.status ?? null,
          is_active: row.is_active,
          registration: row.registration,
        };
      }),
      apartments: (apartments.data ?? []).map((apartment) => {
        const row = apartment as {
          id: string;
          name: string;
          is_active: boolean;
          hold_reason?: string | null;
        };
        return {
          id: row.id,
          name: row.name,
          is_active: row.is_active,
          hold_reason: row.hold_reason ?? null,
        };
      }),
      requests: (requests.data ?? []).map((request) => ({
        id: request.id,
        reference: request.reference,
        status: request.status,
        subject: request.subject,
        created_at: request.created_at,
        contact_name: request.contact_name,
      })),
      transfers: (transfers.data ?? []).map((transfer) => ({
        id: transfer.id,
        booking_id: transfer.booking_id,
        flight_number: transfer.flight_number,
        airport: transfer.airport,
        driver_name: transfer.driver_name,
        stage: transfer.stage,
        arrival_at: transfer.arrival_at,
        vehicle_id: transfer.vehicle_id,
      })),
    });
  }, [
    apartments.data,
    bookings.data,
    customers.data,
    failed,
    loading,
    payments.data,
    period,
    requests.data,
    transfers.data,
    vehicles.data,
  ]);

  const firstName = (profile.data?.full_name || "").split(" ")[0];
  const title = `${greetingFor()}${firstName ? `, ${firstName}` : ""}`;

  function retry() {
    void bookings.refetch();
    void payments.refetch();
    void customers.refetch();
    void requests.refetch();
    void transfers.refetch();
    void apartments.refetch();
    void vehicles.refetch();
  }

  function openBooking(id: string) {
    void navigate({ to: "/admin/bookings", search: { booking: id } });
  }

  if (loading && !summary) return <AdminSkeleton />;

  if (failed || !summary) {
    const message =
      bookings.error?.message ||
      payments.error?.message ||
      customers.error?.message ||
      "The dashboard could not load live records.";
    return (
      <div className="space-y-7">
        <AdminPageHeading
          eyebrow="Command centre"
          title={title}
          description="Live records from bookings, payments, customers, fleet and apartments."
        />
        <AdminPanel>
          <p className="font-display text-lg font-bold">Records could not be loaded</p>
          <p className="mt-2 text-sm text-muted-foreground">{message}</p>
          <Button className="mt-4" variant="outline" onClick={retry}>
            Try again
          </Button>
        </AdminPanel>
      </div>
    );
  }

  const periodName = summary.bounds.label.toLowerCase();
  const cards = [
    {
      label: "Registered customers",
      value: String(summary.customersTotal),
      delta: `${summary.customersInPeriod} joined ${periodName}`,
      to: "/admin/customers",
      icon: Users,
    },
    {
      label: "Total bookings",
      value: String(summary.bookingsTotal),
      delta: `${summary.bookingsInPeriod} ${periodName}`,
      to: "/admin/bookings",
      icon: Ticket,
    },
    {
      label: "Bookings received today",
      value: String(summary.bookingsToday),
      delta: "Africa/Lusaka",
      to: "/admin/bookings",
      icon: CalendarClock,
    },
    {
      label: "Pending bookings",
      value: String(summary.pendingInPeriod),
      delta: `${summary.pendingOpen} awaiting review`,
      to: "/admin/bookings",
      icon: ClipboardList,
    },
    {
      label: "Confirmed bookings",
      value: String(summary.confirmedInPeriod),
      delta:
        summary.inProgressInPeriod > 0 ? `${summary.inProgressInPeriod} in progress` : periodName,
      to: "/admin/bookings",
      icon: Ticket,
    },
    {
      label: "Completed bookings",
      value: String(summary.completedInPeriod),
      delta: periodName,
      to: "/admin/bookings",
      icon: Ticket,
    },
    {
      label: "Cancelled bookings",
      value: String(summary.cancelledInPeriod),
      delta: periodName,
      to: "/admin/bookings",
      icon: Ticket,
    },
    {
      label: "Recorded payments",
      value: String(summary.paymentsTotal),
      delta: `${summary.paymentsInPeriod} ${periodName}`,
      to: "/admin/payments",
      icon: CreditCard,
    },
    {
      label: "Awaiting verification",
      value: String(summary.awaitingVerification),
      delta: "Open payments",
      to: "/admin/payments",
      icon: CreditCard,
    },
    {
      label: "Outstanding payments",
      value: summary.outstandingMixed
        ? "Mixed"
        : money(summary.outstandingAmount, summary.outstandingCurrency),
      delta: summary.outstandingMixed
        ? "More than one currency"
        : `${summary.awaitingVerification} open`,
      to: "/admin/payments",
      icon: CircleDollarSign,
    },
    {
      label: "Available vehicles",
      value: String(summary.availableVehicles),
      delta: `of ${summary.registeredVehicles} registered`,
      to: "/admin/vehicles",
      icon: Car,
    },
    {
      label: "Registered apartments",
      value: String(summary.registeredApartments),
      delta: `${summary.activeApartments} active`,
      to: "/admin/apartments",
      icon: Building2,
    },
  ];

  return (
    <div className="min-w-0 space-y-7">
      <AdminPageHeading
        eyebrow="Command centre"
        title={title}
        description="Figures below are counted from the database. They refresh when bookings, payments, customers, fleet or apartments change."
        action={
          <Button variant="gold" asChild>
            <Link to="/admin/operations">
              <Radio /> Open live operations
            </Link>
          </Button>
        }
      />

      <div className="flex flex-col gap-3 sm:flex-row sm:items-center sm:justify-between">
        <div className="flex flex-wrap gap-2" role="group" aria-label="Operational period">
          {PERIODS.map((item) => (
            <Button
              key={item.id}
              size="sm"
              variant={period === item.id ? "gold" : "outline"}
              className="h-11 px-4 text-sm"
              aria-pressed={period === item.id}
              onClick={() => setPeriod(item.id)}
            >
              {item.label}
            </Button>
          ))}
        </div>
        <p className="text-xs font-semibold text-muted-foreground">
          {summary.bounds.label} · status counts follow this period · queues, fleet and apartments
          are current
        </p>
      </div>

      <div className="grid gap-3 sm:grid-cols-2 xl:grid-cols-4">
        {cards.map((card) => (
          <KpiCard key={card.label} {...card} />
        ))}
      </div>

      <AdminPanel>
        <div className="flex flex-wrap items-center justify-between gap-3">
          <div>
            <p className="text-xs font-bold uppercase tracking-[0.16em] text-muted-foreground">
              Recent bookings
            </p>
            <h2 className="mt-1 font-display text-lg font-bold">{summary.bounds.label}</h2>
          </div>
          <Button variant="ghost" size="sm" asChild>
            <Link to="/admin/bookings">Open bookings</Link>
          </Button>
        </div>
        {summary.recent.length === 0 ? (
          <p className="mt-6 text-sm text-muted-foreground">
            No bookings were created {periodName}.
          </p>
        ) : (
          <>
            <ul className="mt-5 space-y-3 md:hidden">
              {summary.recent.map((row) => (
                <li key={row.id}>
                  <button
                    type="button"
                    className="block w-full rounded-md border bg-muted/30 p-3 text-left"
                    onClick={() => openBooking(row.id)}
                  >
                    <span className="block font-semibold">{row.reference}</span>
                    <span className="mt-1 block text-sm">{row.customer}</span>
                    <span className="mt-1 block text-xs text-muted-foreground">
                      {row.service} · {row.date}
                    </span>
                    <span className="mt-2 flex flex-wrap items-center gap-2">
                      <StatusDot
                        label={row.status.replaceAll("_", " ")}
                        tone={STATUS_TONE[row.status] ?? "neutral"}
                      />
                      {row.paymentStatus === "none" ? (
                        <span className="text-xs text-muted-foreground">No payment</span>
                      ) : (
                        <StatusPill
                          status={row.paymentStatus}
                          label={paymentLabel(row.paymentStatus)}
                        />
                      )}
                    </span>
                  </button>
                </li>
              ))}
            </ul>
            <div className="mt-5 hidden overflow-x-auto md:block">
              <table className="w-full min-w-[46rem] text-left text-sm">
                <thead className="border-b text-xs text-muted-foreground">
                  <tr>
                    <th className="pb-3 font-medium">Reference</th>
                    <th className="pb-3 font-medium">Customer</th>
                    <th className="pb-3 font-medium">Service</th>
                    <th className="pb-3 font-medium">Booking date</th>
                    <th className="pb-3 font-medium">Status</th>
                    <th className="pb-3 font-medium">Payment</th>
                  </tr>
                </thead>
                <tbody>
                  {summary.recent.map((row) => (
                    <tr key={row.id} className="border-b last:border-0">
                      <td className="py-3 font-semibold">
                        <button
                          type="button"
                          className="text-left underline-offset-2 hover:underline"
                          onClick={() => openBooking(row.id)}
                        >
                          {row.reference}
                        </button>
                      </td>
                      <td className="py-3">{row.customer}</td>
                      <td className="py-3">{row.service}</td>
                      <td className="py-3 text-muted-foreground">{row.date}</td>
                      <td className="py-3">
                        <StatusDot
                          label={row.status.replaceAll("_", " ")}
                          tone={STATUS_TONE[row.status] ?? "neutral"}
                        />
                      </td>
                      <td className="py-3">
                        {row.paymentStatus === "none" ? (
                          <span className="text-muted-foreground">No payment</span>
                        ) : (
                          <StatusPill
                            status={row.paymentStatus}
                            label={paymentLabel(row.paymentStatus)}
                          />
                        )}
                      </td>
                    </tr>
                  ))}
                </tbody>
              </table>
            </div>
          </>
        )}
      </AdminPanel>

      <div>
        <h2 className="font-display text-lg font-bold">Pending actions</h2>
        <p className="mt-1 text-sm text-muted-foreground">
          Open work from the current records. These queues stay visible on every period.
        </p>
        <div className="mt-4 grid gap-4 lg:grid-cols-2">
          <Queue
            title="Bookings awaiting review"
            empty="No bookings are waiting for review."
            items={summary.awaitingReview}
          />
          <Queue
            title="Payments awaiting verification"
            empty="No payments are waiting for verification."
            items={summary.awaitingPayments}
          />
          <Queue
            title="New service requests"
            empty="No new service requests."
            items={summary.newRequests}
            note={
              summary.requestsInReview > 0
                ? `${summary.requestsInReview} already in review`
                : undefined
            }
          />
          <Queue
            title="Upcoming reservations"
            empty={`No reservations are scheduled ${periodName}.`}
            items={summary.upcoming}
          />
          <Queue
            title="Operational issues"
            empty="No fleet, apartment or transfer issues are flagged."
            items={summary.issues}
            icon
          />
        </div>
      </div>
    </div>
  );
}

function Queue({
  title,
  empty,
  items,
  note,
  icon,
}: {
  title: string;
  empty: string;
  items: AttentionItem[];
  note?: string;
  icon?: boolean;
}) {
  const shown = items.slice(0, 6);
  return (
    <AdminPanel>
      <div className="flex items-start justify-between gap-3">
        <h3 className="font-display text-base font-bold">{title}</h3>
        <span className="text-xs font-semibold text-muted-foreground">{items.length}</span>
      </div>
      {note && <p className="mt-1 text-xs text-muted-foreground">{note}</p>}
      {shown.length === 0 ? (
        <p className="mt-4 text-sm text-muted-foreground">{empty}</p>
      ) : (
        <ul className="mt-3 divide-y">
          {shown.map((item) => (
            <li key={item.id}>
              <AttentionLink item={item} icon={icon} />
            </li>
          ))}
        </ul>
      )}
      {items.length > shown.length && (
        <p className="mt-3 text-xs text-muted-foreground">{items.length - shown.length} more</p>
      )}
    </AdminPanel>
  );
}

function AttentionLink({ item, icon }: { item: AttentionItem; icon?: boolean }) {
  const className = "flex min-h-11 items-center gap-3 py-3 text-sm hover:text-foreground";
  const body = (
    <>
      {icon && <AlertTriangle className="mt-0.5 size-4 shrink-0 text-destructive" />}
      <span className="min-w-0">
        <span className="block font-semibold">{item.title}</span>
        <span className="mt-0.5 block truncate text-xs text-muted-foreground">{item.detail}</span>
      </span>
    </>
  );
  if (item.search) {
    return (
      <Link to="/admin/bookings" search={{ booking: item.search.booking }} className={className}>
        {body}
      </Link>
    );
  }
  return (
    <Link to={item.href as never} className={className}>
      {body}
    </Link>
  );
}
