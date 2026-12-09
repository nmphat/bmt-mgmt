-- 2026-12-09f: extra-charge RPCs (list / add / delete). Additive, forward-only. Applied via MCP (extra_charge_rpcs).
-- list: SECURITY DEFINER, anon+authenticated, hides the charges of a session that is still 'open' from non-admins.
-- add/delete: admin only. Verified in a rolled-back transaction: non-admin denied, zero amount rejected, unregistered
-- member rejected (trigger), admin sees the new row on an open session, anon does not, delete twice -> error.
-- ROLLBACK: DROP FUNCTION list_session_extra_charges(uuid), add_session_extra_charge(uuid,uuid,numeric,text),
--           delete_session_extra_charge(uuid);
CREATE OR REPLACE FUNCTION public.list_session_extra_charges(p_session_id uuid)
 RETURNS TABLE(id uuid, session_id uuid, member_id uuid, amount numeric, note text, created_at timestamptz, display_name text)
 LANGUAGE sql
 STABLE
 SECURITY DEFINER
 SET search_path = public, pg_temp
AS $function$
  SELECT c.id, c.session_id, c.member_id, c.amount, c.note, c.created_at, m.display_name
  FROM session_extra_charges c
  JOIN sessions s ON s.id = c.session_id AND s.deleted_at IS NULL
  LEFT JOIN members m ON m.id = c.member_id
  WHERE c.session_id = p_session_id
    -- Live costs of a session that is still open are for admins only.
    AND (s.status <> 'open' OR EXISTS (SELECT 1 FROM members a WHERE a.user_id = auth.uid() AND a.role = 'admin'))
  ORDER BY c.created_at ASC, c.id ASC;
$function$;

CREATE OR REPLACE FUNCTION public.add_session_extra_charge(p_session_id uuid, p_member_id uuid, p_amount numeric, p_note text DEFAULT NULL)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path = public, pg_temp
AS $function$
DECLARE v_id uuid;
BEGIN
  IF NOT EXISTS (SELECT 1 FROM members WHERE user_id = auth.uid() AND role = 'admin') THEN
    RAISE EXCEPTION 'Chỉ admin được thực hiện thao tác này';
  END IF;
  IF p_amount IS NULL OR p_amount = 0 THEN RAISE EXCEPTION 'Số tiền phải khác 0'; END IF;
  IF NOT EXISTS (SELECT 1 FROM sessions WHERE id = p_session_id AND deleted_at IS NULL) THEN
    RAISE EXCEPTION 'Không tìm thấy buổi: %', p_session_id;
  END IF;
  -- check_charge_member_registered rejects a member who is not registered for the session.
  INSERT INTO session_extra_charges (session_id, member_id, amount, note)
  VALUES (p_session_id, p_member_id, p_amount, NULLIF(btrim(COALESCE(p_note, '')), ''))
  RETURNING id INTO v_id;
  RETURN v_id;
END;
$function$;

CREATE OR REPLACE FUNCTION public.delete_session_extra_charge(p_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path = public, pg_temp
AS $function$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM members WHERE user_id = auth.uid() AND role = 'admin') THEN
    RAISE EXCEPTION 'Chỉ admin được thực hiện thao tác này';
  END IF;
  DELETE FROM session_extra_charges WHERE id = p_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'Không tìm thấy khoản phụ thu: %', p_id; END IF;
END;
$function$;

REVOKE EXECUTE ON FUNCTION public.add_session_extra_charge(uuid, uuid, numeric, text) FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.delete_session_extra_charge(uuid) FROM PUBLIC, anon;
GRANT  EXECUTE ON FUNCTION public.add_session_extra_charge(uuid, uuid, numeric, text) TO authenticated;
GRANT  EXECUTE ON FUNCTION public.delete_session_extra_charge(uuid) TO authenticated;
REVOKE EXECUTE ON FUNCTION public.list_session_extra_charges(uuid) FROM PUBLIC;
GRANT  EXECUTE ON FUNCTION public.list_session_extra_charges(uuid) TO anon, authenticated;
