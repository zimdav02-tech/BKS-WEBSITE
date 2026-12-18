import { useEffect, useRef } from "react";
import { useMutation, useQuery, useQueryClient } from "@tanstack/react-query";
import { toast } from "sonner";
import { supabase } from "@/integrations/supabase/client";
import type { Database } from "@/integrations/supabase/types";
import {
  importantPriority,
  type NotificationCard,
  type NotificationFilter,
  PAGE_SIZE,
  safeSearch,
  categoryForFilter,
} from "@/lib/notifications-admin";

type Role = Database["public"]["Enums"]["app_role"];
type Department = Database["public"]["Enums"]["staff_department"];

export function useNotificationInbox(
  userId: string | undefined,
  filter: NotificationFilter,
  search: string,
  page: number,
) {
  const category = categoryForFilter(filter);
  const needle = safeSearch(search);
  return useQuery({
    queryKey: ["admin", "notifications", "inbox", userId, filter, needle, page],
    enabled: !!userId,
    queryFn: async () => {
      let query = supabase
        .from("notifications")
        .select("*", { count: "exact" })
        .eq("user_id", userId!)
        .order("created_at", { ascending: false });
      if (filter === "unread") query = query.eq("is_read", false);
      if (filter === "read") query = query.eq("is_read", true);
      if (category) query = query.eq("category", category);
      if (needle) {
        query = query.or(
          `title.ilike.%${needle}%,description.ilike.%${needle}%,reference.ilike.%${needle}%`,
        );
      }
      const from = page * PAGE_SIZE;
      const { data, error, count } = await query.range(from, from + PAGE_SIZE - 1);
      if (error) throw error;
      return { rows: (data ?? []) as NotificationCard[], total: count ?? 0 };
    },
  });
}

export function useUnreadNotifications(userId: string | undefined) {
  return useQuery({
    queryKey: ["admin", "notifications", "unread", userId],
    enabled: !!userId,
    queryFn: async () => {
      const { data, error, count } = await supabase
        .from("notifications")
        .select("id, title, description, category, priority, action_url, created_at, is_read", {
          count: "exact",
        })
        .eq("user_id", userId!)
        .eq("is_read", false)
        .order("created_at", { ascending: false })
        .limit(6);
      if (error) throw error;
      return { rows: data ?? [], total: count ?? 0 };
    },
  });
}

export function useNotificationPreferences(userId: string | undefined) {
  return useQuery({
    queryKey: ["admin", "notifications", "preferences", userId],
    enabled: !!userId,
    queryFn: async () => {
      const { data, error } = await supabase
        .from("notification_preferences")
        .select("category, enabled")
        .eq("user_id", userId!);
      if (error) throw error;
      return data ?? [];
    },
  });
}

export function useNotificationActions(userId: string | undefined) {
  const queryClient = useQueryClient();
  const refresh = () => {
    void queryClient.invalidateQueries({ queryKey: ["admin", "notifications"] });
    void queryClient.invalidateQueries({ queryKey: ["notifications", userId] });
  };
  const markRead = useMutation({
    mutationFn: async (id: string) => {
      const { error } = await supabase
        .from("notifications")
        .update({ is_read: true })
        .eq("id", id)
        .eq("user_id", userId!);
      if (error) throw error;
    },
    onSuccess: refresh,
    onError: (error: Error) =>
      toast.error("The notification was not updated", { description: error.message }),
  });
  const markAll = useMutation({
    mutationFn: async () => {
      const { error } = await supabase
        .from("notifications")
        .update({ is_read: true })
        .eq("user_id", userId!)
        .eq("is_read", false);
      if (error) throw error;
    },
    onSuccess: () => {
      toast.success("All notifications marked as read");
      refresh();
    },
    onError: (error: Error) =>
      toast.error("Notifications were not updated", { description: error.message }),
  });
  const dismiss = useMutation({
    mutationFn: async (id: string) => {
      const { error } = await supabase
        .from("notifications")
        .delete()
        .eq("id", id)
        .eq("user_id", userId!);
      if (error) throw error;
    },
    onSuccess: refresh,
    onError: (error: Error) =>
      toast.error("The notification was not dismissed", { description: error.message }),
  });
  const preference = useMutation({
    mutationFn: async (input: { category: string; enabled: boolean }) => {
      const { error } = await supabase.rpc("set_notification_preference", {
        _category: input.category,
        _enabled: input.enabled,
      });
      if (error) throw error;
    },
    onSuccess: refresh,
    onError: (error: Error) =>
      toast.error("Preference was not saved", { description: error.message }),
  });
  const publish = useMutation({
    mutationFn: async (input: {
      title: string;
      message: string;
      priority: string;
      department: Department | null;
      roles: Role[];
      allApproved: boolean;
      expiresAt: string | null;
    }) => {
      const { data, error } = await supabase.rpc("publish_announcement", {
        _title: input.title,
        _message: input.message,
        _priority: input.priority,
        _department: input.department ?? undefined,
        _roles: input.roles.length ? input.roles : undefined,
        _all_approved: input.allApproved,
        _expires_at: input.expiresAt ?? undefined,
      });
      if (error) throw error;
      return data;
    },
    onSuccess: () => {
      toast.success("Announcement sent");
      refresh();
    },
    onError: (error: Error) =>
      toast.error("Announcement was not sent", { description: error.message }),
  });
  const deactivate = useMutation({
    mutationFn: async (id: string) => {
      const { error } = await supabase.rpc("deactivate_announcement", { _id: id });
      if (error) throw error;
    },
    onSuccess: () => {
      toast.success("Announcement deactivated");
      refresh();
    },
    onError: (error: Error) =>
      toast.error("Announcement was not deactivated", { description: error.message }),
  });
  return { markRead, markAll, dismiss, preference, publish, deactivate };
}

/** One subscription for the signed-in admin. Toasts only new high-priority rows. */
export function useNotificationRealtime(userId: string | undefined) {
  const queryClient = useQueryClient();
  const seen = useRef(new Set<string>());
  useEffect(() => {
    if (!userId) return;
    const channel = supabase
      .channel(`admin-notifications-${userId}`)
      .on(
        "postgres_changes",
        { event: "*", schema: "public", table: "notifications", filter: `user_id=eq.${userId}` },
        (payload) => {
          void queryClient.invalidateQueries({ queryKey: ["admin", "notifications"] });
          if (payload.eventType !== "INSERT") return;
          const row = payload.new as {
            id?: string;
            title?: string;
            priority?: string;
            description?: string;
          };
          if (!row.id || seen.current.has(row.id)) return;
          seen.current.add(row.id);
          if (!importantPriority(row.priority ?? "normal")) return;
          toast(row.title ?? "New notification", { description: row.description ?? undefined });
        },
      )
      .subscribe();
    return () => {
      void supabase.removeChannel(channel);
    };
  }, [userId, queryClient]);
}
