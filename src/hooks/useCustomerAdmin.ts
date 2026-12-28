import { useMutation, useQuery, useQueryClient } from "@tanstack/react-query";
import { supabase } from "@/integrations/supabase/client";
import type { AppRole } from "@/hooks/useAdmin";
import { canSeeCustomerPayments, canSeeCustomerSupport } from "@/lib/access";
import type { CustomerRow } from "@/lib/customer-admin";

export function useCustomerDirectory(roles: readonly AppRole[] | null) {
  return useQuery({
    queryKey: ["admin", "customers", roles?.join("|") ?? ""],
    enabled: roles !== null,
    queryFn: async () => {
      const result = await supabase.rpc("list_customer_directory");
      if (result.error) throw result.error;
      return (result.data ?? []) as CustomerRow[];
    },
  });
}

export function useCustomerDetail(customerId: string | null, roles: readonly AppRole[] | null) {
  const seePayments = canSeeCustomerPayments(roles);
  const seeSupport = canSeeCustomerSupport(roles);
  return useQuery({
    queryKey: ["admin", "customer", customerId, seePayments, seeSupport],
    enabled: Boolean(customerId),
    queryFn: async () => {
      const id = customerId as string;
      const [bookings, transfers, cargo, requests, conversations, payments, audit] =
        await Promise.all([
          supabase
            .from("bookings")
            .select(
              "id, reference, title, status, start_date, end_date, total_amount, currency, created_at",
            )
            .eq("user_id", id)
            .order("created_at", { ascending: false }),
          supabase
            .from("airport_transfers")
            .select(
              "id, booking_id, pickup_location, airport, arrival_at, ops_status, stage, driver_name, vehicle_id",
            )
            .eq("user_id", id)
            .order("created_at", { ascending: false }),
          supabase
            .from("cargo_orders")
            .select(
              "id, reference, description, status, collection_address, delivery_address, created_at",
            )
            .eq("user_id", id)
            .order("created_at", { ascending: false }),
          supabase
            .from("service_requests")
            .select("id, reference, subject, type, status, created_at")
            .eq("user_id", id)
            .order("created_at", { ascending: false }),
          seeSupport
            ? supabase
                .from("conversations")
                .select("id, subject, last_message_at, created_at")
                .eq("user_id", id)
                .order("last_message_at", { ascending: false })
            : Promise.resolve({ data: [], error: null }),
          seePayments
            ? supabase
                .from("payments")
                .select("id, reference, amount, currency, status, created_at, booking_id")
                .eq("user_id", id)
                .order("created_at", { ascending: false })
            : Promise.resolve({ data: [], error: null }),
          supabase
            .from("audit_logs")
            .select("id, action, actor_email, created_at, details")
            .eq("entity_type", "profiles")
            .eq("entity_id", id)
            .order("created_at", { ascending: false })
            .limit(40),
        ]);
      if (bookings.error) throw bookings.error;
      const bookingIds = (bookings.data ?? []).map((row) => row.id);
      const services = bookingIds.length
        ? await supabase
            .from("booking_services")
            .select("id, booking_id, kind, label, amount")
            .in("booking_id", bookingIds)
        : { data: [], error: null };
      const orderIds = (cargo.data ?? []).map((row) => row.id);
      const shipments = orderIds.length
        ? await supabase
            .from("cargo_shipments")
            .select("id, cargo_order_id, reference, status")
            .in("cargo_order_id", orderIds)
        : { data: [], error: null };
      const vehicleIds = [
        ...new Set((transfers.data ?? []).map((row) => row.vehicle_id).filter(Boolean)),
      ] as string[];
      const vehicles = vehicleIds.length
        ? await supabase
            .from("staff_vehicle_catalogue")
            .select("id, name, registration")
            .in("id", vehicleIds)
        : { data: [], error: null };
      return {
        bookings: bookings.data ?? [],
        services: services.error ? [] : (services.data ?? []),
        transfers: transfers.error ? [] : (transfers.data ?? []),
        vehicles: vehicles.error ? [] : (vehicles.data ?? []),
        cargo: cargo.error ? [] : (cargo.data ?? []),
        shipments: shipments.error ? [] : (shipments.data ?? []),
        requests: requests.error ? [] : (requests.data ?? []),
        conversations: conversations.error ? [] : (conversations.data ?? []),
        payments: payments.error ? [] : (payments.data ?? []),
        audit: audit.error ? [] : (audit.data ?? []),
      };
    },
  });
}

function refresh(queryClient: ReturnType<typeof useQueryClient>) {
  return Promise.all([
    queryClient.invalidateQueries({ queryKey: ["admin", "customers"] }),
    queryClient.invalidateQueries({ queryKey: ["admin", "customer"] }),
  ]);
}

export function useCustomerActions() {
  const queryClient = useQueryClient();
  return {
    update: useMutation({
      mutationFn: async (args: { id: string; name: string; phone: string }) => {
        const { error } = await supabase.rpc("update_customer_profile", {
          _customer_id: args.id,
          _full_name: args.name,
          _phone: args.phone,
        });
        if (error) throw error;
      },
      onSuccess: () => void refresh(queryClient),
    }),
    status: useMutation({
      mutationFn: async (args: { id: string; status: "active" | "suspended"; reason: string }) => {
        const { error } = await supabase.rpc("set_customer_account_status", {
          _customer_id: args.id,
          _status: args.status,
          _reason: args.reason,
        });
        if (error) throw error;
      },
      onSuccess: () => void refresh(queryClient),
    }),
    close: useMutation({
      mutationFn: async (args: { id: string; reason: string }) => {
        const { error } = await supabase.rpc("anonymise_customer_account", {
          _customer_id: args.id,
          _reason: args.reason,
        });
        if (error) throw error;
      },
      onSuccess: () => void refresh(queryClient),
    }),
  };
}
