-- 2026-12-09m: list_sessions — the session list with filters, sort and offset paging. Additive, forward-only. Applied via MCP
-- (list_sessions_rpc). Replaces search_sessions_list for the app (the old function stays for the previous deploy).
--  * returns NO money fields: search_sessions_list handed the live cost of open sessions to every caller;
--  * dates are calendar days in p_tz (default Asia/Ho_Chi_Minh), not UTC days;
--  * p_member_ids: a session matches when ANY listed member is registered (OR);
--  * a non-admin only gets waiting_for_payment / done sessions, whatever p_status says.
-- Verified in a rolled-back transaction: admin total 73 = view rows; three busiest members -> 73 distinct sessions (not the
-- sum of their counts); page (5, offset 5) -> 5 of 73; a session starting after 17:00 UTC matches its Vietnam day and not
-- its UTC day; anon gets 66 finalised sessions and 0 for status open/cancelled.
-- ROLLBACK: DROP FUNCTION list_sessions(text,text[],uuid[],date,date,text,integer,integer,text);
CREATE OR REPLACE FUNCTION public.list_sessions(
  p_query text DEFAULT NULL,
  p_status text[] DEFAULT NULL,
  p_member_ids uuid[] DEFAULT NULL,
  p_from date DEFAULT NULL,
  p_to date DEFAULT NULL,
  p_sort text DEFAULT 'status',
  p_limit integer DEFAULT 18,
  p_offset integer DEFAULT 0,
  p_tz text DEFAULT 'Asia/Ho_Chi_Minh')
 RETURNS TABLE(id uuid, title text, start_time timestamptz, end_time timestamptz, session_date date, status text,
               total_registrations bigint, total_intervals bigint, status_rank integer, total_count bigint)
 LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp
AS $function$
DECLARE
  v_query text := nullif(btrim(p_query), '');
  v_limit integer := greatest(1, least(coalesce(p_limit, 18), 100));
  v_offset integer := greatest(coalesce(p_offset, 0), 0);
  v_admin boolean := public.is_admin_caller();
  v_tz text := CASE WHEN EXISTS (SELECT 1 FROM pg_timezone_names WHERE name = p_tz) THEN p_tz ELSE 'Asia/Ho_Chi_Minh' END;
  v_members uuid[] := CASE WHEN coalesce(array_length(p_member_ids, 1), 0) = 0 THEN NULL ELSE p_member_ids END;
BEGIN
  RETURN QUERY
  WITH base AS (
    SELECT s.id, s.title, s.start_time, s.end_time,
           (s.start_time AT TIME ZONE v_tz)::date AS local_date,
           s.status::text AS st,
           (SELECT count(*) FROM session_registrations r WHERE r.session_id = s.id) AS regs,
           (SELECT count(*) FROM session_intervals i WHERE i.session_id = s.id) AS ivs,
           CASE s.status WHEN 'open' THEN 0 WHEN 'waiting_for_payment' THEN 1 WHEN 'done' THEN 2 ELSE 3 END AS rnk
    FROM sessions s
    WHERE s.deleted_at IS NULL
      AND (v_admin OR s.status IN ('waiting_for_payment', 'done'))
      AND (p_status IS NULL OR coalesce(array_length(p_status, 1), 0) = 0 OR s.status::text = ANY (p_status))
      AND (v_query IS NULL OR lower(s.title) LIKE '%' || lower(v_query) || '%' OR similarity(lower(s.title), lower(v_query)) >= 0.2)
      AND (v_members IS NULL OR EXISTS (SELECT 1 FROM session_registrations r WHERE r.session_id = s.id AND r.member_id = ANY (v_members)))
  ), dated AS (
    SELECT * FROM base b
    WHERE (p_from IS NULL OR b.local_date >= p_from) AND (p_to IS NULL OR b.local_date <= p_to)
  )
  SELECT d.id, d.title, d.start_time, d.end_time, d.local_date, d.st, d.regs, d.ivs, d.rnk, count(*) OVER () AS total_count
  FROM dated d
  ORDER BY
    CASE WHEN p_sort = 'status' OR p_sort IS NULL THEN d.rnk END ASC,
    CASE WHEN p_sort = 'oldest' THEN d.start_time END ASC NULLS LAST,
    CASE WHEN p_sort = 'registrations' THEN d.regs END DESC,
    d.start_time DESC NULLS LAST, d.id DESC
  LIMIT v_limit OFFSET v_offset;
END;
$function$;
REVOKE EXECUTE ON FUNCTION public.list_sessions(text,text[],uuid[],date,date,text,integer,integer,text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.list_sessions(text,text[],uuid[],date,date,text,integer,integer,text) TO anon, authenticated;
