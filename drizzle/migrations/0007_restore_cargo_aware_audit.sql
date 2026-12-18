-- Keep the newer cargo-aware audit fields after applying the older transfer workflow.
CREATE OR REPLACE FUNCTION public.log_row_audit()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_action text;
  v_old text;
  v_new text;
  v_details jsonb;
BEGIN
  v_new := concat_ws('|',
    to_jsonb(NEW)->>'status',
    to_jsonb(NEW)->>'stage',
    to_jsonb(NEW)->>'ops_status',
    to_jsonb(NEW)->>'driver_name',
    to_jsonb(NEW)->>'driver_id',
    to_jsonb(NEW)->>'vehicle_id',
    to_jsonb(NEW)->>'pickup_location',
    to_jsonb(NEW)->>'airport',
    to_jsonb(NEW)->>'flight_number',
    to_jsonb(NEW)->>'arrival_at',
    to_jsonb(NEW)->>'description',
    to_jsonb(NEW)->>'collection_address',
    to_jsonb(NEW)->>'delivery_address',
    to_jsonb(NEW)->>'collected_at',
    to_jsonb(NEW)->>'delivered_at',
    to_jsonb(NEW)->>'failure_reason',
    to_jsonb(NEW)->>'handling_notes'
  );
  IF TG_OP = 'INSERT' THEN
    v_action := TG_TABLE_NAME || '.created';
    v_details := jsonb_build_object('after', to_jsonb(NEW));
  ELSE
    v_old := concat_ws('|',
      to_jsonb(OLD)->>'status',
      to_jsonb(OLD)->>'stage',
      to_jsonb(OLD)->>'ops_status',
      to_jsonb(OLD)->>'driver_name',
      to_jsonb(OLD)->>'driver_id',
      to_jsonb(OLD)->>'vehicle_id',
      to_jsonb(OLD)->>'pickup_location',
      to_jsonb(OLD)->>'airport',
      to_jsonb(OLD)->>'flight_number',
      to_jsonb(OLD)->>'arrival_at',
      to_jsonb(OLD)->>'description',
      to_jsonb(OLD)->>'collection_address',
      to_jsonb(OLD)->>'delivery_address',
      to_jsonb(OLD)->>'collected_at',
      to_jsonb(OLD)->>'delivered_at',
      to_jsonb(OLD)->>'failure_reason',
      to_jsonb(OLD)->>'handling_notes'
    );
    IF v_old IS NOT DISTINCT FROM v_new THEN
      RETURN NEW;
    END IF;
    IF to_jsonb(OLD)->>'status' IS DISTINCT FROM to_jsonb(NEW)->>'status'
       OR to_jsonb(OLD)->>'stage' IS DISTINCT FROM to_jsonb(NEW)->>'stage'
       OR to_jsonb(OLD)->>'ops_status' IS DISTINCT FROM to_jsonb(NEW)->>'ops_status' THEN
      v_action := TG_TABLE_NAME || '.status_changed';
    ELSIF to_jsonb(OLD)->>'driver_name' IS DISTINCT FROM to_jsonb(NEW)->>'driver_name'
       OR to_jsonb(OLD)->>'driver_id' IS DISTINCT FROM to_jsonb(NEW)->>'driver_id'
       OR to_jsonb(OLD)->>'vehicle_id' IS DISTINCT FROM to_jsonb(NEW)->>'vehicle_id' THEN
      v_action := TG_TABLE_NAME || '.assignment_changed';
    ELSE
      v_action := TG_TABLE_NAME || '.updated';
    END IF;
    v_details := jsonb_build_object('before', to_jsonb(OLD), 'after', to_jsonb(NEW));
  END IF;

  INSERT INTO public.audit_logs (actor_id, actor_email, action, entity_type, entity_id, details)
  VALUES (
    auth.uid(),
    (SELECT email FROM public.profiles WHERE id = auth.uid()),
    v_action,
    TG_TABLE_NAME,
    to_jsonb(NEW)->>'id',
    v_details
  );
  RETURN NEW;
END;
$$;
