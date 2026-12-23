import { useEffect, useId, useState } from "react";
import { useQueryClient } from "@tanstack/react-query";
import { supabase } from "@/integrations/supabase/client";

export type RealtimeLinkStatus = "connecting" | "live" | "offline";

/**
 * Subscribes once to a set of tables and invalidates cached queries whenever
 * any row changes, so dashboards stay live without a refresh.
 * The channel is created on mount and removed on unmount (no duplicates).
 */
export function useRealtimeInvalidate(
  channelName: string,
  tables: readonly string[],
  filter?: string,
): RealtimeLinkStatus {
  const queryClient = useQueryClient();
  const key = tables.join(",");
  const instanceId = useId();
  const [status, setStatus] = useState<RealtimeLinkStatus>("connecting");

  useEffect(() => {
    // Supabase reuses a channel with the same name. A second subscriber would
    // then add callbacks after subscribe and crash the page.
    const channel = supabase.channel(`${channelName}:${instanceId}`);
    for (const table of key.split(",").filter(Boolean)) {
      channel.on(
        "postgres_changes",
        { event: "*", schema: "public", table, ...(filter ? { filter } : {}) } as never,
        () => {
          void queryClient.invalidateQueries();
        },
      );
    }
    channel.subscribe((state) => {
      if (state === "SUBSCRIBED") setStatus("live");
      else if (state === "CHANNEL_ERROR" || state === "TIMED_OUT" || state === "CLOSED") {
        setStatus("offline");
      } else {
        setStatus("connecting");
      }
    });
    return () => {
      setStatus("connecting");
      void supabase.removeChannel(channel);
    };
  }, [channelName, key, filter, queryClient, instanceId]);

  return status;
}
