import { useMutation, useQuery, useQueryClient } from "@tanstack/react-query";
import { supabase } from "@/integrations/supabase/client";
import type { AppRole } from "@/hooks/useAdmin";
import { canHandleSupport, canManageServiceRequests } from "@/lib/access";
import type { Database } from "@/integrations/supabase/types";

export type SupportTicket = Database["public"]["Tables"]["conversations"]["Row"] & {
  last_public_sender: string | null;
};
export type SupportMessage = Database["public"]["Tables"]["messages"]["Row"];
export type SupportRequest = Database["public"]["Tables"]["service_requests"]["Row"];
export type SupportPerson = {
  id: string;
  full_name: string | null;
  email: string;
  phone: string | null;
};

type StaffMember = SupportPerson & {
  department: string | null;
  employment_status: string | null;
};

function failure(error: { message: string } | null, fallback: string) {
  if (error) throw new Error(error.message);
}

function nullableArg<T>(value: T | null): T {
  // Postgres accepts NULL here; generated Supabase arguments do not express that nullability.
  return value as T;
}

export function useSupportCenter(roles: AppRole[] | null) {
  return useQuery({
    queryKey: ["admin", "support-center"],
    enabled: roles !== null,
    queryFn: async () => {
      const { data: auth } = await supabase.auth.getUser();
      const [tickets, messages, profiles, employees, requests, customers, history] =
        await Promise.all([
          supabase
            .from("conversations")
            .select(
              "id, reference, user_id, subject, category, priority, support_status, department, assigned_to, due_at, resolution_note, booking_id, cargo_order_id, created_at, updated_at, last_message_at, client_request_id",
            )
            .order("updated_at", { ascending: false }),
          supabase
            .from("messages")
            .select(
              "id, conversation_id, sender_id, body, is_internal, attachment_name, attachment_path, read_at, created_at",
            )
            .order("created_at", { ascending: true }),
          supabase.from("profiles").select("id, full_name, email, phone"),
          supabase.from("employee_profiles").select("user_id, department, employment_status"),
          supabase
            .from("service_requests")
            .select(
              "id, reference, user_id, type, subject, message, status, assigned_to, staff_notes, contact_name, contact_email, contact_phone, created_at, updated_at",
            )
            .order("created_at", { ascending: false }),
          supabase.rpc("list_customer_directory"),
          supabase
            .from("audit_logs")
            .select("id, action, actor_email, created_at, entity_id")
            .eq("entity_type", "conversations")
            .order("created_at", { ascending: false })
            .limit(100),
        ]);
      failure(tickets.error, "Support tickets could not be loaded");
      failure(messages.error, "Support messages could not be loaded");
      failure(profiles.error, "People could not be loaded");
      failure(employees.error, "Employees could not be loaded");
      failure(requests.error, "Service requests could not be loaded");

      const people = new Map((profiles.data ?? []).map((person) => [person.id, person]));
      const lastSender = new Map<string, string | null>();
      for (const message of messages.data ?? []) {
        if (!message.is_internal) lastSender.set(message.conversation_id, message.sender_id);
      }
      const staff: StaffMember[] = (employees.data ?? [])
        .filter((row) => row.employment_status === "approved")
        .map((row) => ({
          id: row.user_id,
          department: row.department,
          employment_status: row.employment_status,
          full_name: people.get(row.user_id)?.full_name ?? null,
          email: people.get(row.user_id)?.email ?? "",
          phone: people.get(row.user_id)?.phone ?? null,
        }));
      return {
        me: auth.user?.id ?? null,
        tickets: (tickets.data ?? []).map((ticket) => ({
          ...ticket,
          last_public_sender: lastSender.get(ticket.id) ?? null,
        })) as SupportTicket[],
        messages: (messages.data ?? []) as SupportMessage[],
        requests: (requests.data ?? []) as SupportRequest[],
        people,
        staff,
        customers: customers.error ? [] : ((customers.data ?? []) as SupportPerson[]),
        history: history.error ? [] : (history.data ?? []),
      };
    },
  });
}

export function useSupportActions(roles: AppRole[] | null) {
  const queryClient = useQueryClient();
  const refresh = () => queryClient.invalidateQueries({ queryKey: ["admin", "support-center"] });
  const handle = canHandleSupport(roles);
  const manageRequests = canManageServiceRequests(roles);

  const createTicket = useMutation({
    mutationFn: async (input: {
      customerId: string;
      subject: string;
      category: string;
      priority: string;
      department: string | null;
      body: string;
      requestId: string;
    }) => {
      if (!handle) throw new Error("You cannot create a support ticket.");
      const { error } = await supabase.rpc("create_support_ticket", {
        _customer_id: input.customerId,
        _subject: input.subject,
        _category: input.category,
        _priority: input.priority,
        _department: nullableArg(input.department as Database["public"]["Enums"]["staff_department"] | null),
        _body: input.body,
        _booking_id: nullableArg<string>(null),
        _cargo_order_id: nullableArg<string>(null),
        _request_id: input.requestId,
      });
      failure(error, "The ticket could not be created");
    },
    onSuccess: refresh,
  });

  const updateTicket = useMutation({
    mutationFn: async (input: {
      id: string;
      status: string;
      priority: string;
      category: string;
      department: string | null;
      assignee: string | null;
      resolution: string;
      dueAt: string | null;
    }) => {
      if (!handle) throw new Error("You cannot change this support ticket.");
      const { error } = await supabase.rpc("update_support_ticket", {
        _conversation_id: input.id,
        _status: input.status,
        _priority: input.priority,
        _category: input.category,
        _department: nullableArg(input.department as Database["public"]["Enums"]["staff_department"] | null),
        _assignee: nullableArg(input.assignee),
        _resolution: input.resolution,
        _due_at: nullableArg(input.dueAt),
      });
      failure(error, "The ticket could not be updated");
    },
    onSuccess: refresh,
  });

  const sendMessage = useMutation({
    mutationFn: async (input: { conversationId: string; body: string; internal: boolean }) => {
      if (!handle) throw new Error("You cannot reply to this ticket.");
      const { data: auth } = await supabase.auth.getUser();
      if (!auth.user) throw new Error("Sign in before sending a message.");
      const { error } = await supabase.from("messages").insert({
        conversation_id: input.conversationId,
        sender_id: auth.user.id,
        body: input.body.trim(),
        is_internal: input.internal,
      });
      failure(error, "The message could not be sent");
      if (!input.internal) {
        await supabase
          .from("conversations")
          .update({ last_message_at: new Date().toISOString() })
          .eq("id", input.conversationId);
      }
    },
    onSuccess: refresh,
  });

  const markRead = useMutation({
    mutationFn: async (conversationId: string) => {
      const { data: auth } = await supabase.auth.getUser();
      if (!auth.user) return;
      const { error } = await supabase
        .from("messages")
        .update({ read_at: new Date().toISOString() })
        .eq("conversation_id", conversationId)
        .is("read_at", null)
        .neq("sender_id", auth.user.id);
      failure(error, "Messages could not be marked as read");
    },
    onSuccess: refresh,
  });

  const updateRequest = useMutation({
    mutationFn: async (input: {
      id: string;
      status: SupportRequest["status"];
      assignee: string | null;
      notes: string;
    }) => {
      if (!manageRequests) throw new Error("You cannot change this service request.");
      const { error } = await supabase
        .from("service_requests")
        .update({
          status: input.status,
          assigned_to: input.assignee,
          staff_notes: input.notes.trim() || null,
        })
        .eq("id", input.id);
      failure(error, "The service request could not be updated");
    },
    onSuccess: refresh,
  });

  return { createTicket, updateTicket, sendMessage, markRead, updateRequest };
}
