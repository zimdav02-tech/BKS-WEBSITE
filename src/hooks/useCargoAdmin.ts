import { useMutation, useQuery, useQueryClient } from "@tanstack/react-query";
import { supabase } from "@/integrations/supabase/client";
import type { Tables } from "@/integrations/supabase/types";
import { canSeeCargoPayments } from "@/lib/access";
import type { AppRole } from "@/hooks/useAdmin";

export type CargoOrder = Tables<"cargo_orders">;
export type CargoShipment = Tables<"cargo_shipments">;
type ProfileBits = Pick<Tables<"profiles">, "id" | "full_name" | "email" | "phone">;

export type CargoRecord = {
  order: CargoOrder;
  shipment: CargoShipment | null;
  customer: ProfileBits | null;
  creator: ProfileBits | null;
  driver: ProfileBits | null;
  vehicle: { id: string; name: string; registration: string | null } | null;
  paymentStatus: string | null;
  verifiedAmount: number;
};

function missing(error: { message: string } | null, token: string) {
  return !!error && new RegExp(token, "i").test(error.message);
}

export function useCargoAdmin(roles: readonly AppRole[] | null) {
  return useQuery({
    queryKey: ["admin", "cargo", roles?.join("|") ?? ""],
    enabled: roles !== null,
    queryFn: async () => {
      const orderResult = await supabase
        .from("cargo_orders")
        .select("*")
        .order("created_at", { ascending: false });
      if (orderResult.error) throw orderResult.error;
      const orders = (orderResult.data ?? []) as CargoOrder[];
      const orderIds = orders.map((row) => row.id);
      const shipmentResult = orderIds.length
        ? await supabase.from("cargo_shipments").select("*").in("cargo_order_id", orderIds)
        : { data: [], error: null };
      if (shipmentResult.error && !missing(shipmentResult.error, "cargo_shipments"))
        throw shipmentResult.error;
      const shipments = (
        shipmentResult.error ? [] : (shipmentResult.data ?? [])
      ) as CargoShipment[];

      const userIds = [
        ...new Set(
          orders.flatMap((row) => [row.user_id, row.created_by].filter(Boolean) as string[]),
        ),
      ];
      const driverIds = shipments.map((row) => row.driver_id).filter(Boolean) as string[];
      const vehicleIds = shipments.map((row) => row.vehicle_id).filter(Boolean) as string[];
      const [profiles, vehicles, requests, services, driverRoles, fleet] = await Promise.all([
        userIds.length || driverIds.length
          ? supabase
              .from("profiles")
              .select("id, full_name, email, phone")
              .in("id", [...new Set([...userIds, ...driverIds])])
          : Promise.resolve({ data: [], error: null }),
        vehicleIds.length
          ? supabase
              .from("staff_vehicle_catalogue")
              .select("id, name, registration")
              .in("id", vehicleIds)
          : Promise.resolve({ data: [], error: null }),
        supabase
          .from("service_requests")
          .select("id, reference, subject, user_id, contact_name, budget, status")
          .eq("type", "cargo")
          .order("created_at", { ascending: false })
          .limit(40),
        supabase
          .from("booking_services")
          .select("id, booking_id, amount, kind, label")
          .in("kind", ["cargo", "logistics"])
          .limit(40),
        supabase.from("user_roles").select("user_id").eq("role", "driver"),
        supabase
          .from("staff_vehicle_catalogue")
          .select("id, name, registration, is_active")
          .eq("is_active", true)
          .order("name"),
      ]);
      if (profiles.error) throw profiles.error;
      if (vehicles.error) throw vehicles.error;
      if (fleet.error) throw fleet.error;

      const roleDriverIds = [...new Set((driverRoles.data ?? []).map((row) => row.user_id))];
      const employment = roleDriverIds.length
        ? await supabase
            .from("employee_profiles")
            .select("user_id, employment_status")
            .in("user_id", roleDriverIds)
        : { data: [], error: null };
      const blocked = new Set(
        employment.error
          ? []
          : (employment.data ?? [])
              .filter(
                (row) =>
                  row.employment_status === "pending" ||
                  row.employment_status === "rejected" ||
                  row.employment_status === "suspended",
              )
              .map((row) => row.user_id),
      );
      const activeDriverIds = roleDriverIds.filter((id) => !blocked.has(id));
      const driverProfiles = activeDriverIds.length
        ? await supabase
            .from("profiles")
            .select("id, full_name, email, phone")
            .in("id", activeDriverIds)
        : { data: [], error: null };

      const bookingIds = [
        ...new Set(orders.map((row) => row.booking_id).filter(Boolean) as string[]),
      ];
      let payments: {
        booking_id: string | null;
        amount: number;
        currency: string | null;
        status: string;
        reference: string | null;
        created_at: string;
      }[] = [];
      if (canSeeCargoPayments(roles) && bookingIds.length) {
        const paymentResult = await supabase
          .from("payments")
          .select("booking_id, amount, currency, status, reference, created_at")
          .in("booking_id", bookingIds)
          .order("created_at", { ascending: false });
        if (paymentResult.error) {
          if (!missing(paymentResult.error, "permission|row-level|42501"))
            throw paymentResult.error;
        } else {
          payments = paymentResult.data ?? [];
        }
      }

      const profileMap = new Map((profiles.data ?? []).map((row) => [row.id, row]));
      const vehicleMap = new Map((vehicles.data ?? []).flatMap((row) => row.id && row.name ? [[row.id, { ...row, id: row.id, name: row.name }] as const] : []));
      const shipmentMap = new Map(shipments.map((row) => [row.cargo_order_id, row]));
      const paymentByBooking = new Map<string, typeof payments>();
      for (const payment of payments) {
        if (!payment.booking_id) continue;
        paymentByBooking.set(payment.booking_id, [
          ...(paymentByBooking.get(payment.booking_id) ?? []),
          payment,
        ]);
      }

      const records: CargoRecord[] = orders.map((order) => {
        const shipment = shipmentMap.get(order.id) ?? null;
        const related = order.booking_id ? (paymentByBooking.get(order.booking_id) ?? []) : [];
        const approved = related.filter((payment) => payment.status === "approved");
        return {
          order,
          shipment,
          customer: order.user_id ? (profileMap.get(order.user_id) ?? null) : null,
          creator: order.created_by ? (profileMap.get(order.created_by) ?? null) : null,
          driver: shipment?.driver_id ? (profileMap.get(shipment.driver_id) ?? null) : null,
          vehicle: shipment?.vehicle_id ? (vehicleMap.get(shipment.vehicle_id) ?? null) : null,
          paymentStatus: related[0]?.status ?? null,
          verifiedAmount: approved.reduce((sum, payment) => sum + Number(payment.amount ?? 0), 0),
        };
      });

      return {
        records,
        payments,
        requests: requests.error ? [] : (requests.data ?? []),
        services: services.error ? [] : (services.data ?? []),
        drivers: driverProfiles.error ? [] : (driverProfiles.data ?? []),
        vehicles: (fleet.data ?? []).flatMap((row) => row.id && row.name ? [{ ...row, id: row.id, name: row.name }] : []),
      };
    },
  });
}

export function useCargoHistory(orderId: string | null, shipmentId: string | null) {
  return useQuery({
    queryKey: ["admin", "cargo-history", orderId, shipmentId],
    enabled: Boolean(orderId),
    queryFn: async () => {
      const [events, audit] = await Promise.all([
        shipmentId
          ? supabase
              .from("cargo_tracking_events")
              .select("id, status, note, actor_id, created_at")
              .eq("shipment_id", shipmentId)
              .order("created_at", { ascending: false })
          : Promise.resolve({ data: [], error: null }),
        supabase
          .from("audit_logs")
          .select("id, action, actor_email, created_at, entity_type, entity_id")
          .in("entity_type", ["cargo_orders", "cargo_shipments"])
          .in("entity_id", [orderId, shipmentId].filter(Boolean) as string[])
          .order("created_at", { ascending: false })
          .limit(30),
      ]);
      return {
        events: events.error ? [] : (events.data ?? []),
        audit: audit.error ? [] : (audit.data ?? []),
      };
    },
  });
}

export async function searchCargoCustomers(term: string) {
  const query = term.trim().replace(/[,()]/g, "");
  if (query.length < 2) return [];
  const result = await supabase
    .from("profiles")
    .select("id, full_name, email, phone")
    .or(`full_name.ilike.%${query}%,email.ilike.%${query}%,phone.ilike.%${query}%`)
    .limit(8);
  if (result.error) throw result.error;
  return result.data ?? [];
}

function invalidate(queryClient: ReturnType<typeof useQueryClient>) {
  return Promise.all([
    queryClient.invalidateQueries({ queryKey: ["admin", "cargo"] }),
    queryClient.invalidateQueries({ queryKey: ["admin", "cargo-history"] }),
  ]);
}

export type CargoDraft = {
  customerId: string;
  description: string;
  category: string;
  packages: number;
  weight: number | null;
  lengthCm: number | null;
  widthCm: number | null;
  heightCm: number | null;
  collectionAddress: string;
  deliveryAddress: string;
  collectionContact: string;
  collectionPhone: string;
  deliveryContact: string;
  deliveryPhone: string;
  collectionAt: string;
  deliveryDue: string;
  handling: string;
  estimatedAmount: number | null;
  serviceRequestId: string | null;
  bookingId: string | null;
  requestId: string;
};

function nullableArg<T>(value: T | null): T {
  // Postgres accepts NULL here; generated Supabase arguments do not express that nullability.
  return value as T;
}

export function useCargoActions() {
  const queryClient = useQueryClient();
  return {
    create: useMutation({
      mutationFn: async (draft: CargoDraft) => {
        const { error } = await supabase.rpc("create_cargo_order", {
          _customer_id: draft.customerId,
          _description: draft.description,
          _category: draft.category,
          _packages: draft.packages,
          _weight: nullableArg(draft.weight),
          _length_cm: nullableArg(draft.lengthCm),
          _width_cm: nullableArg(draft.widthCm),
          _height_cm: nullableArg(draft.heightCm),
          _collection_address: draft.collectionAddress,
          _delivery_address: draft.deliveryAddress,
          _collection_contact: draft.collectionContact,
          _collection_phone: draft.collectionPhone,
          _delivery_contact: draft.deliveryContact,
          _delivery_phone: draft.deliveryPhone,
          _collection_at: nullableArg(draft.collectionAt || null),
          _delivery_due: nullableArg(draft.deliveryDue || null),
          _handling: draft.handling,
          _estimated_amount: nullableArg(draft.estimatedAmount),
          _service_request_id: nullableArg(draft.serviceRequestId),
          _booking_id: nullableArg(draft.bookingId),
          _request_id: draft.requestId,
        });
        if (error) throw error;
      },
      onSuccess: () => void invalidate(queryClient),
    }),
    update: useMutation({
      mutationFn: async (draft: CargoDraft & { orderId: string }) => {
        const { error } = await supabase.rpc("update_cargo_order", {
          _order_id: draft.orderId,
          _description: draft.description,
          _category: draft.category,
          _packages: draft.packages,
          _weight: nullableArg(draft.weight),
          _length_cm: nullableArg(draft.lengthCm),
          _width_cm: nullableArg(draft.widthCm),
          _height_cm: nullableArg(draft.heightCm),
          _collection_address: draft.collectionAddress,
          _delivery_address: draft.deliveryAddress,
          _collection_contact: draft.collectionContact,
          _collection_phone: draft.collectionPhone,
          _delivery_contact: draft.deliveryContact,
          _delivery_phone: draft.deliveryPhone,
          _collection_at: nullableArg(draft.collectionAt || null),
          _delivery_due: nullableArg(draft.deliveryDue || null),
          _handling: draft.handling,
          _estimated_amount: nullableArg(draft.estimatedAmount),
        });
        if (error) throw error;
      },
      onSuccess: () => void invalidate(queryClient),
    }),
    orderStatus: useMutation({
      mutationFn: async (args: { id: string; status: string }) => {
        const { error } = await supabase.rpc("set_cargo_order_status", {
          _order_id: args.id,
          _status: args.status,
        });
        if (error) throw error;
      },
      onSuccess: () => void invalidate(queryClient),
    }),
    ship: useMutation({
      mutationFn: async (orderId: string) => {
        const { error } = await supabase.rpc("create_cargo_shipment", { _order_id: orderId });
        if (error) throw error;
      },
      onSuccess: () => void invalidate(queryClient),
    }),
    shipmentStatus: useMutation({
      mutationFn: async (args: { id: string; status: string; failureReason: string }) => {
        const { error } = await supabase.rpc("set_cargo_shipment_status", {
          _shipment_id: args.id,
          _status: args.status,
          _failure_reason: args.failureReason,
        });
        if (error) throw error;
      },
      onSuccess: () => void invalidate(queryClient),
    }),
    assign: useMutation({
      mutationFn: async (args: {
        id: string;
        driverId: string | null;
        vehicleId: string | null;
      }) => {
        const { error } = await supabase.rpc("assign_cargo_shipment", {
          _shipment_id: args.id,
          _driver_id: nullableArg(args.driverId),
          _vehicle_id: nullableArg(args.vehicleId),
        });
        if (error) throw error;
      },
      onSuccess: () => void invalidate(queryClient),
    }),
    movement: useMutation({
      mutationFn: async (args: {
        id: string;
        collectedAt: string;
        deliveredAt: string;
        notes: string;
        failureReason: string;
      }) => {
        const { error } = await supabase.rpc("update_cargo_movement", {
          _shipment_id: args.id,
          _collected_at: nullableArg(args.collectedAt || null),
          _delivered_at: nullableArg(args.deliveredAt || null),
          _delivery_notes: args.notes,
          _failure_reason: args.failureReason,
        });
        if (error) throw error;
      },
      onSuccess: () => void invalidate(queryClient),
    }),
    remove: useMutation({
      mutationFn: async (id: string) => {
        const { error } = await supabase.from("cargo_orders").delete().eq("id", id);
        if (error) throw error;
      },
      onSuccess: () => void invalidate(queryClient),
    }),
  };
}
