import { useState } from "react";
import { useMutation, useQuery, useQueryClient } from "@tanstack/react-query";
import { toast } from "sonner";
import { AdminPageHeading, AdminPanel, AdminSkeleton } from "@/components/admin/AdminUI";
import { Button } from "@/components/ui/button";
import { supabase } from "@/integrations/supabase/client";
import { lusakaStamp } from "@/lib/cargo-admin";

type SecurityEvent = {
  id: string;
  event_type: string;
  email: string | null;
  account_id: string | null;
  ip_address: string | null;
  reason: string;
  status: string;
  created_at: string;
};

export function SecurityMonitoring() {
  const queryClient = useQueryClient();
  const [status, setStatus] = useState("all");
  const events = useQuery({
    queryKey: ["admin", "security-events"],
    queryFn: async () => {
      const result = await supabase.rpc("list_security_events" as never);
      if (result.error) throw result.error;
      return (result.data ?? []) as SecurityEvent[];
    },
  });
  const review = useMutation({
    mutationFn: async (args: { id: string; status: string }) => {
      const result = await supabase.rpc(
        "review_security_event" as never,
        {
          _event_id: args.id,
          _status: args.status,
        } as never,
      );
      if (result.error) throw result.error;
    },
    onSuccess: () => void queryClient.invalidateQueries({ queryKey: ["admin", "security-events"] }),
  });

  if (events.isLoading) return <AdminSkeleton />;
  if (events.isError) {
    return (
      <AdminPanel>
        <p className="text-sm text-muted-foreground">
          {events.error instanceof Error
            ? events.error.message
            : "Security events could not be loaded."}
        </p>
      </AdminPanel>
    );
  }

  const rows = (events.data ?? []).filter((row) => status === "all" || row.status === status);

  return (
    <div className="space-y-7">
      <AdminPageHeading
        eyebrow="Administration"
        title="Security Monitoring"
        description="Review flagged registrations, sign-in attempts and other authentication activity. Shared networks are flagged for review and are not deleted automatically."
      />
      <div className="flex flex-wrap gap-2">
        {["all", "open", "reviewing", "closed"].map((value) => (
          <Button
            key={value}
            size="sm"
            variant={status === value ? "gold" : "outline"}
            onClick={() => setStatus(value)}
          >
            {value}
          </Button>
        ))}
      </div>
      <AdminPanel>
        {rows.length === 0 ? (
          <p className="text-sm text-muted-foreground">No security events match this filter.</p>
        ) : (
          <ul className="space-y-3">
            {rows.map((row) => (
              <li key={row.id} className="rounded-lg border p-3">
                <div className="flex flex-wrap items-start justify-between gap-2">
                  <p className="font-medium">{row.event_type.replaceAll("_", " ")}</p>
                  <p className="text-xs uppercase tracking-wide text-muted-foreground">
                    {row.status}
                  </p>
                </div>
                <p className="mt-1 text-sm text-muted-foreground">{row.reason}</p>
                <p className="mt-1 text-sm">
                  {row.email || "No email"} · {row.ip_address || "IP hidden"} ·{" "}
                  {lusakaStamp(row.created_at)}
                </p>
                <div className="mt-3 flex flex-wrap gap-2">
                  <Button
                    size="sm"
                    variant="outline"
                    disabled={review.isPending}
                    onClick={() =>
                      review.mutate(
                        { id: row.id, status: "reviewing" },
                        { onError: (error) => toast.error(error.message) },
                      )
                    }
                  >
                    Mark reviewing
                  </Button>
                  <Button
                    size="sm"
                    variant="gold"
                    disabled={review.isPending}
                    onClick={() =>
                      review.mutate(
                        { id: row.id, status: "closed" },
                        { onError: (error) => toast.error(error.message) },
                      )
                    }
                  >
                    Close
                  </Button>
                </div>
              </li>
            ))}
          </ul>
        )}
      </AdminPanel>
    </div>
  );
}
