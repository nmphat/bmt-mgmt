-- The client reads and writes through RPCs only (see src/__tests__/dataAccess.gate.test.ts). This file pins what each
-- RPC promises: who may call it, what it refuses, and that a non-admin never sees the live cost of an open session.
-- Fixture: session aaaa… is 'open'; admin = 1111…; members A = 2222…, B = 3333… are registered, the admin is not.
BEGIN;

-- Runs p_sql and checks it raises an error whose text contains p_expect.
CREATE FUNCTION assert_raises(p_sql text, p_expect text, p_label text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN
  BEGIN
    EXECUTE p_sql;
  EXCEPTION WHEN OTHERS THEN
    IF position(p_expect in SQLERRM) = 0 THEN
      RAISE EXCEPTION 'FAIL % — expected an error containing "%", got "%"', p_label, p_expect, SQLERRM;
    END IF;
    RAISE NOTICE 'ok   %', p_label;
    RETURN;
  END;
  RAISE EXCEPTION 'FAIL % — no error was raised', p_label;
END;
$$;
GRANT EXECUTE ON FUNCTION assert_raises(text, text, text) TO anon, authenticated;

-- ── Writes: a signed-in non-admin and an anonymous caller are refused ──
SELECT login_as('authenticated', '99999999-9999-9999-9999-999999999999');
SELECT assert_raises($$SELECT add_member('X')$$, 'admin', 'non-admin cannot add a member');
SELECT assert_raises($$SELECT update_member('22222222-2222-2222-2222-222222222222','X','member',true)$$, 'admin', 'non-admin cannot update a member');
SELECT assert_raises($$SELECT delete_member('22222222-2222-2222-2222-222222222222')$$, 'admin', 'non-admin cannot delete a member');
SELECT assert_raises($$SELECT add_bank_config('MB','1','N')$$, 'admin', 'non-admin cannot add a bank');
SELECT assert_raises($$SELECT add_session_extra_charge('aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa','22222222-2222-2222-2222-222222222222',1000,'x')$$, 'admin', 'non-admin cannot add a charge');
SELECT assert_raises($$SELECT set_member_presence('aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa','22222222-2222-2222-2222-222222222222',ARRAY['bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbb1']::uuid[],true)$$, 'admin', 'non-admin cannot change presence');
SELECT assert_raises($$SELECT cancel_session('aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa')$$, 'admin', 'non-admin cannot cancel a session');
SELECT assert_raises($$SELECT set_app_setting('app_timezone','UTC')$$, 'admin', 'non-admin cannot change a setting');
SELECT assert_raises($$SELECT upsert_shuttle_type(NULL,'x',1,1,true)$$, 'admin', 'non-admin cannot add a shuttle type');
RESET ROLE;

-- Anonymous callers cannot even EXECUTE the write RPCs.
SELECT login_as('anon');
SELECT assert_raises($$SELECT add_member('X')$$, 'permission denied', 'anon has no EXECUTE on add_member');
SELECT assert_raises($$SELECT cancel_session('aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa')$$, 'permission denied', 'anon has no EXECUTE on cancel_session');
RESET ROLE;

-- ── Members ──
SELECT login_as('authenticated', '11111111-1111-1111-1111-111111111111');
SELECT assert_raises($$SELECT add_member('  member a ')$$, 'tồn tại', 'duplicate name is refused (case/space-insensitive)');
SELECT assert_raises($$SELECT add_member('Z','root')$$, 'Vai trò', 'unknown role is refused');
SELECT assert_raises($$SELECT update_member('11111111-1111-1111-1111-111111111111','Admin','member',true)$$, 'admin cuối', 'the last admin cannot be demoted');
SELECT assert_raises($$SELECT delete_member('11111111-1111-1111-1111-111111111111')$$, 'admin cuối', 'the last admin cannot be deleted');
SELECT assert_eq((SELECT display_name FROM add_member('  New Person ', 'member', true)), 'New Person', 'add_member trims the name');
SELECT assert_eq((SELECT count(*)::int FROM list_members()), 4, 'list_members returns everyone');
SELECT assert_eq((SELECT display_name FROM get_my_profile()), 'Admin', 'get_my_profile is the caller');
RESET ROLE;
SELECT login_as('anon');
SELECT assert_eq((SELECT count(*)::int FROM list_members()), 4, 'anon can list members');
SELECT assert_eq((SELECT count(*)::int FROM get_my_profile()), 0, 'anon has no profile');
RESET ROLE;

-- ── Bank config: exactly one active account ──
SELECT login_as('authenticated', '11111111-1111-1111-1111-111111111111');
SELECT add_bank_config('mb', '222', 'Second', ' ', true);
SELECT assert_eq((SELECT count(*)::int FROM bank_config WHERE is_active), 1, 'adding an active bank leaves one active');
SELECT assert_eq((SELECT template FROM bank_config WHERE bank_id = 'MB'), 'compact2', 'blank template falls back to compact2');
SELECT set_active_bank_config((SELECT id FROM bank_config WHERE bank_id = 'TPB'));
SELECT assert_eq((SELECT bank_id FROM bank_config WHERE is_active), 'TPB', 'set_active_bank_config switches the active account');
SELECT delete_bank_config((SELECT id FROM bank_config WHERE bank_id = 'TPB'));
SELECT assert_eq((SELECT bank_id FROM bank_config WHERE is_active), 'MB', 'deleting the active account promotes another');
RESET ROLE;
SELECT login_as('anon');
SELECT assert_eq((SELECT count(*)::int FROM list_bank_configs()), 1, 'anon can read the receiving account (payment page)');
RESET ROLE;

-- ── Open session: live costs are for the admin only ──
SELECT login_as('authenticated', '11111111-1111-1111-1111-111111111111');
SELECT add_session_extra_charge('aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa','22222222-2222-2222-2222-222222222222', 12000, '  nước ');
SELECT assert_eq((SELECT count(*)::int FROM list_session_extra_charges('aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa')), 1, 'admin sees the charge on an open session');
SELECT assert_eq((get_session_detail('aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa')->>'costs_hidden')::boolean, false, 'admin: costs not hidden');
SELECT assert_eq((SELECT count(*)::int FROM get_session_costs('aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa')), 2, 'admin sees per-member costs');
SELECT assert_raises($$SELECT add_session_extra_charge('aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa','11111111-1111-1111-1111-111111111111',1000,'x')$$, 'chưa đăng ký', 'a charge for an unregistered member is refused');
SELECT assert_raises($$SELECT add_session_extra_charge('aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa','22222222-2222-2222-2222-222222222222',0,'x')$$, 'khác 0', 'a zero charge is refused');
RESET ROLE;

SELECT login_as('anon');
SELECT assert_eq((get_session_detail('aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa')->>'costs_hidden')::boolean, true, 'anon: costs hidden on an open session');
SELECT assert_eq((get_session_detail('aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa')->'session'->>'total_court_cost')::numeric, 0::numeric, 'anon: total court cost is zeroed');
SELECT assert_eq((get_session_detail('aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa')->'session'->'shuttle_usage'), '[]'::jsonb, 'anon: shuttle usage is hidden');
SELECT assert_eq((SELECT count(*)::int FROM get_session_costs('aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa')), 0, 'anon: no per-member costs on an open session');
SELECT assert_eq((SELECT count(*)::int FROM list_session_extra_charges('aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa')), 0, 'anon: no extra charges on an open session');
SELECT assert_eq(jsonb_array_length(get_session_detail('aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa')->'registrations'), 2, 'anon still sees who is registered');
RESET ROLE;

-- ── Presence ──
SELECT login_as('authenticated', '11111111-1111-1111-1111-111111111111');
SELECT set_member_presence('aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa','33333333-3333-3333-3333-333333333333',ARRAY['bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbb2']::uuid[],true);
SELECT assert_eq((SELECT is_present FROM interval_presence WHERE interval_id='bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbb2' AND member_id='33333333-3333-3333-3333-333333333333'), true, 'presence is set');
SELECT set_member_presence('aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa','33333333-3333-3333-3333-333333333333',ARRAY['bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbb2']::uuid[],false);
SELECT assert_eq((SELECT is_present FROM interval_presence WHERE interval_id='bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbb2' AND member_id='33333333-3333-3333-3333-333333333333'), false, 'presence upsert is idempotent and reversible');
SELECT assert_raises($$SELECT set_member_presence('aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa','33333333-3333-3333-3333-333333333333',ARRAY['00000000-0000-0000-0000-000000000000']::uuid[],true)$$, 'không thuộc', 'an interval of another session is refused');
SELECT assert_raises($$SELECT set_member_presence('aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa','11111111-1111-1111-1111-111111111111',ARRAY['bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbb1']::uuid[],true)$$, 'chưa đăng ký', 'presence for an unregistered member is refused');
RESET ROLE;

-- ── Finalised: costs become visible to everyone; debt reads match the money ──
SELECT finalize_session('aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa');
SELECT login_as('anon');
SELECT assert_eq((get_session_detail('aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa')->>'costs_hidden')::boolean, false, 'anon: finalised session shows costs');
SELECT assert_eq((SELECT count(*)::int FROM get_session_costs('aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa')), 2, 'anon: finalised session shows per-member costs');
SELECT assert_eq((SELECT count(*)::int FROM list_session_snapshots('aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa')), 2, 'anon sees the snapshots');
SELECT assert_eq((SELECT max(total_count)::int FROM list_member_debts(NULL, 1, 0)), 2, 'list_member_debts reports the full count while paging');
SELECT assert_eq((SELECT count(*)::int FROM list_member_debts(NULL, 1, 0)), 1, 'list_member_debts honours the page size');
SELECT assert_eq((SELECT count(*)::int FROM list_member_debts('%', 20, 0)), 0, 'a literal % in the search is not a wildcard');
SELECT assert_eq((SELECT total_debt FROM get_member_debt('22222222-2222-2222-2222-222222222222')), (SELECT final_amount FROM session_costs_snapshot WHERE member_id='22222222-2222-2222-2222-222222222222' LIMIT 1), 'get_member_debt matches the snapshot');
SELECT assert_eq((SELECT count(*)::int FROM list_unpaid_snapshots(ARRAY['22222222-2222-2222-2222-222222222222','33333333-3333-3333-3333-333333333333']::uuid[])), 2, 'list_unpaid_snapshots returns both unpaid rows');
SELECT assert_eq((get_member_detail('22222222-2222-2222-2222-222222222222')->>'total_debt')::numeric, (SELECT total_debt FROM get_member_debt('22222222-2222-2222-2222-222222222222')), 'get_member_detail agrees with get_member_debt');
RESET ROLE;

-- ── Cancel only from open ──
SELECT login_as('authenticated', '11111111-1111-1111-1111-111111111111');
SELECT assert_raises($$SELECT cancel_session('aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa')$$, 'đang mở', 'a finalised session cannot be cancelled');
RESET ROLE;

-- ── Session list: filters, OR over people, Vietnam days, no money, anon sees finalised only ──
SELECT login_as('authenticated', '11111111-1111-1111-1111-111111111111');
SELECT assert_eq((SELECT max(total_count)::int FROM list_sessions()), 1, 'admin lists the one fixture session');
SELECT assert_eq((SELECT max(total_count)::int FROM list_sessions(NULL, NULL, ARRAY['22222222-2222-2222-2222-222222222222']::uuid[])), 1, 'filter by a registered member finds the session');
SELECT assert_eq((SELECT max(total_count)::int FROM list_sessions(NULL, NULL, ARRAY['22222222-2222-2222-2222-222222222222','11111111-1111-1111-1111-111111111111']::uuid[])), 1, 'OR: one matching member is enough, the session is not counted twice');
SELECT assert_eq((SELECT count(*)::int FROM list_sessions(NULL, NULL, ARRAY['11111111-1111-1111-1111-111111111111']::uuid[])), 0, 'filter by a member who is not registered finds nothing');
SELECT assert_eq((SELECT count(*)::int FROM list_sessions(NULL, NULL, NULL, '2026-09-01', '2026-09-01')), 1, 'date range uses the Vietnam day (18:00 VN on 2026-09-01)');
SELECT assert_eq((SELECT count(*)::int FROM list_sessions(NULL, NULL, NULL, '2026-09-02', '2026-09-30')), 0, 'date range excludes other days');
SELECT assert_eq((SELECT count(*)::int FROM list_sessions('zzzz-nothing')), 0, 'search with no match returns nothing');
RESET ROLE;
SELECT login_as('anon');
SELECT assert_eq((SELECT count(*)::int FROM list_sessions()), 1, 'anon sees the session once it is finalised');
SELECT assert_eq((SELECT count(*)::int FROM list_sessions(NULL, ARRAY['open','cancelled'])), 0, 'anon cannot ask for open / cancelled sessions');
RESET ROLE;

-- ── Settings and shuttle types ──
SELECT login_as('authenticated', '11111111-1111-1111-1111-111111111111');
SELECT assert_raises($$SELECT set_app_setting('app_timezone','Mars/Base')$$, 'Múi giờ', 'an unknown time zone is refused');
SELECT assert_raises($$SELECT set_app_setting('other','x')$$, 'không hợp lệ', 'an unknown setting key is refused');
SELECT set_app_setting('app_timezone','Asia/Ho_Chi_Minh');
RESET ROLE;
SELECT login_as('anon');
SELECT assert_eq(get_app_settings()->>'app_timezone', 'Asia/Ho_Chi_Minh', 'anon reads the app time zone');
RESET ROLE;

ROLLBACK;
