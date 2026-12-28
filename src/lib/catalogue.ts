import { supabase } from "@/integrations/supabase/client";

function viewMissing(error: { code?: string; message?: string } | null): boolean {
  const text = `${error?.code ?? ""} ${error?.message ?? ""}`;
  return /PGRST205|schema cache|Could not find the table/i.test(text);
}

/** Read a catalogue view, and use the original table only when that view is not installed yet. */
export async function readCatalogue<T>(view: string, table: string, columns = "*"): Promise<T[]> {
  const primary = await supabase
    .from(view as never)
    .select(columns)
    .order("name");
  if (!primary.error) return (primary.data ?? []) as T[];
  if (!viewMissing(primary.error)) throw primary.error;
  const fallback = await supabase
    .from(table as never)
    .select(columns)
    .order("name");
  if (fallback.error) throw fallback.error;
  return (fallback.data ?? []) as T[];
}
