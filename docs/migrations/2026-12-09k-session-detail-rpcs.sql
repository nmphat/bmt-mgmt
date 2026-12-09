-- 2026-12-09k: session page RPCs. Additive, forward-only. Applied via MCP (session_detail_rpcs).
-- get_session_detail / get_session_costs: anon+authenticated. For a NON-ADMIN on a session that is still 'open' all money
-- fields are zeroed (costs_hidden = true) and get_session_costs returns no rows; once finalised everyone sees them.
-- set_member_presence / cancel_session: admin only. Verified in a rolled-back transaction: admin sees totals (250,000,
-- 2 cost rows) on an open session; anon gets hidden=true, zeros, [] shuttle usage, 0 cost rows; a finalised session is
-- visible to anon (240,000, 8 rows = calculate_session_costs); non-admin denied; presence upsert idempotent; foreign
-- interval and unregistered member rejected; cancel only from 'open'.
-- NOTE: direct table/view reads and calculate_session_costs stay executable until the lockdown phase (see
-- docs/db-drift-2026-12-09.md); only then is the hiding enforced for hand-written API calls too.
-- ROLLBACK: DROP FUNCTION is_admin_caller(), get_session_detail(uuid), get_session_costs(uuid), list_session_snapshots(uuid),
--           set_member_presence(uuid,uuid,uuid[],boolean), cancel_session(uuid);
CREATE OR REPLACE FUNCTION public.is_admin_caller()
 RETURNS boolean
 LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp
AS $function$
  SELECT EXISTS (SELECT 1 FROM members WHERE user_id = auth.uid() AND role = 'admin');
$function$;

CREATE OR REPLACE FUNCTION public.get_session_detail(p_session_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp
AS $function$
DECLARE
  v_sum record; v_usage jsonb; v_hide boolean;
BEGIN
  SELECT * INTO v_sum FROM view_session_summary WHERE id = p_session_id;
  IF NOT FOUND THEN RETURN NULL; END IF;
  v_hide := v_sum.status = 'open' AND NOT public.is_admin_caller();
  SELECT COALESCE(shuttle_usage, '[]'::jsonb) INTO v_usage FROM sessions WHERE id = p_session_id;

  RETURN jsonb_build_object(
    'costs_hidden', v_hide,
    'session', jsonb_build_object(
      'id', v_sum.id, 'title', v_sum.title, 'start_time', v_sum.start_time, 'end_time', v_sum.end_time,
      'session_date', v_sum.session_date, 'status', v_sum.status,
      'default_court_count', v_sum.default_court_count,
      'total_registrations', v_sum.total_registrations, 'total_intervals', v_sum.total_intervals,
      'price_per_hour', CASE WHEN v_hide THEN 0 ELSE v_sum.price_per_hour END,
      'court_fee_addon', CASE WHEN v_hide THEN 0 ELSE v_sum.court_fee_addon END,
      'total_court_cost', CASE WHEN v_hide THEN 0 ELSE v_sum.total_court_cost END,
      'shuttle_fee_total', CASE WHEN v_hide THEN 0 ELSE COALESCE(v_sum.shuttle_fee_total, 0) END,
      'total_extra_cost', CASE WHEN v_hide THEN 0 ELSE v_sum.total_extra_cost END,
      'total_collected', CASE WHEN v_hide THEN 0 ELSE v_sum.total_collected END,
      'shuttle_usage', CASE WHEN v_hide THEN '[]'::jsonb ELSE v_usage END),
    'intervals', COALESCE((
      SELECT jsonb_agg(jsonb_build_object('id', si.id, 'session_id', si.session_id, 'idx', si.idx,
               'start_time', si.start_time, 'end_time', si.end_time, 'active_court_count', si.active_court_count,
               'court_cost', CASE WHEN v_hide THEN 0 ELSE si.court_cost END) ORDER BY si.idx)
      FROM session_intervals si WHERE si.session_id = p_session_id), '[]'::jsonb),
    'bookings', COALESCE((
      SELECT jsonb_agg(jsonb_build_object('id', b.id, 'session_id', b.session_id, 'court_name', b.court_name,
               'start_time', b.start_time, 'end_time', b.end_time,
               'price_per_hour', CASE WHEN v_hide THEN 0 ELSE b.price_per_hour END)
               ORDER BY b.court_name, b.start_time)
      FROM session_court_bookings b WHERE b.session_id = p_session_id), '[]'::jsonb),
    'registrations', COALESCE((
      SELECT jsonb_agg(jsonb_build_object('id', r.id, 'session_id', r.session_id, 'member_id', r.member_id,
               'member', jsonb_build_object('id', m.id, 'display_name', m.display_name, 'role', m.role::text,
                                            'is_active', COALESCE(m.is_active, true)))
               ORDER BY lower(m.display_name), r.id)
      FROM session_registrations r JOIN members m ON m.id = r.member_id WHERE r.session_id = p_session_id), '[]'::jsonb),
    'presence', COALESCE((
      SELECT jsonb_agg(jsonb_build_object('member_id', ip.member_id, 'interval_id', ip.interval_id, 'is_present', ip.is_present))
      FROM interval_presence ip JOIN session_intervals si ON si.id = ip.interval_id
      WHERE si.session_id = p_session_id), '[]'::jsonb)
  );
END;
$function$;

CREATE OR REPLACE FUNCTION public.get_session_costs(p_session_id uuid)
 RETURNS TABLE(member_id uuid, display_name text, final_total numeric, total_court_fee numeric, total_shuttle_fee numeric, total_extra_fee numeric, intervals_count integer)
 LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp
AS $function$
BEGIN
  IF EXISTS (SELECT 1 FROM sessions s WHERE s.id = p_session_id AND s.status = 'open') AND NOT public.is_admin_caller() THEN
    RETURN;
  END IF;
  RETURN QUERY SELECT * FROM calculate_session_costs(p_session_id);
END;
$function$;

CREATE OR REPLACE FUNCTION public.list_session_snapshots(p_session_id uuid)
 RETURNS TABLE(id uuid, session_id uuid, member_id uuid, display_name text, final_amount numeric, paid_amount numeric, court_fee_amount numeric, shuttle_fee_amount numeric, extra_fee_amount numeric, status text, payment_code text)
 LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp
AS $function$
  SELECT scs.id, scs.session_id, scs.member_id, m.display_name, scs.final_amount, scs.paid_amount,
         scs.court_fee_amount, scs.shuttle_fee_amount, scs.extra_fee_amount, scs.status::text, scs.payment_code
  FROM session_costs_snapshot scs
  JOIN sessions s ON s.id = scs.session_id AND s.deleted_at IS NULL
  LEFT JOIN members m ON m.id = scs.member_id
  WHERE scs.session_id = p_session_id
  ORDER BY lower(m.display_name), scs.id;
$function$;

CREATE OR REPLACE FUNCTION public.set_member_presence(p_session_id uuid, p_member_id uuid, p_interval_ids uuid[], p_is_present boolean)
 RETURNS void
 LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp
AS $function$
BEGIN
  IF NOT public.is_admin_caller() THEN RAISE EXCEPTION 'Chỉ admin được thực hiện thao tác này'; END IF;
  IF NOT EXISTS (SELECT 1 FROM sessions WHERE id = p_session_id AND status = 'open' AND deleted_at IS NULL) THEN
    RAISE EXCEPTION 'Buổi không ở trạng thái mở';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM session_registrations WHERE session_id = p_session_id AND member_id = p_member_id) THEN
    RAISE EXCEPTION 'Thành viên này chưa đăng ký buổi';
  END IF;
  IF EXISTS (SELECT 1 FROM unnest(p_interval_ids) i WHERE NOT EXISTS
             (SELECT 1 FROM session_intervals si WHERE si.id = i AND si.session_id = p_session_id)) THEN
    RAISE EXCEPTION 'Khung giờ không thuộc buổi này';
  END IF;
  INSERT INTO interval_presence (interval_id, member_id, is_present)
  SELECT i, p_member_id, COALESCE(p_is_present, false) FROM unnest(p_interval_ids) i
  ON CONFLICT (interval_id, member_id) DO UPDATE SET is_present = EXCLUDED.is_present;
END;
$function$;

CREATE OR REPLACE FUNCTION public.cancel_session(p_session_id uuid)
 RETURNS void
 LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp
AS $function$
BEGIN
  IF NOT public.is_admin_caller() THEN RAISE EXCEPTION 'Chỉ admin được thực hiện thao tác này'; END IF;
  UPDATE sessions SET status = 'cancelled' WHERE id = p_session_id AND status = 'open' AND deleted_at IS NULL;
  IF NOT FOUND THEN RAISE EXCEPTION 'Chỉ huỷ được buổi đang mở'; END IF;
END;
$function$;

REVOKE EXECUTE ON FUNCTION public.is_admin_caller() FROM PUBLIC;
REVOKE EXECUTE ON FUNCTION public.get_session_detail(uuid) FROM PUBLIC;
REVOKE EXECUTE ON FUNCTION public.get_session_costs(uuid) FROM PUBLIC;
REVOKE EXECUTE ON FUNCTION public.list_session_snapshots(uuid) FROM PUBLIC;
REVOKE EXECUTE ON FUNCTION public.set_member_presence(uuid,uuid,uuid[],boolean) FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.cancel_session(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.is_admin_caller() TO anon, authenticated;
GRANT EXECUTE ON FUNCTION public.get_session_detail(uuid) TO anon, authenticated;
GRANT EXECUTE ON FUNCTION public.get_session_costs(uuid) TO anon, authenticated;
GRANT EXECUTE ON FUNCTION public.list_session_snapshots(uuid) TO anon, authenticated;
GRANT EXECUTE ON FUNCTION public.set_member_presence(uuid,uuid,uuid[],boolean) TO authenticated;
GRANT EXECUTE ON FUNCTION public.cancel_session(uuid) TO authenticated;
