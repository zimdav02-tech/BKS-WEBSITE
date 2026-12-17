import { useEffect, useMemo, useRef, useState, type FormEvent, type ReactNode } from "react";
import { Link } from "@tanstack/react-router";
import { useQuery } from "@tanstack/react-query";
import { Button } from "@/components/ui/button";
import { Input } from "@/components/ui/input";
import { Label } from "@/components/ui/label";
import { Textarea } from "@/components/ui/textarea";
import { money, StatusPill } from "@/components/portal/status";
import { useBookingQuote, useSubmitBooking } from "@/hooks/useCustomerBooking";
import { usePublicFleet } from "@/hooks/useFleet";
import { useCurrentUser } from "@/hooks/usePortal";
import { supabase } from "@/integrations/supabase/client";
import {
  rateCaption,
  safeReturnPath,
  validateApartment,
  validateTransfer,
  validateVehicle,
  type BookingKind,
  type FieldError,
} from "@/lib/customer-booking";

const COPY: Record<BookingKind, { title: string; intro: string }> = {
  apartment: {
    title: "Book this apartment",
    intro:
      "Choose a home and your dates. The stay is priced from the apartment’s nightly rate and sent for review.",
  },
  vehicle: {
    title: "Book this vehicle",
    intro:
      "Choose a vehicle and the hire period. The cost is priced from the fleet rate and sent for review.",
  },
  airport_transfer: {
    title: "Book an airport pickup",
    intro:
      "Tell us the flight and destination. A vehicle is optional; the team can assign one, and the fare follows that vehicle’s rate.",
  },
};

const fieldClass =
  "h-11 w-full min-w-0 rounded-full border border-input bg-background px-3 text-sm";

function messageFor(errors: FieldError[], field: string) {
  return errors.find((error) => error.field === field)?.message;
}

function Field({
  id,
  label,
  error,
  children,
}: {
  id: string;
  label: string;
  error?: string;
  children: ReactNode;
}) {
  return (
    <div className="grid min-w-0 gap-1.5">
      <Label htmlFor={id}>{label}</Label>
      {children}
      {error ? (
        <p id={`${id}-error`} className="text-sm text-destructive">
          {error}
        </p>
      ) : null}
    </div>
  );
}

export function ServiceBooking({
  kind,
  presetApartment,
  presetVehicle,
}: {
  kind: BookingKind;
  presetApartment?: string;
  presetVehicle?: string;
}) {
  const user = useCurrentUser();
  const copy = COPY[kind];
  const [returnPath, setReturnPath] = useState<string | null>(null);
  useEffect(() => {
    setReturnPath(safeReturnPath(`${window.location.pathname}${window.location.search}#book`));
  }, []);

  if (user.isLoading) {
    return (
      <section id="book" className="container-bks scroll-mt-28 pb-20">
        <div className="h-40 animate-pulse rounded-3xl bg-muted" />
      </section>
    );
  }

  if (!user.data) {
    return (
      <section id="book" className="container-bks scroll-mt-28 pb-20">
        <div className="max-w-xl rounded-3xl border border-border bg-card p-6 shadow-soft">
          <h2 className="font-display text-2xl font-bold">{copy.title}</h2>
          <p className="mt-2 text-sm text-muted-foreground">
            Sign in to submit this booking. You will come back to this page afterwards. Online
            payment is a later stage, and submitting a booking does not mark it as paid.
          </p>
          <Button asChild variant="gold" className="mt-5">
            <Link to="/auth" search={{ redirect: returnPath ?? undefined }}>
              Sign in to book
            </Link>
          </Button>
        </div>
      </section>
    );
  }

  return (
    <section id="book" className="container-bks scroll-mt-28 pb-20">
      <div className="max-w-2xl rounded-3xl border border-border bg-card p-5 shadow-soft sm:p-7">
        <h2 className="font-display text-2xl font-bold">{copy.title}</h2>
        <p className="mt-2 text-sm text-muted-foreground">{copy.intro}</p>
        <BookingFields
          kind={kind}
          presetApartment={presetApartment}
          presetVehicle={presetVehicle}
        />
      </div>
    </section>
  );
}

function BookingFields({
  kind,
  presetApartment,
  presetVehicle,
}: {
  kind: BookingKind;
  presetApartment?: string;
  presetVehicle?: string;
}) {
  const apartments = useQuery({
    queryKey: ["public", "apartments", "booking"],
    enabled: kind === "apartment",
    queryFn: async () => {
      const { data, error } = await supabase
        .from("apartments")
        .select("id, name, city, bedrooms, nightly_rate, is_active")
        .eq("is_active", true)
        .order("name");
      if (error) throw error;
      return data ?? [];
    },
  });
  const fleet = usePublicFleet();
  const vehicles = (
    (fleet.data ?? []) as unknown as Array<{
      id: string;
      name: string;
      registration: string | null;
      daily_rate: number;
      is_active: boolean;
      status: string;
    }>
  ).filter(
    (vehicle) =>
      vehicle.is_active && vehicle.status !== "maintenance" && vehicle.status !== "unavailable",
  );
  const [apartmentId, setApartmentId] = useState(presetApartment ?? "");
  const [vehicleId, setVehicleId] = useState(presetVehicle ?? "");
  useEffect(() => {
    if (presetApartment) setApartmentId(presetApartment);
  }, [presetApartment]);
  useEffect(() => {
    if (presetVehicle) setVehicleId(presetVehicle);
  }, [presetVehicle]);
  const [checkIn, setCheckIn] = useState("");
  const [checkOut, setCheckOut] = useState("");
  const [pickupAt, setPickupAt] = useState("");
  const [returnAt, setReturnAt] = useState("");
  const [guests, setGuests] = useState("1");
  const [passengers, setPassengers] = useState("1");
  const [pickup, setPickup] = useState("");
  const [airport, setAirport] = useState("");
  const [destination, setDestination] = useState("");
  const [flight, setFlight] = useState("");
  const [airline, setAirline] = useState("");
  const [notes, setNotes] = useState("");
  const [errors, setErrors] = useState<FieldError[]>([]);
  const [formError, setFormError] = useState<string | null>(null);
  const requestId = useRef(crypto.randomUUID());
  const submit = useSubmitBooking();

  const quoteRequest = useMemo(() => {
    if (kind === "apartment") {
      if (
        !apartmentId ||
        !/^\d{4}-\d{2}-\d{2}$/.test(checkIn) ||
        !/^\d{4}-\d{2}-\d{2}$/.test(checkOut)
      )
        return null;
      if (checkOut <= checkIn) return null;
      return { kind, apartmentId, start: checkIn, end: checkOut };
    }
    if (kind === "vehicle") {
      if (!vehicleId || !pickupAt || !returnAt || returnAt <= pickupAt) return null;
      return { kind, vehicleId, start: pickupAt, end: returnAt };
    }
    if (!pickupAt) return null;
    return { kind, vehicleId: vehicleId || null, start: pickupAt, end: pickupAt };
  }, [apartmentId, checkIn, checkOut, kind, pickupAt, returnAt, vehicleId]);

  const quote = useBookingQuote(quoteRequest);
  const caption = quote.data ? rateCaption(quote.data) : null;

  async function onSubmit(event: FormEvent) {
    event.preventDefault();
    setFormError(null);
    if (kind === "apartment") {
      const parsed = validateApartment({ apartmentId, checkIn, checkOut, guests, notes });
      if (!parsed.ok) {
        setErrors(parsed.errors);
        return;
      }
      setErrors([]);
      try {
        await submit.mutateAsync({
          _kind: "apartment",
          _apartment_id: parsed.apartmentId,
          _start: parsed.checkIn,
          _end: parsed.checkOut,
          _guests: parsed.guests,
          _notes: parsed.notes || undefined,
          _request_id: requestId.current,
        });
      } catch (error) {
        setFormError(error instanceof Error ? error.message : "The booking could not be saved");
      }
      return;
    }
    if (kind === "vehicle") {
      const parsed = validateVehicle({ vehicleId, pickupAt, returnAt, pickup, notes });
      if (!parsed.ok) {
        setErrors(parsed.errors);
        return;
      }
      setErrors([]);
      try {
        await submit.mutateAsync({
          _kind: "vehicle",
          _vehicle_id: parsed.vehicleId,
          _start: parsed.pickupAt,
          _end: parsed.returnAt,
          _pickup: parsed.pickup,
          _notes: parsed.notes || undefined,
          _request_id: requestId.current,
        });
      } catch (error) {
        setFormError(error instanceof Error ? error.message : "The booking could not be saved");
      }
      return;
    }
    const parsed = validateTransfer({
      vehicleId,
      airport,
      pickup,
      destination,
      pickupAt,
      flight,
      airline,
      passengers,
      notes,
    });
    if (!parsed.ok) {
      setErrors(parsed.errors);
      return;
    }
    setErrors([]);
    try {
      await submit.mutateAsync({
        _kind: "airport_transfer",
        _vehicle_id: parsed.vehicleId ?? undefined,
        _start: parsed.pickupAt,
        _airport: parsed.airport,
        _pickup: parsed.pickup,
        _destination: parsed.destination,
        _flight_number: parsed.flight || undefined,
        _airline: parsed.airline || undefined,
        _passengers: parsed.passengers,
        _notes: parsed.notes || undefined,
        _request_id: requestId.current,
      });
    } catch (error) {
      setFormError(error instanceof Error ? error.message : "The booking could not be saved");
    }
  }

  if (submit.data) {
    const receipt = submit.data;
    return (
      <div className="mt-6 rounded-2xl border border-border bg-muted/30 p-4">
        <p className="text-xs font-bold uppercase tracking-[0.16em] text-muted-foreground">
          Booking submitted
        </p>
        <p className="mt-2 font-mono text-lg font-bold">{receipt.reference}</p>
        <p className="mt-2 text-sm">
          Estimated total {money(receipt.totalAmount, receipt.currency)}. Status{" "}
          <StatusPill status={receipt.status} />. The request stays pending until the team reviews
          it. Online payment comes in a later stage, and this booking is not marked as paid.
        </p>
        <Button asChild variant="gold" className="mt-4">
          <Link to="/portal/bookings">View in my bookings</Link>
        </Button>
      </div>
    );
  }

  const quoteMessage = quote.data?.message;
  const blocked = !quote.data?.ok || quote.data?.available === false;

  return (
    <form className="mt-6 grid gap-4" onSubmit={(event) => void onSubmit(event)} noValidate>
      {kind === "apartment" && (
        <>
          <Field id="apartment" label="Apartment" error={messageFor(errors, "apartmentId")}>
            <select
              id="apartment"
              className={fieldClass}
              value={apartmentId}
              aria-invalid={Boolean(messageFor(errors, "apartmentId"))}
              onChange={(event) => setApartmentId(event.target.value)}
            >
              <option value="">Select an apartment</option>
              {(apartments.data ?? []).map((apartment) => (
                <option key={apartment.id} value={apartment.id}>
                  {apartment.name}
                  {apartment.city ? ` · ${apartment.city}` : ""} · {money(apartment.nightly_rate)} /
                  night
                </option>
              ))}
            </select>
          </Field>
          {apartments.isError && (
            <p className="text-sm text-destructive">Apartments could not be loaded.</p>
          )}
          {!apartments.isLoading && (apartments.data ?? []).length === 0 && (
            <p className="text-sm text-muted-foreground">No apartments are listed yet.</p>
          )}
          <div className="grid gap-4 sm:grid-cols-2">
            <Field id="check-in" label="Check-in" error={messageFor(errors, "checkIn")}>
              <Input
                id="check-in"
                type="date"
                className="h-11"
                value={checkIn}
                onChange={(event) => setCheckIn(event.target.value)}
              />
            </Field>
            <Field id="check-out" label="Check-out" error={messageFor(errors, "checkOut")}>
              <Input
                id="check-out"
                type="date"
                className="h-11"
                value={checkOut}
                onChange={(event) => setCheckOut(event.target.value)}
              />
            </Field>
          </div>
          <Field id="guests" label="Guests" error={messageFor(errors, "guests")}>
            <Input
              id="guests"
              inputMode="numeric"
              className="h-11"
              value={guests}
              onChange={(event) => setGuests(event.target.value)}
            />
          </Field>
        </>
      )}

      {kind !== "apartment" && (
        <Field
          id="vehicle"
          label={kind === "vehicle" ? "Vehicle" : "Vehicle (optional)"}
          error={messageFor(errors, "vehicleId")}
        >
          <select
            id="vehicle"
            className={fieldClass}
            value={vehicleId}
            onChange={(event) => setVehicleId(event.target.value)}
          >
            <option value="">{kind === "vehicle" ? "Select a vehicle" : "Assign later"}</option>
            {vehicles.map((vehicle) => (
              <option key={vehicle.id} value={vehicle.id}>
                {vehicle.name}
                {vehicle.registration ? ` · ${vehicle.registration}` : ""} ·{" "}
                {money(vehicle.daily_rate)} / day
              </option>
            ))}
          </select>
        </Field>
      )}

      {kind === "vehicle" && (
        <>
          <div className="grid gap-4 sm:grid-cols-2">
            <Field id="pickup-at" label="Pickup" error={messageFor(errors, "pickupAt")}>
              <Input
                id="pickup-at"
                type="datetime-local"
                className="h-11"
                value={pickupAt}
                onChange={(event) => setPickupAt(event.target.value)}
              />
            </Field>
            <Field id="return-at" label="Return" error={messageFor(errors, "returnAt")}>
              <Input
                id="return-at"
                type="datetime-local"
                className="h-11"
                value={returnAt}
                onChange={(event) => setReturnAt(event.target.value)}
              />
            </Field>
          </div>
          <Field id="pickup-location" label="Pickup location" error={messageFor(errors, "pickup")}>
            <Input
              id="pickup-location"
              className="h-11"
              value={pickup}
              onChange={(event) => setPickup(event.target.value)}
            />
          </Field>
        </>
      )}

      {kind === "airport_transfer" && (
        <>
          <div className="grid gap-4 sm:grid-cols-2">
            <Field id="airport" label="Airport" error={messageFor(errors, "airport")}>
              <Input
                id="airport"
                className="h-11"
                value={airport}
                onChange={(event) => setAirport(event.target.value)}
              />
            </Field>
            <Field
              id="transfer-at"
              label="Pickup date and time"
              error={messageFor(errors, "pickupAt")}
            >
              <Input
                id="transfer-at"
                type="datetime-local"
                className="h-11"
                value={pickupAt}
                onChange={(event) => setPickupAt(event.target.value)}
              />
            </Field>
          </div>
          <Field id="transfer-pickup" label="Pickup location" error={messageFor(errors, "pickup")}>
            <Input
              id="transfer-pickup"
              className="h-11"
              value={pickup}
              onChange={(event) => setPickup(event.target.value)}
            />
          </Field>
          <Field id="destination" label="Destination" error={messageFor(errors, "destination")}>
            <Input
              id="destination"
              className="h-11"
              value={destination}
              onChange={(event) => setDestination(event.target.value)}
            />
          </Field>
          <div className="grid gap-4 sm:grid-cols-2">
            <Field id="airline" label="Airline" error={messageFor(errors, "airline")}>
              <Input
                id="airline"
                className="h-11"
                value={airline}
                onChange={(event) => setAirline(event.target.value)}
              />
            </Field>
            <Field id="flight" label="Flight number" error={messageFor(errors, "flight")}>
              <Input
                id="flight"
                className="h-11"
                value={flight}
                onChange={(event) => setFlight(event.target.value)}
              />
            </Field>
          </div>
          <Field id="passengers" label="Passengers" error={messageFor(errors, "passengers")}>
            <Input
              id="passengers"
              inputMode="numeric"
              className="h-11"
              value={passengers}
              onChange={(event) => setPassengers(event.target.value)}
            />
          </Field>
        </>
      )}

      <Field id="notes" label="Notes" error={messageFor(errors, "notes")}>
        <Textarea
          id="notes"
          value={notes}
          onChange={(event) => setNotes(event.target.value)}
          rows={3}
        />
      </Field>

      <div className="rounded-2xl border border-border bg-muted/30 p-4 text-sm" aria-live="polite">
        {quote.isFetching && <p>Calculating the rate…</p>}
        {!quote.isFetching && caption && (
          <p>
            {money(caption.rate, caption.currency)} / {caption.unit} × {caption.quantity} ={" "}
            <span className="font-semibold">{money(caption.amount, caption.currency)}</span>
          </p>
        )}
        {quote.data?.ok && quote.data.available && quoteMessage && (
          <p className="mt-1 text-muted-foreground">{quoteMessage}</p>
        )}
        {((quote.data && (!quote.data.ok || !quote.data.available)) || quote.error) && (
          <p className="mt-1 text-destructive">
            {quoteMessage ||
              (quote.error instanceof Error
                ? quote.error.message
                : "The rate could not be calculated")}
          </p>
        )}
        {!quoteRequest && !quote.isFetching && (
          <p className="text-muted-foreground">Complete the required fields to see the rate.</p>
        )}
      </div>

      {formError && <p className="text-sm text-destructive">{formError}</p>}
      <p className="text-sm text-muted-foreground">
        No online payment is taken with this request. Payment will be added in a later stage.
      </p>

      <Button
        type="submit"
        variant="gold"
        className="h-11"
        disabled={submit.isPending || quote.isFetching || blocked}
      >
        {submit.isPending ? "Submitting…" : "Submit booking"}
      </Button>
    </form>
  );
}
