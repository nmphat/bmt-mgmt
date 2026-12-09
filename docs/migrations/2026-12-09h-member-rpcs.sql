-- 2026-12-09h: member RPCs. Additive, forward-only. Applied via MCP (member_rpcs + member_rpcs_fix_add_member_ambiguity).
-- list/get: anon+authenticated, never expose user_id. get_my_profile: authenticated (replaces the members read in the auth
-- store). add/update/delete: admin only; names unique case-insensitively; the LAST admin cannot be demoted or deleted.
-- Verified in a rolled-back transaction: non-admin denied, duplicate and bad role rejected, update applied, last admin
-- protected on demote and delete, list returns all members, get_my_profile returns the caller.
-- ROLLBACK: DROP FUNCTION list_members(), get_member(uuid), get_my_profile(), add_member(text,text,boolean),
--           update_member(uuid,text,text,boolean), delete_member(uuid);
CREATE OR REPLACE FUNCTION public.list_members()
 RETURNS TABLE(id uuid, display_name text, role text, is_active boolean, created_at timestamptz, updated_at timestamptz)
 LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp
AS $function$
  SELECT m.id, m.display_name, m.role::text, COALESCE(m.is_active, true), m.created_at, m.updated_at
  FROM members m
  ORDER BY lower(m.display_name), m.id;
$function$;

CREATE OR REPLACE FUNCTION public.get_member(p_id uuid)
 RETURNS TABLE(id uuid, display_name text, role text, is_active boolean, created_at timestamptz, updated_at timestamptz)
 LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp
AS $function$
  SELECT m.id, m.display_name, m.role::text, COALESCE(m.is_active, true), m.created_at, m.updated_at
  FROM members m WHERE m.id = p_id;
$function$;

CREATE OR REPLACE FUNCTION public.get_my_profile()
 RETURNS TABLE(id uuid, role text, display_name text)
 LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp
AS $function$
  SELECT m.id, m.role::text, m.display_name FROM members m WHERE m.user_id = auth.uid() LIMIT 1;
$function$;

CREATE OR REPLACE FUNCTION public.add_member(p_display_name text, p_role text DEFAULT 'member', p_is_active boolean DEFAULT true)
 RETURNS TABLE(id uuid, display_name text, role text, is_active boolean, created_at timestamptz, updated_at timestamptz)
 LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp
AS $function$
#variable_conflict use_column
DECLARE v_name text := btrim(COALESCE(p_display_name,'')); v_id uuid;
BEGIN
  IF NOT EXISTS (SELECT 1 FROM members a WHERE a.user_id = auth.uid() AND a.role = 'admin') THEN
    RAISE EXCEPTION 'Chỉ admin được thực hiện thao tác này';
  END IF;
  IF v_name = '' THEN RAISE EXCEPTION 'Tên không được để trống'; END IF;
  IF p_role NOT IN ('admin','member') THEN RAISE EXCEPTION 'Vai trò không hợp lệ: %', p_role; END IF;
  IF EXISTS (SELECT 1 FROM members x WHERE lower(btrim(x.display_name)) = lower(v_name)) THEN
    RAISE EXCEPTION 'Tên thành viên đã tồn tại';
  END IF;
  INSERT INTO members AS ins (display_name, role, is_active) VALUES (v_name, p_role::user_role, COALESCE(p_is_active, true))
  RETURNING ins.id INTO v_id;
  RETURN QUERY SELECT m.id, m.display_name, m.role::text, COALESCE(m.is_active,true), m.created_at, m.updated_at FROM members m WHERE m.id = v_id;
END;
$function$;

CREATE OR REPLACE FUNCTION public.update_member(p_id uuid, p_display_name text, p_role text, p_is_active boolean)
 RETURNS void
 LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp
AS $function$
DECLARE v_name text := btrim(COALESCE(p_display_name,'')); v_old_role text;
BEGIN
  IF NOT EXISTS (SELECT 1 FROM members WHERE user_id = auth.uid() AND role = 'admin') THEN
    RAISE EXCEPTION 'Chỉ admin được thực hiện thao tác này';
  END IF;
  IF v_name = '' THEN RAISE EXCEPTION 'Tên không được để trống'; END IF;
  IF p_role NOT IN ('admin','member') THEN RAISE EXCEPTION 'Vai trò không hợp lệ: %', p_role; END IF;
  SELECT role::text INTO v_old_role FROM members WHERE id = p_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Không tìm thấy thành viên: %', p_id; END IF;
  IF EXISTS (SELECT 1 FROM members WHERE id <> p_id AND lower(btrim(display_name)) = lower(v_name)) THEN
    RAISE EXCEPTION 'Tên thành viên đã tồn tại';
  END IF;
  IF v_old_role = 'admin' AND p_role <> 'admin'
     AND NOT EXISTS (SELECT 1 FROM members WHERE id <> p_id AND role = 'admin') THEN
    RAISE EXCEPTION 'Không thể bỏ quyền admin cuối cùng';
  END IF;
  UPDATE members SET display_name = v_name, role = p_role::user_role, is_active = COALESCE(p_is_active, true), updated_at = now()
  WHERE id = p_id;
END;
$function$;

CREATE OR REPLACE FUNCTION public.delete_member(p_id uuid)
 RETURNS void
 LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp
AS $function$
DECLARE v_role text;
BEGIN
  IF NOT EXISTS (SELECT 1 FROM members WHERE user_id = auth.uid() AND role = 'admin') THEN
    RAISE EXCEPTION 'Chỉ admin được thực hiện thao tác này';
  END IF;
  SELECT role::text INTO v_role FROM members WHERE id = p_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'Không tìm thấy thành viên: %', p_id; END IF;
  IF v_role = 'admin' AND NOT EXISTS (SELECT 1 FROM members WHERE id <> p_id AND role = 'admin') THEN
    RAISE EXCEPTION 'Không thể xoá admin cuối cùng';
  END IF;
  DELETE FROM members WHERE id = p_id;
END;
$function$;

REVOKE EXECUTE ON FUNCTION public.add_member(text,text,boolean) FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.update_member(uuid,text,text,boolean) FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.delete_member(uuid) FROM PUBLIC, anon;
GRANT  EXECUTE ON FUNCTION public.add_member(text,text,boolean) TO authenticated;
GRANT  EXECUTE ON FUNCTION public.update_member(uuid,text,text,boolean) TO authenticated;
GRANT  EXECUTE ON FUNCTION public.delete_member(uuid) TO authenticated;
REVOKE EXECUTE ON FUNCTION public.list_members() FROM PUBLIC;
REVOKE EXECUTE ON FUNCTION public.get_member(uuid) FROM PUBLIC;
REVOKE EXECUTE ON FUNCTION public.get_my_profile() FROM PUBLIC;
GRANT  EXECUTE ON FUNCTION public.list_members() TO anon, authenticated;
GRANT  EXECUTE ON FUNCTION public.get_member(uuid) TO anon, authenticated;
GRANT  EXECUTE ON FUNCTION public.get_my_profile() TO authenticated;
