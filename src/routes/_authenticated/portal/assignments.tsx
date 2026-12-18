import { useState } from "react";
import { createFileRoute } from "@tanstack/react-router";
import { useMutation, useQuery, useQueryClient } from "@tanstack/react-query";
import { toast } from "sonner";
import { supabase } from "@/integrations/supabase/client";
import { useMyRoles } from "@/hooks/useAdmin";
import { Button } from "@/components/ui/button";
import { PageHeading, PanelCard } from "@/components/portal/ui";
import { useMarkNotificationRead, useNotifications } from "@/hooks/usePortal";

type Assignment = {
  id: string;
  kind: string;
  readiness: string;
  booking_id: string;
  transfer_id: string | null;
  bookings: { reference: string; start_date: string | null; end_date: string | null } | null;
  airport_transfers: {
    stage: string;
    pickup_location: string | null;
    flight_number: string | null;
  } | null;
};

export const Route = createFileRoute("/_authenticated/portal/assignments")({
  ssr: false,
  head: () => ({
    meta: [
      { title: "Assigned work | BKS" },
      {
        name: "description",
        content: "Driver and housekeeping assignments for the signed-in employee.",
      },
    ],
  }),
  component: AssignmentsPage,
});

function AssignmentsPage() {
  const { roles } = useMyRoles();
  const notices = useNotifications();
  const markRead = useMarkNotificationRead();
  const alerts = (notices.data ?? []).filter(
    (row) =>
      !row.is_read &&
      (row.category === "transfer" || row.category === "booking" || row.category === "cargo"),
  );
  const queryClient = useQueryClient();
  const isDriver = (roles ?? []).includes("driver");
  const isHousekeeping = (roles ?? []).includes("housekeeping");
  const work = useQuery({
    queryKey: ["portal", "assignments"],
    queryFn: async () => {
      const { data, error } = await supabase
        .from("work_assignments")
        .select("id, kind, readiness, booking_id, transfer_id")
        .order("created_at", { ascending: false });
      if (error) throw error;
      const rows = data ?? [];
      const bookingIds = [...new Set(rows.map((row) => row.booking_id))];
      const transferIds = [
        ...new Set(rows.map((row) => row.transfer_id).filter((id): id is string => !!id)),
      ];
      const [bookings, transfers] = await Promise.all([
        bookingIds.length
          ? supabase
              .from("bookings")
              .select("id, reference, start_date, end_date")
              .in("id", bookingIds)
          : Promise.resolve({ data: [] }),
        transferIds.length
          ? supabase
              .from("airport_transfers")
              .select("id, stage, pickup_location, flight_number")
              .in("id", transferIds)
          : Promise.resolve({ data: [] }),
      ]);
      const bookingMap = new Map((bookings.data ?? []).map((row) => [row.id, row]));
      const transferMap = new Map((transfers.data ?? []).map((row) => [row.id, row]));
      return rows.map((row) => ({
        ...row,
        bookings: bookingMap.get(row.booking_id) ?? null,
        airport_transfers: row.transfer_id ? (transferMap.get(row.transfer_id) ?? null) : null,
      })) as Assignment[];
    },
  });
  const updateStage = useMutation({
    mutationFn: async (input: { transferId: string; stage: string }) => {
      const { error } = await supabase
        .from("airport_transfers")
        .update({
          stage: input.stage as
            | "flight_scheduled"
            | "driver_assigned"
            | "driver_en_route"
            | "driver_waiting"
            | "picked_up"
            | "completed",
        })
        .eq("id", input.transferId);
      if (error) throw error;
    },
    onSuccess: () => {
      toast.success("Trip stage updated");
      void queryClient.invalidateQueries({ queryKey: ["portal", "assignments"] });
    },
    onError: (error: Error) => toast.error("Stage was not updated", { description: error.message }),
  });
  const updateReady = useMutation({
    mutationFn: async (input: { id: string; readiness: string }) => {
      const { error } = await supabase
        .from("work_assignments")
        .update({ readiness: input.readiness })
        .eq("id", input.id);
      if (error) throw error;
    },
    onSuccess: () => {
      toast.success("Stay readiness updated");
      void queryClient.invalidateQueries({ queryKey: ["portal", "assignments"] });
    },
    onError: (error: Error) =>
      toast.error("Readiness was not updated", { description: error.message }),
  });

  if (!isDriver && !isHousekeeping && roles) {
    return (
      <PageHeading
        title="No field assignment"
        description="This page lists trips and stays assigned to a driver or housekeeper. Customer bookings stay under My Bookings."
      />
    );
  }

  return (
    <div className="space-y-6">
      <PageHeading
        title="Your assigned work"
        description="You can see only the trips or stays assigned to this account."
      />
      <PanelCard>
        <h2 className="font-semibold">Assigned-work alerts</h2>
        {alerts.length === 0 ? (
          <p className="mt-2 text-sm text-muted-foreground">No new assignment alerts.</p>
        ) : (
          <ul className="mt-3 space-y-2">
            {alerts.map((row) => (
              <li key={row.id} className="rounded-md border border-border p-3">
                <p className="text-sm font-semibold">{row.title}</p>
                {row.description && (
                  <p className="text-xs text-muted-foreground">{row.description}</p>
                )}
                <Button
                  type="button"
                  size="sm"
                  variant="ghost"
                  className="mt-2 h-8 px-2"
                  onClick={() => markRead.mutate(row.id)}
                >
                  Mark as read
                </Button>
              </li>
            ))}
          </ul>
        )}
      </PanelCard>
      <PanelCard>
        {work.isLoading ? (
          <p className="text-sm text-muted-foreground">Loading assignments…</p>
        ) : work.isError ? (
          <p className="text-sm text-destructive">
            Assignments are not available until the database update is applied.
          </p>
        ) : (work.data ?? []).length === 0 ? (
          <p className="text-sm text-muted-foreground">Nothing is assigned to this account.</p>
        ) : (
          <ul className="space-y-4">
            {(work.data ?? []).map((item) => (
              <li key={item.id} className="rounded-md border border-border p-3">
                <p className="font-semibold">{item.bookings?.reference ?? "Booking"}</p>
                <p className="text-sm text-muted-foreground">
                  {item.kind === "driver"
                    ? `${item.airport_transfers?.flight_number ?? "Transfer"} · ${item.airport_transfers?.pickup_location ?? "Pickup not set"}`
                    : `Stay ${item.bookings?.start_date ?? ""} to ${item.bookings?.end_date ?? ""}`}
                </p>
                {item.kind === "driver" && item.transfer_id && (
                  <StageControl
                    stage={item.airport_transfers?.stage ?? "flight_scheduled"}
                    pending={updateStage.isPending}
                    onSave={(stage) => updateStage.mutate({ transferId: item.transfer_id!, stage })}
                  />
                )}
                {item.kind === "housekeeping" && (
                  <StageControl
                    stage={item.readiness}
                    options={["pending", "in_progress", "ready"]}
                    pending={updateReady.isPending}
                    onSave={(readiness) => updateReady.mutate({ id: item.id, readiness })}
                  />
                )}
              </li>
            ))}
          </ul>
        )}
      </PanelCard>
    </div>
  );
}

function StageControl({
  stage,
  options = [
    "flight_scheduled",
    "driver_assigned",
    "driver_en_route",
    "driver_waiting",
    "picked_up",
    "completed",
  ],
  pending,
  onSave,
}: {
  stage: string;
  options?: string[];
  pending: boolean;
  onSave: (value: string) => void;
}) {
  const [value, setValue] = useState(stage);
  return (
    <div className="mt-3 flex flex-col gap-2 sm:flex-row">
      <select
        className="h-11 w-full rounded-md border border-input bg-background px-3 text-sm"
        value={value}
        aria-label="Assignment status"
        onChange={(event) => setValue(event.target.value)}
      >
        {options.map((option) => (
          <option key={option} value={option}>
            {option.replaceAll("_", " ")}
          </option>
        ))}
      </select>
      <Button
        type="button"
        size="sm"
        variant="outline"
        disabled={pending || value === stage}
        onClick={() => onSave(value)}
      >
        Save
      </Button>
    </div>
  );
}
