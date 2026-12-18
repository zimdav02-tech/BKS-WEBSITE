import { supabase } from "@/integrations/supabase/client";

/**
 * Records an administrative action in the immutable audit log.
 * Always called with the acting user's id; the timestamp is set by the database.
 */
export async function logAudit(params: {
  action: string;
  entityType?: string;
  entityId?: string;
  details?: Record<string, unknown>;
}): Promise<void> {
  const { data } = await supabase.auth.getUser();
  if (!data.user) return;
  await supabase.rpc("record_staff_action", {
    _action: params.action,
    _entity_type: params.entityType ?? "",
    _entity_id: params.entityId ?? "",
    _details: (params.details ?? {}) as never,
  });
}
