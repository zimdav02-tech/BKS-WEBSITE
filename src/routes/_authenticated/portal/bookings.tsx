import { useMemo, useState } from "react";
import { createFileRoute } from "@tanstack/react-router";
import { Search, Ticket } from "lucide-react";
import { Input } from "@/components/ui/input";
import {
  EmptyState,
  ErrorState,
  PageHeading,
  PanelCard,
  RowSkeleton,
} from "@/components/portal/ui";
import { money, StatusPill } from "@/components/portal/status";
import { useBookings, type BookingWithServices } from "@/hooks/usePortal";

const SERVICE_LABEL: Record<string, string> = {
  apartment: "Furnished apartment",
  vehicle: "Car hire",
  airport_transfer: "Airport transfer",
};

function detailText(value: unknown) {
  if (!value || typeof value !== "object" || Array.isArray(value)) return [];
  const record = value as Record<string, unknown>;
  const guests =
    typeof record.guests === "number"
      ? [`${record.guests} guest${record.guests === 1 ? "" : "s"}`]
      : [];
  const passengers =
    typeof record.passengers === "number"
      ? [`${record.passengers} passenger${record.passengers === 1 ? "" : "s"}`]
      : [];
  const text = ["pickup", "destination", "airport", "airline", "flight_number"].flatMap((key) =>
    typeof record[key] === "string" && record[key].trim() ? [record[key].trim()] : [],
  );
  return [...guests, ...passengers, ...text];
}

function serviceLines(booking: BookingWithServices) {
  if (booking.booking_services.length === 0) return booking.title || "Booking";
  return booking.booking_services
    .map((service) => {
      const type = SERVICE_LABEL[service.kind] ?? service.label;
      const place = [
        service.apartments?.name,
        service.vehicles
          ? [service.vehicles.name, service.vehicles.registration].filter(Boolean).join(" ")
          : "",
        ...detailText(service.details),
      ].filter(Boolean);
      return place.length ? `${type}: ${place.join(" · ")}` : type;
    })
    .join("; ");
}

function submittedOn(value: string) {
  return new Intl.DateTimeFormat("en-GB", {
    timeZone: "Africa/Lusaka",
    day: "2-digit",
    month: "short",
    year: "numeric",
  }).format(new Date(value));
}

export const Route = createFileRoute("/_authenticated/portal/bookings")({
  head: () => ({
    meta: [
      { title: "My Bookings | BKS Customer Portal" },
      {
        name: "description",
        content:
          "Search, filter and review every BKS booking with references, dates, amounts and status.",
      },
      { property: "og:title", content: "My Bookings | BKS Customer Portal" },
      { property: "og:description", content: "Your complete BKS booking history in one place." },
      { property: "og:type", content: "website" },
      { name: "twitter:card", content: "summary_large_image" },
    ],
  }),
  component: Bookings,
});

function Bookings() {
  const { data, isLoading, isError, refetch } = useBookings();
  const [q, setQ] = useState("");

  const rows = useMemo(() => {
    const term = q.trim().toLowerCase();
    return (data ?? []).filter(
      (b) =>
        !term ||
        b.reference.toLowerCase().includes(term) ||
        (b.title ?? "").toLowerCase().includes(term) ||
        b.status.toLowerCase().includes(term),
    );
  }, [data, q]);

  return (
    <div>
      <PageHeading
        title="My Bookings"
        description="Every booking you have submitted. Online payment is a later stage, so a booking here is not marked as paid."
      />

      <PanelCard>
        <label className="relative block max-w-sm">
          <Search
            className="pointer-events-none absolute left-3 top-1/2 size-4 -translate-y-1/2 text-muted-foreground"
            aria-hidden
          />
          <Input
            className="pl-9"
            placeholder="Search reference, title or status"
            value={q}
            onChange={(e) => setQ(e.target.value)}
            aria-label="Search bookings"
          />
        </label>

        <div className="mt-6">
          {isLoading ? (
            <RowSkeleton />
          ) : isError ? (
            <ErrorState onRetry={() => void refetch()} />
          ) : rows.length === 0 ? (
            <EmptyState
              icon={Ticket}
              title="No bookings found"
              description="When you book a BKS service it will appear here with its reference and live status."
              actionLabel="Browse services"
              to="/services"
            />
          ) : (
            <>
              <ul className="space-y-3 md:hidden">
                {rows.map((b) => (
                  <li key={b.id} className="rounded-2xl border border-border p-3">
                    <p className="font-mono text-xs font-bold">{b.reference}</p>
                    <p className="mt-1 text-sm font-medium">{serviceLines(b)}</p>
                    <p className="mt-1 text-xs text-muted-foreground">
                      {b.start_date ?? "Date to be confirmed"}
                      {b.end_date ? ` → ${b.end_date}` : ""} · Submitted {submittedOn(b.created_at)}
                    </p>
                    <p className="mt-1 text-sm font-semibold tabular-nums">
                      {money(b.total_amount, b.currency ?? "ZMW")}
                    </p>
                    <div className="mt-2 flex flex-wrap gap-2">
                      <StatusPill status={b.status} />
                      <StatusPill status={b.stage} />
                    </div>
                  </li>
                ))}
              </ul>
              <div className="hidden overflow-x-auto md:block">
                <table className="w-full min-w-[46rem] text-sm">
                  <thead className="text-left text-xs uppercase tracking-wide text-muted-foreground">
                    <tr>
                      <th className="px-3 py-2">Reference</th>
                      <th className="px-3 py-2">Service</th>
                      <th className="px-3 py-2">Dates</th>
                      <th className="px-3 py-2">Submitted</th>
                      <th className="px-3 py-2">Amount</th>
                      <th className="px-3 py-2">Status</th>
                    </tr>
                  </thead>
                  <tbody>
                    {rows.map((b) => (
                      <tr
                        key={b.id}
                        className="border-t border-border transition hover:bg-muted/40"
                      >
                        <td className="px-3 py-3 font-mono text-xs">{b.reference}</td>
                        <td className="px-3 py-3 font-medium">{serviceLines(b)}</td>
                        <td className="px-3 py-3 text-muted-foreground">
                          {b.start_date ?? "TBC"}
                          {b.end_date ? ` → ${b.end_date}` : ""}
                        </td>
                        <td className="px-3 py-3 text-muted-foreground">
                          {submittedOn(b.created_at)}
                        </td>
                        <td className="px-3 py-3 tabular-nums">
                          {money(b.total_amount, b.currency ?? "ZMW")}
                        </td>
                        <td className="px-3 py-3">
                          <div className="flex flex-wrap gap-2">
                            <StatusPill status={b.status} />
                            <StatusPill status={b.stage} />
                          </div>
                        </td>
                      </tr>
                    ))}
                  </tbody>
                </table>
              </div>
            </>
          )}
        </div>
      </PanelCard>
    </div>
  );
}
