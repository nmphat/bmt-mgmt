-- 2026-12-09: pin search_path on 12 functions. No data change, no function body change. Idempotent.
-- Applied to production via Supabase MCP (migration: lockdown_group_payment_and_function_search_path).
--
-- NOTE: the same migration first REVOKEd anon EXECUTE on create_group_payment(uuid[]). That was WRONG:
-- guests pay from the home page (see sql-export/09_grants.sql), and Home/session/pay routes are public.
-- It was reverted minutes later by migration restore_group_payment_anon_execute (GRANT ... TO anon, authenticated).
-- Final ACL: {postgres, authenticated, service_role, anon}. The advisor warning for anon on this function is accepted.
--
-- BEFORE: advisor function_search_path_mutable x12.  AFTER: 0 of these 12 left.
-- ROLLBACK: ALTER FUNCTION ... RESET search_path.

BEGIN;
ALTER FUNCTION public.check_session_completion() SET search_path = public, pg_temp;
ALTER FUNCTION public.check_qr_status(text) SET search_path = public, pg_temp;
ALTER FUNCTION public.trigger_refresh_courts() SET search_path = public, pg_temp;
ALTER FUNCTION public.get_session_delete_impact(uuid) SET search_path = public, pg_temp;
ALTER FUNCTION public.soft_delete_cancelled_sessions_bulk(uuid[]) SET search_path = public, pg_temp;
ALTER FUNCTION public.soft_delete_cancelled_session(uuid) SET search_path = public, pg_temp;
ALTER FUNCTION public.calculate_session_costs(uuid) SET search_path = public, pg_temp;
ALTER FUNCTION public.prevent_change_on_locked_session() SET search_path = public, pg_temp;
ALTER FUNCTION public.update_updated_at_column() SET search_path = public, pg_temp;
ALTER FUNCTION public.gc_soft_deleted_sessions(interval) SET search_path = public, pg_temp;
ALTER FUNCTION public.prevent_charge_for_unregistered_member() SET search_path = public, pg_temp;
ALTER FUNCTION public.prevent_presence_for_unregistered_member() SET search_path = public, pg_temp;
COMMIT;
