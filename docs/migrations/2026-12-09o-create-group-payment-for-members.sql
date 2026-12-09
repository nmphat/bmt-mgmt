-- One round trip for "pay": the home page used to call list_unpaid_snapshots and then create_group_payment one after
-- the other (two network round trips before the QR could be drawn). This RPC does both inside the database.
-- Additive: both old RPCs stay as they are. Callable by anon (guests pay from the home page), like create_group_payment.
-- It also deletes group_payment_requests rows that expired more than 7 days ago.
-- Returns NULL when the members owe nothing; otherwise
--   { group_code, total_amount, snapshot_ids: [uuid], members: [{ name, amount }] }
CREATE OR REPLACE FUNCTION public.create_group_payment_for_members(p_member_ids uuid[])
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path = public, pg_temp
AS $function$
DECLARE
    v_ids UUID[];
    v_members JSONB;
    v_payment JSONB;
BEGIN
    -- Housekeeping: codes are only used for a day, so rows that expired over a week ago are dropped here.
    -- Keeps the table small without a cron job (it grows by one row per set of members per day at most).
    DELETE FROM public.group_payment_requests WHERE expires_at < now() - interval '7 days';

    SELECT array_agg(snapshot_id ORDER BY start_time, snapshot_id)
    INTO v_ids
    FROM public.list_unpaid_snapshots(p_member_ids);

    IF v_ids IS NULL THEN
        RETURN NULL;
    END IF;

    SELECT COALESCE(jsonb_agg(jsonb_build_object('name', name, 'amount', amount) ORDER BY name), '[]'::jsonb)
    INTO v_members
    FROM (
        SELECT COALESCE(NULLIF(member_name, ''), 'Unknown') AS name, SUM(remaining_amount) AS amount
        FROM public.list_unpaid_snapshots(p_member_ids)
        GROUP BY member_id, member_name
    ) g;

    v_payment := public.create_group_payment(v_ids);

    RETURN v_payment || jsonb_build_object('snapshot_ids', to_jsonb(v_ids), 'members', v_members);
END;
$function$;

REVOKE EXECUTE ON FUNCTION public.create_group_payment_for_members(uuid[]) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.create_group_payment_for_members(uuid[]) TO anon, authenticated;
