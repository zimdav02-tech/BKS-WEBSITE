import { useQuery } from "@tanstack/react-query";
import { supabase } from "@/integrations/supabase/client";
import { asAuditPayload, AUDIT_PAGE_SIZE, type AuditQuery } from "@/lib/audit-admin";

function args(query: AuditQuery, limit: number, offset: number) {
  return {
    _from: query.from || undefined,
    _to: query.to || undefined,
    _actor: query.actor || undefined,
    _role: query.role || undefined,
    _department: query.department || undefined,
    _action: query.action || undefined,
    _module: query.module || undefined,
    _reference: query.reference || undefined,
    _outcome: query.outcome || undefined,
    _security: query.security,
    _search: query.search || undefined,
    _sort: query.sort,
    _limit: limit,
    _offset: offset,
  };
}

export function useAuditLog(query: AuditQuery) {
  return useQuery({
    queryKey: ["admin", "audit", query],
    queryFn: async () => {
      const { data, error } = await supabase.rpc(
        "search_audit_logs",
        args(query, AUDIT_PAGE_SIZE, query.page * AUDIT_PAGE_SIZE),
      );
      if (error) throw error;
      return asAuditPayload(data);
    },
  });
}

export async function exportAuditLog(query: AuditQuery, format: "pdf" | "xlsx" | "csv") {
  const { data, error } = await supabase.rpc("export_audit_logs", {
    _format: format,
    _from: query.from || undefined,
    _to: query.to || undefined,
    _actor: query.actor || undefined,
    _role: query.role || undefined,
    _department: query.department || undefined,
    _action: query.action || undefined,
    _module: query.module || undefined,
    _reference: query.reference || undefined,
    _outcome: query.outcome || undefined,
    _security: query.security,
    _search: query.search || undefined,
  });
  if (error) throw error;
  return asAuditPayload(data);
}
