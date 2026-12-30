import { useMutation, useQuery, useQueryClient } from "@tanstack/react-query";
import { supabase } from "@/integrations/supabase/client";
import type { Tables } from "@/integrations/supabase/types";
import { canSeeTransferPayments } from "@/lib/access";
import type { AppRole } from "@/hooks/useAdmin";

export type TransferRow = Tables<"airport_transfers"> & { ops_status?: string | null };

type ProfileBits = Pick<Tables<"profiles">, "id" | "full_name" | "email" | "phone">;
type VehicleBits = {
  id: string;
  name: string;
  registration: string | null;
  is_active: boolean;
};
type ServiceBits = Pick<
  Tables<"booking_services">,
  "id" | "booking_id" | "kind" | "amount" | "details" | "label"
>;
type BookingBits = Pick<
  Tables<"bookings">,
  "id" | "reference" | "status" | "total_amount" | "currency" | "user_id" | "created_at" | "notes"
>;

export type AdminTransfer = {
  transfer: TransferRow;
  booking: BookingBits | null;
  customer: ProfileBits | null;
  vehicle: VehicleBits | null;
  service: ServiceBits | null;
  paymentStatus: string | null;
  driverId: string | null;
};

function missing(error: { message: string } | null, token: string) {
  return !!error && new RegExp(token, "i").test(error.message);
}

async function loadVehicles() {
  const result = await supabase
    .from("staff_vehicle_catalogue")
    .select("id, name, registration, is_active")
    .order("name");
  if (result.error) throw result.error;
  return (result.data ?? []) as VehicleBits[];
}

export function useAdminTransfers(roles: readonly AppRole[] | null) {
  return useQuery({
    queryKey: ["admin", "transfers", roles?.join("|") ?? ""],
    enabled: roles !== null,
    queryFn: async (): Promise<{
      transfers: AdminTransfer[];
      vehicles: VehicleBits[];
      drivers: ProfileBits[];
    }> => {
      const transferResult = await supabase
        .from("airport_transfers")
        .select("*")
        .order("created_at", { ascending: false });
      if (transferResult.error) throw transferResult.error;
      const transfers = (transferResult.data ?? []) as TransferRow[];
      const bookingIds = [...new Set(transfers.map((row) => row.booking_id))];
      const userIds = [...new Set(transfers.flatMap((row) => row.user_id ? [row.user_id] : []))];
      const transferIds = transfers.map((row) => row.id);

      const [bookings, services, assignments, vehicles, driverRoles] = await Promise.all([
        bookingIds.length
          ? supabase
              .from("bookings")
              .select("id, reference, status, total_amount, currency, user_id, created_at, notes")
              .in("id", bookingIds)
          : Promise.resolve({ data: [], error: null }),
        bookingIds.length
          ? supabase
              .from("booking_services")
              .select("id, booking_id, kind, amount, details, label")
              .in("booking_id", bookingIds)
              .eq("kind", "airport_transfer")
          : Promise.resolve({ data: [], error: null }),
        transferIds.length
          ? supabase
              .from("work_assignments")
              .select("transfer_id, assignee_id, kind")
              .in("transfer_id", transferIds)
              .eq("kind", "driver")
          : Promise.resolve({ data: [], error: null }),
        loadVehicles(),
        supabase.from("user_roles").select("user_id").eq("role", "driver"),
      ]);
      if (bookings.error) throw bookings.error;
      if (services.error) throw services.error;
      if (assignments.error && !missing(assignments.error, "work_assignments"))
        throw assignments.error;
      if (driverRoles.error) throw driverRoles.error;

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
      const driverIds = roleDriverIds.filter((id) => !blocked.has(id));
      const profileIds = [
        ...new Set([
          ...userIds,
          ...driverIds,
          ...(assignments.data ?? []).flatMap((row) => row.assignee_id ? [row.assignee_id] : []),
        ]),
      ];
      const profiles = profileIds.length
        ? await supabase.from("profiles").select("id, full_name, email, phone").in("id", profileIds)
        : { data: [], error: null };
      if (profiles.error) throw profiles.error;

      let payments: { booking_id: string | null; status: string; created_at: string }[] = [];
      if (canSeeTransferPayments(roles)) {
        const paymentResult = bookingIds.length
          ? await supabase
              .from("payments")
              .select("booking_id, status, created_at")
              .in("booking_id", bookingIds)
              .order("created_at", { ascending: false })
          : { data: [], error: null };
        if (paymentResult.error) {
          if (!missing(paymentResult.error, "permission|row-level|42501"))
            throw paymentResult.error;
        } else {
          payments = (paymentResult.data ?? []) as typeof payments;
        }
      }

      const bookingMap = new Map((bookings.data ?? []).map((row) => [row.id, row as BookingBits]));
      const serviceMap = new Map(
        (services.data ?? []).map((row) => [row.booking_id, row as ServiceBits]),
      );
      const profileMap = new Map((profiles.data ?? []).map((row) => [row.id, row]));
      const vehicleMap = new Map(vehicles.map((row) => [row.id, row]));
      const driverMap = new Map(
        (assignments.data ?? []).map((row) => [row.transfer_id, row.assignee_id]),
      );
      const paymentMap = new Map<string, string>();
      for (const payment of payments) {
        if (payment.booking_id && !paymentMap.has(payment.booking_id)) {
          paymentMap.set(payment.booking_id, payment.status);
        }
      }

      return {
        vehicles: vehicles.filter((vehicle) => vehicle.is_active),
        drivers: driverIds
          .map((id) => profileMap.get(id))
          .filter((row): row is ProfileBits => Boolean(row)),
        transfers: transfers.map((transfer) => ({
          transfer,
          booking: bookingMap.get(transfer.booking_id) ?? null,
          customer: transfer.user_id ? (profileMap.get(transfer.user_id) ?? null) : null,
          vehicle: transfer.vehicle_id ? (vehicleMap.get(transfer.vehicle_id) ?? null) : null,
          service: serviceMap.get(transfer.booking_id) ?? null,
          paymentStatus: paymentMap.get(transfer.booking_id) ?? null,
          driverId: driverMap.get(transfer.id) ?? null,
        })),
      };
    },
  });
}

export function useTransferHistory(
  transferId: string | null,
  bookingId: string | null,
  enabled: boolean,
) {
  return useQuery({
    queryKey: ["admin", "transfer-history", transferId, bookingId],
    enabled: enabled && Boolean(transferId),
    queryFn: async () => {
      const [notes, audit] = await Promise.all([
        bookingId
          ? supabase
              .from("booking_notes")
              .select("id, body, created_at, author_id")
              .eq("booking_id", bookingId)
              .order("created_at", { ascending: false })
          : Promise.resolve({ data: [], error: null }),
        supabase
          .from("audit_logs")
          .select("id, action, actor_email, created_at, details")
          .eq("entity_type", "airport_transfers")
          .eq("entity_id", transferId!)
          .order("created_at", { ascending: false })
          .limit(30),
      ]);
      return {
        notes: notes.error ? [] : (notes.data ?? []),
        audit: audit.error ? [] : (audit.data ?? []),
        notesAvailable: !notes.error,
        auditAvailable: !audit.error,
      };
    },
  });
}

function invalidate(queryClient: ReturnType<typeof useQueryClient>) {
  return Promise.all([
    queryClient.invalidateQueries({ queryKey: ["admin", "transfers"] }),
    queryClient.invalidateQueries({ queryKey: ["admin", "transfer-history"] }),
  ]);
}

function nullableArg<T>(value: T | null): T {
  // Postgres accepts NULL here; generated Supabase arguments do not express that nullability.
  return value as T;
}

export function useTransferActions() {
  const queryClient = useQueryClient();
  return {
    status: useMutation({
      mutationFn: async (args: { id: string; status: string }) => {
        const { error } = await supabase.rpc("set_airport_transfer_status", {
          _transfer_id: args.id,
          _status: args.status,
        });
        if (error) throw error;
      },
      onSuccess: () => void invalidate(queryClient),
    }),
    details: useMutation({
      mutationFn: async (args: {
        id: string;
        pickup: string;
        airport: string;
        flight: string;
        arrival: string;
        emergency: string;
        destination: string;
        passengers: number | null;
      }) => {
        const { error } = await supabase.rpc("update_airport_transfer", {
          _transfer_id: args.id,
          _pickup: args.pickup,
          _airport: args.airport,
          _flight_number: args.flight,
          _arrival: nullableArg(args.arrival || null),
          _emergency_contact: args.emergency,
          _destination: args.destination,
          _passengers: nullableArg(args.passengers),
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
        const { error } = await supabase.rpc("assign_airport_transfer", {
          _transfer_id: args.id,
          _driver_id: nullableArg(args.driverId),
          _vehicle_id: nullableArg(args.vehicleId),
        });
        if (error) throw error;
      },
      onSuccess: () => void invalidate(queryClient),
    }),
    note: useMutation({
      mutationFn: async (args: { bookingId: string; body: string }) => {
        const { data } = await supabase.auth.getUser();
        if (!data.user) throw new Error("Sign in required");
        const { error } = await supabase.from("booking_notes").insert({
          booking_id: args.bookingId,
          author_id: data.user.id,
          body: args.body.trim(),
        });
        if (error) throw error;
      },
      onSuccess: () => void invalidate(queryClient),
    }),
    remove: useMutation({
      mutationFn: async (id: string) => {
        const { error } = await supabase.from("airport_transfers").delete().eq("id", id);
        if (error) throw error;
      },
      onSuccess: () => void invalidate(queryClient),
    }),
  };
}
