import { useQuery } from "@tanstack/react-query";
import { AdminPageHeading, AdminPanel, AdminSkeleton } from "@/components/admin/AdminUI";
import { supabase } from "@/integrations/supabase/client";
import { lusakaStamp } from "@/lib/cargo-admin";

export function AuditLogPanel() {
  const logs = useQuery({
    queryKey: ["admin", "audit-logs"],
    queryFn: async () => {
      const result = await supabase
        .from("audit_logs")
        .select("id, actor_email, action, entity_type, entity_id, details, created_at")
        .order("created_at", { ascending: false })
        .limit(100);
      if (result.error) throw result.error;
      return result.data ?? [];
    },
  });

  if (logs.isLoading) return <AdminSkeleton />;

  return (
    <div className="space-y-7">
      <AdminPageHeading
        eyebrow="Administration"
        title="Audit Logs"
        description="Security-sensitive actions stay recorded after a customer account is deleted."
      />
      <AdminPanel>
        {logs.isError ? (
          <p className="text-sm text-muted-foreground">Audit records could not be loaded.</p>
        ) : (logs.data ?? []).length === 0 ? (
          <p className="text-sm text-muted-foreground">
            No audit records are visible for this role.
          </p>
        ) : (
          <ul className="space-y-3">
            {(logs.data ?? []).map((row) => (
              <li key={row.id} className="rounded-lg border p-3 text-sm">
                <p className="font-medium">{row.action}</p>
                <p className="text-muted-foreground">
                  {row.actor_email || "System"} · {row.entity_type || "record"}{" "}
                  {row.entity_id ? `· ${row.entity_id}` : ""} · {lusakaStamp(row.created_at)}
                </p>
              </li>
            ))}
          </ul>
        )}
      </AdminPanel>
    </div>
  );
}
