-- Close unrestricted catalogue reads on apartments, blackouts and vehicles.
-- Public booking still uses listing views and the existing availability functions.
-- Does not delete records or disable row level security.

CREATE OR REPLACE FUNCTION public.staff_in_departments(_departments public.staff_department[])
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT EXISTS (
    SELECT 1
    FROM public.employee_profiles
    WHERE user_id = auth.uid()
      AND employment_status = 'approved'
      AND department = ANY (_departments)
  );
$$;

CREATE OR REPLACE FUNCTION public.can_manage_apartments()
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT public.role_is_active(auth.uid(), ARRAY['super_admin', 'admin', 'operations']::public.app_role[])
    OR (
      public.role_is_active(auth.uid(), ARRAY['manager']::public.app_role[])
      AND public.staff_in_departments(ARRAY['operations', 'housekeeping', 'administration']::public.staff_department[])
    );
$$;

CREATE OR REPLACE FUNCTION public.can_read_apartment_records()
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT public.can_manage_apartments()
    OR public.role_is_active(auth.uid(), ARRAY['housekeeping']::public.app_role[]);
$$;

CREATE OR REPLACE FUNCTION public.can_manage_vehicles()
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT public.role_is_active(auth.uid(), ARRAY['super_admin', 'admin', 'operations']::public.app_role[])
    OR (
      public.role_is_active(auth.uid(), ARRAY['manager']::public.app_role[])
      AND public.staff_in_departments(ARRAY['operations', 'administration']::public.staff_department[])
    );
$$;

CREATE OR REPLACE FUNCTION public.is_console_staff()
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT public.role_is_active(
    auth.uid(),
    ARRAY['super_admin', 'admin', 'manager', 'finance', 'operations', 'support']::public.app_role[]
  );
$$;

CREATE OR REPLACE FUNCTION public.apartment_image_visible(_apartment_id text)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT EXISTS (
    SELECT 1
    FROM public.apartments
    WHERE id::text = _apartment_id
      AND (is_active OR public.can_read_apartment_records())
  );
$$;

CREATE OR REPLACE FUNCTION public.vehicle_image_visible(_vehicle_id text)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT EXISTS (
    SELECT 1
    FROM public.vehicles
    WHERE id::text = _vehicle_id
      AND (is_active OR public.can_manage_vehicles())
  );
$$;

REVOKE ALL ON FUNCTION public.staff_in_departments(public.staff_department[]) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.can_manage_apartments() FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.can_read_apartment_records() FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.can_manage_vehicles() FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.is_console_staff() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.staff_in_departments(public.staff_department[]) TO authenticated;
GRANT EXECUTE ON FUNCTION public.can_manage_apartments() TO authenticated;
GRANT EXECUTE ON FUNCTION public.can_read_apartment_records() TO authenticated;
GRANT EXECUTE ON FUNCTION public.can_manage_vehicles() TO authenticated;
GRANT EXECUTE ON FUNCTION public.is_console_staff() TO authenticated;
GRANT EXECUTE ON FUNCTION public.apartment_image_visible(text) TO anon, authenticated;
GRANT EXECUTE ON FUNCTION public.vehicle_image_visible(text) TO anon, authenticated;

DROP VIEW IF EXISTS public.apartment_listings;
CREATE VIEW public.apartment_listings
WITH (security_barrier = true) AS
SELECT
  id, name, address, city, description, bedrooms, nightly_rate, amenities, images,
  house_rules, map_url, is_active, unit_type
FROM public.apartments
WHERE is_active = true
  AND name IS NOT NULL;

DROP VIEW IF EXISTS public.vehicle_listings;
CREATE VIEW public.vehicle_listings
WITH (security_barrier = true) AS
SELECT
  id, name, registration, category, make, model, year, images, daily_rate, hourly_rate,
  seats, transmission, fuel_type, fuel_policy, status, is_active
FROM public.vehicles
WHERE is_active = true
  AND status NOT IN ('maintenance', 'unavailable')
  AND name IS NOT NULL;

DROP VIEW IF EXISTS public.staff_apartment_catalogue;
CREATE VIEW public.staff_apartment_catalogue
WITH (security_barrier = true) AS
SELECT
  id, name, address, city, description, bedrooms, nightly_rate, amenities, images,
  house_rules, map_url, is_active, unit_type, hold_reason, created_at, updated_at
FROM public.apartments
WHERE public.is_console_staff();

DROP VIEW IF EXISTS public.staff_vehicle_catalogue;
CREATE VIEW public.staff_vehicle_catalogue
WITH (security_barrier = true) AS
SELECT
  id, name, registration, category, make, model, year, images, daily_rate, hourly_rate,
  seats, transmission, fuel_type, fuel_policy, status, is_active, service_hold,
  created_at, updated_at
FROM public.vehicles
WHERE public.is_console_staff();

GRANT SELECT ON public.apartment_listings TO anon, authenticated;
GRANT SELECT ON public.vehicle_listings TO anon, authenticated;
GRANT SELECT ON public.staff_apartment_catalogue TO authenticated;
GRANT SELECT ON public.staff_vehicle_catalogue TO authenticated;

REVOKE SELECT ON public.apartments FROM anon;
REVOKE SELECT ON public.vehicles FROM anon;
REVOKE SELECT ON public.apartment_blackouts FROM anon, authenticated;
GRANT SELECT ON public.apartment_blackouts TO authenticated;
GRANT SELECT ON public.apartments TO authenticated;
GRANT SELECT ON public.vehicles TO authenticated;

DROP POLICY IF EXISTS "Apartments are public" ON public.apartments;
DROP POLICY IF EXISTS "Public catalogue reads apartments" ON public.apartments;
DROP POLICY IF EXISTS "Staff manage apartments" ON public.apartments;
DROP POLICY IF EXISTS "Operations manage apartments" ON public.apartments;
DROP POLICY IF EXISTS "Operations update apartments" ON public.apartments;
DROP POLICY IF EXISTS "Administrators delete apartments" ON public.apartments;
DROP POLICY IF EXISTS "Apartment staff read apartments" ON public.apartments;
DROP POLICY IF EXISTS "Apartment staff insert apartments" ON public.apartments;
DROP POLICY IF EXISTS "Apartment staff update apartments" ON public.apartments;
DROP POLICY IF EXISTS "Apartment administrators delete apartments" ON public.apartments;

CREATE POLICY "Apartment staff read apartments"
  ON public.apartments FOR SELECT TO authenticated
  USING (public.can_read_apartment_records());
CREATE POLICY "Apartment staff insert apartments"
  ON public.apartments FOR INSERT TO authenticated
  WITH CHECK (public.can_manage_apartments());
CREATE POLICY "Apartment staff update apartments"
  ON public.apartments FOR UPDATE TO authenticated
  USING (public.can_manage_apartments())
  WITH CHECK (public.can_manage_apartments());
CREATE POLICY "Apartment administrators delete apartments"
  ON public.apartments FOR DELETE TO authenticated
  USING (public.role_is_active(auth.uid(), ARRAY['super_admin', 'admin']::public.app_role[]));

DROP POLICY IF EXISTS "Vehicles are public" ON public.vehicles;
DROP POLICY IF EXISTS "Public catalogue reads vehicles" ON public.vehicles;
DROP POLICY IF EXISTS "Staff manage vehicles" ON public.vehicles;
DROP POLICY IF EXISTS "Operations manage vehicles" ON public.vehicles;
DROP POLICY IF EXISTS "Operations update vehicles" ON public.vehicles;
DROP POLICY IF EXISTS "Administrators delete vehicles" ON public.vehicles;
DROP POLICY IF EXISTS "Fleet staff read vehicles" ON public.vehicles;
DROP POLICY IF EXISTS "Fleet staff insert vehicles" ON public.vehicles;
DROP POLICY IF EXISTS "Fleet staff update vehicles" ON public.vehicles;
DROP POLICY IF EXISTS "Fleet administrators delete vehicles" ON public.vehicles;

CREATE POLICY "Fleet staff read vehicles"
  ON public.vehicles FOR SELECT TO authenticated
  USING (public.can_manage_vehicles());
CREATE POLICY "Fleet staff insert vehicles"
  ON public.vehicles FOR INSERT TO authenticated
  WITH CHECK (public.can_manage_vehicles());
CREATE POLICY "Fleet staff update vehicles"
  ON public.vehicles FOR UPDATE TO authenticated
  USING (public.can_manage_vehicles())
  WITH CHECK (public.can_manage_vehicles());
CREATE POLICY "Fleet administrators delete vehicles"
  ON public.vehicles FOR DELETE TO authenticated
  USING (public.role_is_active(auth.uid(), ARRAY['super_admin', 'admin']::public.app_role[]));

DROP POLICY IF EXISTS "Blackouts are viewable by everyone" ON public.apartment_blackouts;
DROP POLICY IF EXISTS "Staff manage blackouts" ON public.apartment_blackouts;
DROP POLICY IF EXISTS "Operations read blackouts" ON public.apartment_blackouts;
DROP POLICY IF EXISTS "Operations manage blackouts" ON public.apartment_blackouts;
DROP POLICY IF EXISTS "Operations update blackouts" ON public.apartment_blackouts;
DROP POLICY IF EXISTS "Administrators delete blackouts" ON public.apartment_blackouts;
DROP POLICY IF EXISTS "Apartment staff read blackouts" ON public.apartment_blackouts;
DROP POLICY IF EXISTS "Apartment staff insert blackouts" ON public.apartment_blackouts;
DROP POLICY IF EXISTS "Apartment staff update blackouts" ON public.apartment_blackouts;
DROP POLICY IF EXISTS "Apartment administrators delete blackouts" ON public.apartment_blackouts;

CREATE POLICY "Apartment staff read blackouts"
  ON public.apartment_blackouts FOR SELECT TO authenticated
  USING (public.can_read_apartment_records());
CREATE POLICY "Apartment staff insert blackouts"
  ON public.apartment_blackouts FOR INSERT TO authenticated
  WITH CHECK (public.can_read_apartment_records());
CREATE POLICY "Apartment staff update blackouts"
  ON public.apartment_blackouts FOR UPDATE TO authenticated
  USING (public.can_read_apartment_records())
  WITH CHECK (public.can_read_apartment_records());
CREATE POLICY "Apartment administrators delete blackouts"
  ON public.apartment_blackouts FOR DELETE TO authenticated
  USING (public.role_is_active(auth.uid(), ARRAY['super_admin', 'admin']::public.app_role[]));

DROP POLICY IF EXISTS "Apartment images are public" ON storage.objects;
CREATE POLICY "Apartment images are public"
  ON storage.objects FOR SELECT TO public
  USING (
    bucket_id = 'apartment-images'
    AND public.apartment_image_visible((storage.foldername(storage.objects.name))[1])
  );

DROP POLICY IF EXISTS "Public read vehicle images" ON storage.objects;
CREATE POLICY "Public read vehicle images"
  ON storage.objects FOR SELECT TO public
  USING (
    bucket_id = 'vehicle-images'
    AND public.vehicle_image_visible((storage.foldername(storage.objects.name))[1])
  );

CREATE OR REPLACE FUNCTION public.apartment_day_status(on_date date DEFAULT CURRENT_DATE)
RETURNS TABLE (apartment_id uuid, status text)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT
    apartment.id,
    CASE
      WHEN NOT apartment.is_active AND apartment.hold_reason = 'unavailable' THEN 'unavailable'
      WHEN NOT apartment.is_active THEN 'maintenance'
      WHEN EXISTS (
        SELECT 1
        FROM public.booking_services AS service
        JOIN public.bookings AS booking ON booking.id = service.booking_id
        WHERE service.apartment_id = apartment.id
          AND booking.status IN ('approved', 'in_progress')
          AND COALESCE(booking.start_date, service.start_at::date) IS NOT NULL
          AND COALESCE(booking.start_date, service.start_at::date) <= on_date
          AND COALESCE(booking.end_date, service.end_at::date, booking.start_date, service.start_at::date) >= on_date
          AND COALESCE(booking.start_date, service.start_at::date) <= (timezone('Africa/Lusaka', now()))::date
      ) THEN 'occupied'
      WHEN EXISTS (
        SELECT 1
        FROM public.booking_services AS service
        JOIN public.bookings AS booking ON booking.id = service.booking_id
        WHERE service.apartment_id = apartment.id
          AND booking.status IN ('pending', 'approved', 'in_progress')
          AND COALESCE(booking.start_date, service.start_at::date) IS NOT NULL
          AND (
            (
              COALESCE(booking.start_date, service.start_at::date) <= on_date
              AND COALESCE(booking.end_date, service.end_at::date, booking.start_date, service.start_at::date) >= on_date
            )
            OR COALESCE(booking.start_date, service.start_at::date) > on_date
          )
      ) THEN 'reserved'
      ELSE 'available'
    END
  FROM public.apartments AS apartment
  WHERE apartment.is_active OR public.can_read_apartment_records();
$$;
