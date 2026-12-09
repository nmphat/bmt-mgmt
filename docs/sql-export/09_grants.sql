-- Function-level grants. Supabase exposes every function in the public
-- schema through /rest/v1/rpc, so anything that writes money must be
-- explicitly revoked from anon.
--
-- anon reaches EXECUTE on a newly created function through two independent
-- grants, and both must be revoked or the other one silently keeps anon in:
--   - PostgreSQL grants EXECUTE to PUBLIC on every function by default, and
--     anon is implicitly a member of PUBLIC, so `REVOKE ... FROM anon`
--     alone is a no-op — anon still gets in through PUBLIC.
--   - Supabase's own ALTER DEFAULT PRIVILEGES also grants EXECUTE directly
--     to anon (and authenticated, service_role) on every new function in
--     this schema, so `REVOKE ... FROM PUBLIC` alone is also a no-op here —
--     anon still gets in through its own direct grant.
-- A `DROP` followed by `CREATE` on any of these three functions re-applies
-- Supabase's default privileges from scratch and silently restores anon's
-- access; `CREATE OR REPLACE` preserves the existing ACL and is safe.
-- Whoever recreates one of these functions with DROP/CREATE must re-run
-- this file afterward.

REVOKE EXECUTE ON FUNCTION public.add_manual_payment(uuid, numeric, text) FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.finalize_session(uuid) FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.remove_member_from_session(uuid, uuid) FROM PUBLIC, anon;

GRANT EXECUTE ON FUNCTION public.add_manual_payment(uuid, numeric, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.finalize_session(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.remove_member_from_session(uuid, uuid) TO authenticated;

-- create_group_payment stays callable by anon: guests pay from the home page.
GRANT EXECUTE ON FUNCTION public.create_group_payment(uuid[]) TO anon, authenticated;
-- One round trip for the home page's pay button (list unpaid + create group payment).
REVOKE EXECUTE ON FUNCTION public.create_group_payment_for_members(uuid[]) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.create_group_payment_for_members(uuid[]) TO anon, authenticated;

-- Read-only, safe for guests.
GRANT EXECUTE ON FUNCTION public.check_qr_status(text) TO anon, authenticated;

-- Trigger function; nothing should call it over the REST API.
REVOKE EXECUTE ON FUNCTION public.handle_new_user() FROM PUBLIC, anon, authenticated;
REVOKE EXECUTE ON FUNCTION public.prevent_charge_for_unregistered_member() FROM PUBLIC, anon, authenticated;
REVOKE EXECUTE ON FUNCTION public.prevent_presence_for_unregistered_member() FROM PUBLIC, anon, authenticated;

-- Soft-delete/gc family: SECURITY INVOKER, no admin guard in the body, and
-- not currently exploitable (RLS still blocks anon's DELETEs on
-- session_payments and session_costs_snapshot) -- but their defence should
-- not rest on RLS alone. Not called from any UI yet.
-- gc_soft_deleted_sessions is driven by pg_cron and needs no role grant.
REVOKE EXECUTE ON FUNCTION public.soft_delete_cancelled_session(uuid) FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.soft_delete_cancelled_sessions_bulk(uuid[]) FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.gc_soft_deleted_sessions(interval) FROM PUBLIC, anon;

GRANT EXECUTE ON FUNCTION public.soft_delete_cancelled_session(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.soft_delete_cancelled_sessions_bulk(uuid[]) TO authenticated;

-- refresh_interval_courts: SECURITY DEFINER (writes court_cost to session_intervals).
-- Called by create_session_with_bookings, recreate_session_intervals and
-- trigger_refresh_courts, and by frontend RPC, so authenticated role must retain EXECUTE.
-- anon must be revoked from both PUBLIC and its direct Supabase grant.
REVOKE EXECUTE ON FUNCTION public.refresh_interval_courts(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.refresh_interval_courts(uuid) TO authenticated;

-- set_session_court_bookings: SECURITY DEFINER, admin-only (writes court
-- bookings and refreshes court_cost in the same transaction).
REVOKE EXECUTE ON FUNCTION public.set_session_court_bookings(uuid, jsonb) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.set_session_court_bookings(uuid, jsonb) TO authenticated;

-- set_session_shuttle_usage: SECURITY DEFINER, admin-only (writes the
-- session's shuttle usage breakdown and recomputes shuttle_fee_total in
-- the same transaction).
REVOKE EXECUTE ON FUNCTION public.set_session_shuttle_usage(uuid, jsonb) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.set_session_shuttle_usage(uuid, jsonb) TO authenticated;

-- update_session_details: SECURITY DEFINER, admin-only. Gộp ba lời gọi rời
-- nhau của màn hình sửa buổi (dựng lại interval, ghi sân, cập nhật buổi)
-- vào một transaction duy nhất.
REVOKE EXECUTE ON FUNCTION public.update_session_details(uuid, text, session_status, numeric, timestamptz, timestamptz, jsonb) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.update_session_details(uuid, text, session_status, numeric, timestamptz, timestamptz, jsonb) TO authenticated;

-- create_session_with_bookings: SECURITY DEFINER, admin-only. Đường tạo
-- buổi duy nhất của ứng dụng; route /create-session đã là requiresAdmin.
REVOKE EXECUTE ON FUNCTION public.create_session_with_bookings(text, timestamptz, timestamptz, numeric, numeric, uuid, jsonb, numeric) FROM PUBLIC, anon;
GRANT  EXECUTE ON FUNCTION public.create_session_with_bookings(text, timestamptz, timestamptz, numeric, numeric, uuid, jsonb, numeric) TO authenticated;

-- recreate_session_intervals: SECURITY DEFINER, admin-only. Câu lệnh đầu
-- tiên của nó xóa MỌI dòng interval_presence của buổi.
REVOKE EXECUTE ON FUNCTION public.recreate_session_intervals(uuid, timestamptz, timestamptz) FROM PUBLIC, anon;
GRANT  EXECUTE ON FUNCTION public.recreate_session_intervals(uuid, timestamptz, timestamptz) TO authenticated;

-- add_member_to_session_full_presence / batch_add_members_to_session:
-- SECURITY DEFINER, admin-only. Cả hai ghi session_registrations và
-- interval_presence -- số dòng interval_presence là mẫu số chia tiền, nên
-- một thành viên đã đăng nhập mà gọi được chúng là kéo được hóa đơn của mọi
-- người khác xuống. Trước đây anon giữ EXECUTE qua CẢ HAI đường và chỉ bị
-- RLS chặn, không phải bị chặn ở tầng quyền hàm.
REVOKE EXECUTE ON FUNCTION public.add_member_to_session_full_presence(uuid, uuid) FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.batch_add_members_to_session(uuid, uuid[]) FROM PUBLIC, anon;

GRANT  EXECUTE ON FUNCTION public.add_member_to_session_full_presence(uuid, uuid) TO authenticated;
GRANT  EXECUTE ON FUNCTION public.batch_add_members_to_session(uuid, uuid[]) TO authenticated;

REVOKE EXECUTE ON FUNCTION public.add_session_extra_charge(uuid, uuid, numeric, text) FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.delete_session_extra_charge(uuid) FROM PUBLIC, anon;
GRANT  EXECUTE ON FUNCTION public.add_session_extra_charge(uuid, uuid, numeric, text) TO authenticated;
GRANT  EXECUTE ON FUNCTION public.delete_session_extra_charge(uuid) TO authenticated;
REVOKE EXECUTE ON FUNCTION public.list_session_extra_charges(uuid) FROM PUBLIC;
GRANT  EXECUTE ON FUNCTION public.list_session_extra_charges(uuid) TO anon, authenticated;

REVOKE EXECUTE ON FUNCTION public.add_bank_config(text,text,text,text,boolean) FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.set_active_bank_config(uuid) FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.delete_bank_config(uuid) FROM PUBLIC, anon;
GRANT  EXECUTE ON FUNCTION public.add_bank_config(text,text,text,text,boolean) TO authenticated;
GRANT  EXECUTE ON FUNCTION public.set_active_bank_config(uuid) TO authenticated;
GRANT  EXECUTE ON FUNCTION public.delete_bank_config(uuid) TO authenticated;
REVOKE EXECUTE ON FUNCTION public.list_bank_configs() FROM PUBLIC;
GRANT  EXECUTE ON FUNCTION public.list_bank_configs() TO anon, authenticated;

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

REVOKE EXECUTE ON FUNCTION public.get_member_detail(uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.get_member_detail(uuid) TO anon, authenticated;

REVOKE EXECUTE ON FUNCTION public.list_member_debts(text,int,int) FROM PUBLIC;
REVOKE EXECUTE ON FUNCTION public.get_member_debt(uuid) FROM PUBLIC;
REVOKE EXECUTE ON FUNCTION public.list_unpaid_snapshots(uuid[]) FROM PUBLIC;
REVOKE EXECUTE ON FUNCTION public.get_snapshots_payment_status(uuid[],text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.list_member_debts(text,int,int) TO anon, authenticated;
GRANT EXECUTE ON FUNCTION public.get_member_debt(uuid) TO anon, authenticated;
GRANT EXECUTE ON FUNCTION public.list_unpaid_snapshots(uuid[]) TO anon, authenticated;
GRANT EXECUTE ON FUNCTION public.get_snapshots_payment_status(uuid[],text) TO anon, authenticated;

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

REVOKE EXECUTE ON FUNCTION public.add_cash_payment_for_member(uuid, numeric, text) FROM PUBLIC, anon;
GRANT  EXECUTE ON FUNCTION public.add_cash_payment_for_member(uuid, numeric, text) TO authenticated;





REVOKE EXECUTE ON FUNCTION public.reorder_shuttle_types(uuid[]) FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.upsert_shuttle_type(uuid,text,numeric,integer,boolean) FROM PUBLIC, anon;
GRANT  EXECUTE ON FUNCTION public.reorder_shuttle_types(uuid[]) TO authenticated;
GRANT  EXECUTE ON FUNCTION public.upsert_shuttle_type(uuid,text,numeric,integer,boolean) TO authenticated;
GRANT  EXECUTE ON FUNCTION public.list_shuttle_types() TO anon, authenticated;

REVOKE EXECUTE ON FUNCTION public.set_app_setting(text,text) FROM PUBLIC, anon;
GRANT  EXECUTE ON FUNCTION public.set_app_setting(text,text) TO authenticated;
REVOKE EXECUTE ON FUNCTION public.get_app_settings() FROM PUBLIC;
GRANT  EXECUTE ON FUNCTION public.get_app_settings() TO anon, authenticated;

REVOKE EXECUTE ON FUNCTION public.list_sessions(text,text[],uuid[],date,date,text,integer,integer,text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.list_sessions(text,text[],uuid[],date,date,text,integer,integer,text) TO anon, authenticated;

REVOKE ALL ON public.unmatched_payments FROM anon, authenticated;
REVOKE EXECUTE ON FUNCTION public.count_unmatched_payments() FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.list_unmatched_payments(text) FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.list_unmatched_candidates(uuid) FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.assign_unmatched_payment(uuid,uuid) FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.dismiss_unmatched_payment(uuid) FROM PUBLIC, anon;
GRANT  EXECUTE ON FUNCTION public.count_unmatched_payments() TO authenticated;
GRANT  EXECUTE ON FUNCTION public.list_unmatched_payments(text) TO authenticated;
GRANT  EXECUTE ON FUNCTION public.list_unmatched_candidates(uuid) TO authenticated;
GRANT  EXECUTE ON FUNCTION public.assign_unmatched_payment(uuid,uuid) TO authenticated;
GRANT  EXECUTE ON FUNCTION public.dismiss_unmatched_payment(uuid) TO authenticated;
