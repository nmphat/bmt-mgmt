-- 2026-12-09i: get_member_detail(uuid) -> jsonb {member_id, display_name, total_debt, sessions[], intervals[]}.
-- Additive. anon+authenticated (member pages are public). Reads only finalised snapshots, so it never exposes the live
-- cost of an open session. Verified against view_member_debt_summary / view_member_session_details for the 5 members with
-- the most snapshots (debt and session counts identical); unknown id -> NULL.
-- ROLLBACK: DROP FUNCTION get_member_detail(uuid);
CREATE OR REPLACE FUNCTION public.get_member_detail(p_member_id uuid)
 RETURNS jsonb
 LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp
AS $function$
  SELECT CASE WHEN m.id IS NULL THEN NULL ELSE jsonb_build_object(
    'member_id', m.id,
    'display_name', m.display_name,
    'total_debt', COALESCE((
      SELECT sum(scs.final_amount - scs.paid_amount)
      FROM session_costs_snapshot scs JOIN sessions s ON s.id = scs.session_id
      WHERE scs.member_id = m.id AND scs.status <> 'paid' AND s.deleted_at IS NULL), 0),
    'sessions', COALESCE((
      SELECT jsonb_agg(jsonb_build_object(
        'snapshot_id', scs.id, 'session_id', scs.session_id, 'session_title', s.title,
        'start_time', s.start_time, 'final_amount', scs.final_amount, 'paid_amount', scs.paid_amount,
        'remaining_amount', scs.final_amount - scs.paid_amount, 'court_fee_amount', scs.court_fee_amount,
        'shuttle_fee_amount', scs.shuttle_fee_amount, 'extra_fee_amount', scs.extra_fee_amount,
        'status', scs.status, 'payment_code', scs.payment_code) ORDER BY s.start_time DESC NULLS LAST, scs.id)
      FROM session_costs_snapshot scs JOIN sessions s ON s.id = scs.session_id
      WHERE scs.member_id = m.id AND s.deleted_at IS NULL), '[]'::jsonb),
    'intervals', COALESCE((
      SELECT jsonb_agg(jsonb_build_object('session_id', si.session_id, 'start_time', si.start_time, 'end_time', si.end_time)
                       ORDER BY si.start_time)
      FROM interval_presence ip JOIN session_intervals si ON si.id = ip.interval_id
      JOIN sessions s ON s.id = si.session_id AND s.deleted_at IS NULL
      WHERE ip.member_id = m.id AND ip.is_present
        AND EXISTS (SELECT 1 FROM session_costs_snapshot x WHERE x.member_id = m.id AND x.session_id = si.session_id)), '[]'::jsonb)
  ) END
  FROM (SELECT 1) one LEFT JOIN members m ON m.id = p_member_id;
$function$;
REVOKE EXECUTE ON FUNCTION public.get_member_detail(uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.get_member_detail(uuid) TO anon, authenticated;
