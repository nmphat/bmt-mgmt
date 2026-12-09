-- 2026-12-09c: shuttle_types.sort_order + RPCs (list / upsert / reorder). Additive, forward-only.
-- Applied to production via MCP (migration: shuttle_types_sort_order_and_rpcs). Old app code keeps working
-- (it ignores sort_order and still reads/writes the table directly).
-- Backfill: sort_order = position in the previous display order (name ASC), so nothing moves.
-- Verified in a rolled-back transaction: non-admin denied, blank name rejected, reorder applied.
-- ROLLBACK: DROP FUNCTION list_shuttle_types(), upsert_shuttle_type(uuid,text,numeric,integer,boolean),
--           reorder_shuttle_types(uuid[]); ALTER TABLE shuttle_types DROP COLUMN sort_order;
ALTER TABLE public.shuttle_types ADD COLUMN IF NOT EXISTS sort_order integer NOT NULL DEFAULT 0;
WITH ranked AS (
  SELECT id, (row_number() OVER (ORDER BY name ASC, created_at ASC) - 1)::int AS rn FROM public.shuttle_types
)
UPDATE public.shuttle_types t SET sort_order = r.rn FROM ranked r WHERE r.id = t.id AND t.sort_order = 0;

-- list_shuttle_types(): SECURITY INVOKER, SELECT * ... ORDER BY sort_order, name; anon + authenticated.
-- upsert_shuttle_type(p_id, p_name, p_tube_price, p_per_tube, p_is_active): SECURITY DEFINER, admin check,
--   validates name/price/per_tube; p_id NULL inserts at the end.
-- reorder_shuttle_types(p_ids uuid[]): SECURITY DEFINER, admin check, sort_order = position in the array.
-- Full bodies: see docs/sql-export/06_functions.sql.

-- list: SECURITY DEFINER (made so by 2026-12-09l) so it keeps working once direct SELECT on shuttle_types is revoked.
CREATE OR REPLACE FUNCTION public.list_shuttle_types()
 RETURNS SETOF shuttle_types
 LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp
AS $function$
  SELECT * FROM public.shuttle_types ORDER BY sort_order ASC, name ASC;
$function$;

CREATE OR REPLACE FUNCTION public.reorder_shuttle_types(p_ids uuid[])
 RETURNS void
 LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp
AS $function$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM members WHERE user_id = auth.uid() AND role = 'admin') THEN
    RAISE EXCEPTION 'Chỉ admin được thực hiện thao tác này';
  END IF;
  IF p_ids IS NULL THEN RAISE EXCEPTION 'p_ids is required'; END IF;
  UPDATE shuttle_types t SET sort_order = o.ord - 1
  FROM unnest(p_ids) WITH ORDINALITY AS o(id, ord)
  WHERE t.id = o.id;
END;
$function$;

CREATE OR REPLACE FUNCTION public.upsert_shuttle_type(p_id uuid, p_name text, p_tube_price numeric, p_per_tube integer, p_is_active boolean DEFAULT true)
 RETURNS shuttle_types
 LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp
AS $function$
DECLARE v_row public.shuttle_types;
BEGIN
  IF NOT EXISTS (SELECT 1 FROM members WHERE user_id = auth.uid() AND role = 'admin') THEN
    RAISE EXCEPTION 'Chỉ admin được thực hiện thao tác này';
  END IF;
  IF p_name IS NULL OR btrim(p_name) = '' THEN RAISE EXCEPTION 'Tên loại cầu không được để trống'; END IF;
  IF p_tube_price IS NULL OR p_tube_price < 0 THEN RAISE EXCEPTION 'Giá ống cầu không hợp lệ'; END IF;
  IF p_per_tube IS NULL OR p_per_tube <= 0 THEN RAISE EXCEPTION 'Số quả mỗi ống phải lớn hơn 0'; END IF;

  IF p_id IS NULL THEN
    INSERT INTO shuttle_types (name, tube_price, per_tube, is_active, sort_order)
    VALUES (btrim(p_name), p_tube_price, p_per_tube, COALESCE(p_is_active, true),
            COALESCE((SELECT max(sort_order) + 1 FROM shuttle_types), 0))
    RETURNING * INTO v_row;
  ELSE
    UPDATE shuttle_types
       SET name = btrim(p_name), tube_price = p_tube_price, per_tube = p_per_tube, is_active = COALESCE(p_is_active, is_active)
     WHERE id = p_id
    RETURNING * INTO v_row;
    IF NOT FOUND THEN RAISE EXCEPTION 'Không tìm thấy loại cầu: %', p_id; END IF;
  END IF;
  RETURN v_row;
END;
$function$;

REVOKE EXECUTE ON FUNCTION public.reorder_shuttle_types(uuid[]) FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.upsert_shuttle_type(uuid,text,numeric,integer,boolean) FROM PUBLIC, anon;
GRANT  EXECUTE ON FUNCTION public.reorder_shuttle_types(uuid[]) TO authenticated;
GRANT  EXECUTE ON FUNCTION public.upsert_shuttle_type(uuid,text,numeric,integer,boolean) TO authenticated;
GRANT  EXECUTE ON FUNCTION public.list_shuttle_types() TO anon, authenticated;
