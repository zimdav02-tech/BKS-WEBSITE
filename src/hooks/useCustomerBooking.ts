import { useMutation, useQuery, useQueryClient } from "@tanstack/react-query";
import { supabase } from "@/integrations/supabase/client";
import { readQuote, readReceipt, type BookingKind } from "@/lib/customer-booking";

export type QuoteRequest = {
  kind: BookingKind;
  apartmentId?: string | null;
  vehicleId?: string | null;
  start?: string | null;
  end?: string | null;
};

export function useBookingQuote(request: QuoteRequest | null) {
  return useQuery({
    queryKey: ["booking-quote", request],
    enabled: request !== null,
    queryFn: async () => {
      const { data, error } = await supabase.rpc("quote_customer_booking", {
        _kind: request!.kind,
        _apartment_id: request!.apartmentId ?? undefined,
        _vehicle_id: request!.vehicleId ?? undefined,
        _start: request!.start ?? undefined,
        _end: request!.end ?? undefined,
      });
      if (error) throw error;
      const quote = readQuote(data);
      if (!quote) throw new Error("The rate could not be calculated");
      return quote;
    },
  });
}

export function useSubmitBooking() {
  const queryClient = useQueryClient();
  return useMutation({
    mutationFn: async (args: {
      _kind: BookingKind;
      _apartment_id?: string;
      _vehicle_id?: string;
      _start?: string;
      _end?: string;
      _guests?: number;
      _notes?: string;
      _pickup?: string;
      _airport?: string;
      _destination?: string;
      _flight_number?: string;
      _airline?: string;
      _passengers?: number;
      _request_id?: string;
    }) => {
      const { data, error } = await supabase.rpc("submit_customer_booking", args);
      if (error) throw error;
      const receipt = readReceipt(data);
      if (!receipt) throw new Error("The booking was not confirmed");
      return receipt;
    },
    onSuccess: async () => {
      await queryClient.invalidateQueries({ queryKey: ["bookings"] });
      await queryClient.invalidateQueries({ queryKey: ["transfers"] });
      await queryClient.invalidateQueries({ queryKey: ["booking-quote"] });
      await queryClient.invalidateQueries({ queryKey: ["public"] });
    },
  });
}
