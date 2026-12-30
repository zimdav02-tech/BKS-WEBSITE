import { useEffect, useId, useRef, useState } from "react";
import { Link } from "@tanstack/react-router";
import { Search } from "lucide-react";
import { Input } from "@/components/ui/input";
import { supabase } from "@/integrations/supabase/client";
import { searchHits, searchPattern, type SearchHit, type SearchRows } from "@/lib/admin-search";

const GROUPS = ["Booking", "Customer", "Vehicle", "Apartment", "Payment"] as const;

async function loadRows(pattern: string): Promise<{ rows: SearchRows; error: string | null }> {
  const quoted = `"${pattern.replaceAll('"', "")}"`;
  const [bookings, customers, vehicles, apartments, payments] = await Promise.all([
    supabase.from("bookings").select("id, reference, title").ilike("reference", pattern).limit(6),
    supabase
      .from("profiles")
      .select("id, full_name, email")
      .or(`full_name.ilike.${quoted},email.ilike.${quoted}`)
      .limit(6),
    supabase
      .from("staff_vehicle_catalogue")
      .select("id, name, registration")
      .or(`registration.ilike.${quoted},name.ilike.${quoted}`)
      .limit(6),
    supabase
      .from("staff_apartment_catalogue")
      .select("id, name, city")
      .ilike("name", pattern)
      .limit(6),
    supabase
      .from("payments")
      .select("id, reference, amount, currency, booking_id")
      .ilike("reference", pattern)
      .limit(6),
  ]);
  const failure = [
    bookings.error,
    customers.error,
    vehicles.error,
    apartments.error,
    payments.error,
  ].find((error) => error);
  return {
    error: failure?.message ?? null,
    rows: {
      bookings: bookings.data ?? [],
      customers: customers.data ?? [],
      vehicles: (vehicles.data ?? []).flatMap((row) => row.id ? [{ ...row, id: row.id }] : []),
      apartments: (apartments.data ?? []).flatMap((row) => row.id ? [{ ...row, id: row.id }] : []),
      payments: payments.data ?? [],
    },
  };
}

export function AdminSearch() {
  const listId = useId();
  const rootRef = useRef<HTMLDivElement>(null);
  const [query, setQuery] = useState("");
  const [open, setOpen] = useState(false);
  const [loading, setLoading] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [hits, setHits] = useState<SearchHit[]>([]);

  useEffect(() => {
    const pattern = searchPattern(query);
    if (!pattern) {
      setHits([]);
      setError(null);
      setLoading(false);
      return;
    }
    let cancelled = false;
    setLoading(true);
    const timer = window.setTimeout(() => {
      void loadRows(pattern).then((result) => {
        if (cancelled) return;
        setHits(searchHits(result.rows, query));
        setError(result.error);
        setLoading(false);
      });
    }, 250);
    return () => {
      cancelled = true;
      window.clearTimeout(timer);
    };
  }, [query]);

  useEffect(() => {
    function onPointer(event: PointerEvent) {
      if (!rootRef.current?.contains(event.target as Node)) setOpen(false);
    }
    window.addEventListener("pointerdown", onPointer);
    return () => window.removeEventListener("pointerdown", onPointer);
  }, []);

  const showPanel = open && query.trim().length > 0;

  return (
    <div ref={rootRef} className="relative min-w-0 flex-1 md:max-w-md">
      <Search className="pointer-events-none absolute left-3 top-1/2 size-4 -translate-y-1/2 text-muted-foreground" />
      <Input
        className="h-10 bg-background pl-9"
        placeholder="Search bookings, customers, vehicles…"
        aria-label="Search bookings, customers, vehicles, apartments and payments"
        aria-expanded={showPanel}
        aria-controls={listId}
        value={query}
        onChange={(event) => {
          setQuery(event.target.value);
          setOpen(true);
        }}
        onFocus={() => setOpen(true)}
        onKeyDown={(event) => {
          if (event.key === "Escape") setOpen(false);
        }}
      />
      {showPanel && (
        <div
          id={listId}
          role="listbox"
          aria-label="Search results"
          className="fixed inset-x-4 top-[4.5rem] z-50 max-h-[min(20rem,calc(100vh-6rem))] overflow-y-auto rounded-lg border bg-card p-1 shadow-soft md:absolute md:inset-x-0 md:top-full md:mt-1"
        >
          {query.trim().length < 2 ? (
            <p className="px-3 py-4 text-sm text-muted-foreground">Enter at least 2 characters.</p>
          ) : loading && hits.length === 0 && !error ? (
            <p className="px-3 py-4 text-sm text-muted-foreground">Searching records…</p>
          ) : (
            <>
              {error && (
                <p className="px-3 py-2 text-sm text-destructive">
                  Some records could not be searched. {error}
                </p>
              )}
              {hits.length === 0 && !loading ? (
                <p className="px-3 py-4 text-sm text-muted-foreground">
                  No records match this search.
                </p>
              ) : (
                GROUPS.map((kind) => {
                  const group = hits.filter((hit) => hit.kind === kind);
                  if (!group.length) return null;
                  return (
                    <div key={kind} className="py-1">
                      <p className="px-3 py-1 text-[10px] font-bold uppercase tracking-[0.14em] text-muted-foreground">
                        {kind === "Booking" ? "Bookings" : `${kind}s`}
                      </p>
                      {group.map((hit) => (
                        <SearchResult key={hit.id} hit={hit} onChoose={() => setOpen(false)} />
                      ))}
                    </div>
                  );
                })
              )}
            </>
          )}
        </div>
      )}
    </div>
  );
}

function SearchResult({ hit, onChoose }: { hit: SearchHit; onChoose: () => void }) {
  const className = "block rounded-md px-3 py-2 hover:bg-accent";
  const body = (
    <>
      <span className="block truncate text-sm font-semibold">{hit.title}</span>
      <span className="block truncate text-xs text-muted-foreground">{hit.detail}</span>
    </>
  );
  if (hit.to === "/admin/bookings" && hit.bookingId) {
    return (
      <Link
        to="/admin/bookings"
        search={{ booking: hit.bookingId }}
        role="option"
        className={className}
        onClick={onChoose}
      >
        {body}
      </Link>
    );
  }
  if (hit.to === "/admin/vehicles") {
    return (
      <Link to="/admin/vehicles" role="option" className={className} onClick={onChoose}>
        {body}
      </Link>
    );
  }
  if (hit.to === "/admin/apartments") {
    return (
      <Link to="/admin/apartments" role="option" className={className} onClick={onChoose}>
        {body}
      </Link>
    );
  }
  return (
    <Link
      to="/admin/$module"
      params={{ module: hit.to.replace("/admin/", "") }}
      role="option"
      className={className}
      onClick={onChoose}
    >
      {body}
    </Link>
  );
}
