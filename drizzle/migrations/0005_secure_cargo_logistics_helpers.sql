ALTER FUNCTION public.cargo_order_transition_allowed(text, text) SET search_path = public;
ALTER FUNCTION public.cargo_shipment_transition_allowed(text, text) SET search_path = public;
ALTER FUNCTION public.cargo_at(timestamp) SET search_path = public;

REVOKE ALL ON FUNCTION public.cargo_order_transition_allowed(text, text) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.cargo_shipment_transition_allowed(text, text) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.cargo_catalogue_amount(uuid) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.cargo_at(timestamp) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.guard_cargo_order() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.guard_cargo_shipment() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.cargo_order_follow_shipment() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.cargo_shipment_follow_order() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.record_cargo_tracking() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.guard_cargo_order_delete() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.guard_cargo_shipment_delete() FROM PUBLIC, anon, authenticated;

CREATE INDEX IF NOT EXISTS cargo_orders_user_id_idx ON public.cargo_orders (user_id, created_at DESC);
CREATE INDEX IF NOT EXISTS cargo_shipments_created_by_idx ON public.cargo_shipments (created_by);