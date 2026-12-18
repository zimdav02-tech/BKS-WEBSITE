-- Targeted security remediation.
-- Storage writes for company images follow the upload path {record id}/{file}.
-- Customer files stay in {user id}/... and are already owner-scoped.
-- Catalogue reads stay public. Apartment blackouts do not.

ALTER TABLE storage.objects
  ADD COLUMN IF NOT EXISTS owner_id TEXT;

DROP POLICY IF EXISTS "Staff manage apartment images" ON storage.objects;
DROP POLICY IF EXISTS "Operations manage apartment images" ON storage.objects;
DROP POLICY IF EXISTS "Apartment images are public" ON storage.objects;

CREATE POLICY "Apartment images are public"
  ON storage.objects
  FOR SELECT
  TO public
  USING (
    bucket_id = 'apartment-images'
    AND EXISTS (
      SELECT 1
      FROM public.apartments
      WHERE id::text = (storage.foldername(storage.objects.name))[1]
    )
  );

CREATE POLICY "Operations insert apartment images"
  ON storage.objects
  FOR INSERT
  TO authenticated
  WITH CHECK (
    bucket_id = 'apartment-images'
    AND public.role_is_active(auth.uid(), ARRAY['super_admin', 'admin', 'manager', 'operations']::public.app_role[])
    AND EXISTS (
      SELECT 1
      FROM public.apartments
      WHERE id::text = (storage.foldername(storage.objects.name))[1]
    )
    AND (
      owner_id = auth.uid()::text
      OR owner = auth.uid()
    )
  );

CREATE POLICY "Operations update apartment images"
  ON storage.objects
  FOR UPDATE
  TO authenticated
  USING (
    bucket_id = 'apartment-images'
    AND public.role_is_active(auth.uid(), ARRAY['super_admin', 'admin', 'manager', 'operations']::public.app_role[])
    AND EXISTS (
      SELECT 1
      FROM public.apartments
      WHERE id::text = (storage.foldername(storage.objects.name))[1]
    )
  )
  WITH CHECK (
    bucket_id = 'apartment-images'
    AND public.role_is_active(auth.uid(), ARRAY['super_admin', 'admin', 'manager', 'operations']::public.app_role[])
    AND EXISTS (
      SELECT 1
      FROM public.apartments
      WHERE id::text = (storage.foldername(storage.objects.name))[1]
    )
  );

CREATE POLICY "Operations delete apartment images"
  ON storage.objects
  FOR DELETE
  TO authenticated
  USING (
    bucket_id = 'apartment-images'
    AND public.role_is_active(auth.uid(), ARRAY['super_admin', 'admin', 'manager', 'operations']::public.app_role[])
    AND EXISTS (
      SELECT 1
      FROM public.apartments
      WHERE id::text = (storage.foldername(storage.objects.name))[1]
    )
  );

DROP POLICY IF EXISTS "Staff manage vehicle images" ON storage.objects;
DROP POLICY IF EXISTS "Operations manage vehicle images" ON storage.objects;
DROP POLICY IF EXISTS "Public read vehicle images" ON storage.objects;

CREATE POLICY "Public read vehicle images"
  ON storage.objects
  FOR SELECT
  TO public
  USING (
    bucket_id = 'vehicle-images'
    AND EXISTS (
      SELECT 1
      FROM public.vehicles
      WHERE id::text = (storage.foldername(storage.objects.name))[1]
    )
  );

CREATE POLICY "Operations insert vehicle images"
  ON storage.objects
  FOR INSERT
  TO authenticated
  WITH CHECK (
    bucket_id = 'vehicle-images'
    AND public.role_is_active(auth.uid(), ARRAY['super_admin', 'admin', 'manager', 'operations']::public.app_role[])
    AND EXISTS (
      SELECT 1
      FROM public.vehicles
      WHERE id::text = (storage.foldername(storage.objects.name))[1]
    )
    AND (
      owner_id = auth.uid()::text
      OR owner = auth.uid()
    )
  );

CREATE POLICY "Operations update vehicle images"
  ON storage.objects
  FOR UPDATE
  TO authenticated
  USING (
    bucket_id = 'vehicle-images'
    AND public.role_is_active(auth.uid(), ARRAY['super_admin', 'admin', 'manager', 'operations']::public.app_role[])
    AND EXISTS (
      SELECT 1
      FROM public.vehicles
      WHERE id::text = (storage.foldername(storage.objects.name))[1]
    )
  )
  WITH CHECK (
    bucket_id = 'vehicle-images'
    AND public.role_is_active(auth.uid(), ARRAY['super_admin', 'admin', 'manager', 'operations']::public.app_role[])
    AND EXISTS (
      SELECT 1
      FROM public.vehicles
      WHERE id::text = (storage.foldername(storage.objects.name))[1]
    )
  );

CREATE POLICY "Operations delete vehicle images"
  ON storage.objects
  FOR DELETE
  TO authenticated
  USING (
    bucket_id = 'vehicle-images'
    AND public.role_is_active(auth.uid(), ARRAY['super_admin', 'admin', 'manager', 'operations']::public.app_role[])
    AND EXISTS (
      SELECT 1
      FROM public.vehicles
      WHERE id::text = (storage.foldername(storage.objects.name))[1]
    )
  );

-- Anonymous visitors do not need internal fleet notes.
REVOKE SELECT (notes, insurance_info, mileage) ON public.vehicles FROM anon;

DROP POLICY IF EXISTS "Apartments are public" ON public.apartments;
CREATE POLICY "Public catalogue reads apartments"
  ON public.apartments
  FOR SELECT
  TO anon, authenticated
  USING (name IS NOT NULL);

DROP POLICY IF EXISTS "Vehicles are public" ON public.vehicles;
CREATE POLICY "Public catalogue reads vehicles"
  ON public.vehicles
  FOR SELECT
  TO anon, authenticated
  USING (name IS NOT NULL);

DROP POLICY IF EXISTS "Blackouts are viewable by everyone" ON public.apartment_blackouts;
REVOKE SELECT ON public.apartment_blackouts FROM anon;
CREATE POLICY "Operations read blackouts"
  ON public.apartment_blackouts
  FOR SELECT
  TO authenticated
  USING (
    public.role_is_active(auth.uid(), ARRAY['super_admin', 'admin', 'manager', 'operations']::public.app_role[])
  );
