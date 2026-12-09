-- 2026-12-09j: debt / snapshot read RPCs. Additive, forward-only. Applied via MCP (debt_and_snapshot_read_rpcs).
-- All anon+authenticated (Home, member pages and guest checkout are public). They read finalised snapshots only.
-- Parity verified against the views: 13 debtors, total 2,958,000 identical; search 'ph' 3 = 3; a literal '%' search
-- matches nothing (wildcards are escaped); 41 unpaid snapshot rows = direct query; status poll returns the asked ids.
-- ROLLBACK: DROP FUNCTION list_member_debts(text,int,int), get_member_debt(uuid), list_unpaid_snapshots(uuid[]),
--           get_snapshots_payment_status(uuid[],text);
CREATE OR REPLACE FUNCTION public.list_member_debts(p_search text DEFAULT NULL, p_limit int DEFAULT 20, p_offset int DEFAULT 0)
 RETURNS TABLE(member_id uuid, display_name text, unpaid_session_count bigint, total_debt numeric, total_count bigint)
 LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp
AS $function$
  SELECT v.member_id, v.display_name, v.unpaid_session_count, v.total_debt, count(*) OVER() AS total_count
  FROM view_member_debt_summary v
  WHERE p_search IS NULL OR btrim(p_search) = '' OR v.display_name ILIKE '%' || replace(replace(replace(btrim(p_search), '\', '\\'), '%', '\%'), '_', '\_') || '%'
  ORDER BY v.total_debt DESC, lower(v.display_name), v.member_id
  LIMIT LEAST(GREATEST(COALESCE(p_limit, 20), 1), 100) OFFSET GREATEST(COALESCE(p_offset, 0), 0);
$function$;

CREATE OR REPLACE FUNCTION public.get_member_debt(p_member_id uuid)
 RETURNS TABLE(total_debt numeric, unpaid_session_count bigint)
 LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp
AS $function$
  SELECT COALESCE(sum(scs.final_amount - scs.paid_amount), 0), count(scs.id)
  FROM session_costs_snapshot scs JOIN sessions s ON s.id = scs.session_id
  WHERE scs.member_id = p_member_id AND scs.status <> 'paid' AND s.deleted_at IS NULL;
$function$;

CREATE OR REPLACE FUNCTION public.list_unpaid_snapshots(p_member_ids uuid[])
 RETURNS TABLE(snapshot_id uuid, member_id uuid, member_name text, session_id uuid, session_title text, start_time timestamptz, final_amount numeric, paid_amount numeric, remaining_amount numeric)
 LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp
AS $function$
  SELECT scs.id, scs.member_id, m.display_name, scs.session_id, s.title, s.start_time,
         scs.final_amount, scs.paid_amount, scs.final_amount - scs.paid_amount
  FROM session_costs_snapshot scs
  JOIN sessions s ON s.id = scs.session_id AND s.deleted_at IS NULL
  JOIN members m ON m.id = scs.member_id
  WHERE scs.member_id = ANY(COALESCE(p_member_ids, '{}')) AND scs.status <> 'paid'
    AND scs.final_amount - scs.paid_amount > 0
  ORDER BY s.start_time ASC NULLS LAST, scs.id;
$function$;

CREATE OR REPLACE FUNCTION public.get_snapshots_payment_status(p_snapshot_ids uuid[] DEFAULT NULL, p_payment_code text DEFAULT NULL)
 RETURNS TABLE(id uuid, paid_amount numeric, final_amount numeric, status text)
 LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp
AS $function$
  SELECT scs.id, scs.paid_amount, scs.final_amount, scs.status::text
  FROM session_costs_snapshot scs
  WHERE (p_snapshot_ids IS NOT NULL AND cardinality(p_snapshot_ids) > 0 AND scs.id = ANY(p_snapshot_ids))
     OR ((p_snapshot_ids IS NULL OR cardinality(p_snapshot_ids) = 0) AND p_payment_code IS NOT NULL AND scs.payment_code = p_payment_code);
$function$;

REVOKE EXECUTE ON FUNCTION public.list_member_debts(text,int,int) FROM PUBLIC;
REVOKE EXECUTE ON FUNCTION public.get_member_debt(uuid) FROM PUBLIC;
REVOKE EXECUTE ON FUNCTION public.list_unpaid_snapshots(uuid[]) FROM PUBLIC;
REVOKE EXECUTE ON FUNCTION public.get_snapshots_payment_status(uuid[],text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.list_member_debts(text,int,int) TO anon, authenticated;
GRANT EXECUTE ON FUNCTION public.get_member_debt(uuid) TO anon, authenticated;
GRANT EXECUTE ON FUNCTION public.list_unpaid_snapshots(uuid[]) TO anon, authenticated;
GRANT EXECUTE ON FUNCTION public.get_snapshots_payment_status(uuid[],text) TO anon, authenticated;
