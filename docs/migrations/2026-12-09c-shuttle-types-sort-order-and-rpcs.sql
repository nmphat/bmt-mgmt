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
