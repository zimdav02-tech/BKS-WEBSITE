import { useQuery } from "@tanstack/react-query";
import { supabase } from "@/integrations/supabase/client";
import type { ReportPayload, ReportSectionId } from "@/lib/reports-admin";

export type ReportQuery = {
  from: string;
  to: string;
  department: string;
  category: string;
  status: string;
};

function blank(value: string) {
  return value && value !== "all" ? value : undefined;
}

export function useAdminReport(query: ReportQuery) {
  return useQuery({
    queryKey: ["admin", "reports", query],
    queryFn: async () => {
      const { data, error } = await supabase.rpc("admin_report", {
        _from: query.from,
        _to: query.to,
        _department: blank(query.department),
        _category: blank(query.category),
        _status: blank(query.status),
        _section: undefined,
        _row_limit: 80,
      });
      if (error) throw error;
      return data as ReportPayload;
    },
  });
}

export async function exportAdminReport(
  query: ReportQuery,
  section: ReportSectionId,
  format: "pdf" | "xlsx" | "csv",
) {
  const { data, error } = await supabase.rpc("admin_report", {
    _from: query.from,
    _to: query.to,
    _department: blank(query.department),
    _category: blank(query.category),
    _status: blank(query.status),
    _section: section,
    _row_limit: 2000,
  });
  if (error) throw error;
  const { error: auditError } = await supabase.rpc("record_report_export", {
    _section: section,
    _format: format,
    _from: query.from,
    _to: query.to,
    _department: blank(query.department),
    _category: blank(query.category),
    _status: blank(query.status),
  });
  if (auditError) throw auditError;
  return data as ReportPayload;
}
