# MR: UI audit + all data access through RPC (`audit/master-ui` → `master`)

Open: https://github.com/nmphat/bmt-mgmt/pull/new/audit/master-ui

35 commits, one per fix. 567 tests green under default, `TZ=UTC` and `TZ=America/Los_Angeles`; `vue-tsc` clean; 53 DB asserts in `db-tests/19_rpc_layer.test.sql`.

## What changed

**Bugs reported**
- Court editor: renaming/deleting "Sân 1" broke; new courts now take the default court price (and follow it until edited).
- Shuttle fee `+ / –` stepper is one shared 44px `StepperInput`, centred.
- Shuttle types: drag/up-down reorder, disable (history kept), inline edit.
- Create session: quick even-hour chips (16–18, 18–20, 20–22), default 16:00–18:00 on the nearest past Sunday, sticky live summary, blockers listed.
- Every time is shown and entered in ONE timezone (default Asia/Ho_Chi_Minh, admin-editable in Settings).

**Security / correctness**
- Member names rendered as text in payment modals (XSS).
- Cash payment is one atomic RPC; overpayment rejected in the modal and in `add_manual_payment`.
- No prefilled default bank account; bank config lives only in Settings.
- Live costs of open sessions are hidden from non-admins (RPC level, see limits below).
- `/pay` validates its link params; group selection only refers to visible members.
- Auth: fixed the deadlock that hung every request after a token refresh (background tabs); removed the `navigator.locks` bypass.

**Data access**
- Zero `supabase.from(...)` in app code. Members, profile, bank config, extra charges, debts, snapshots, session detail/costs/presence/cancel, session list: all RPC (SECURITY DEFINER, `search_path` pinned, admin checks inside).
- `dataAccess.gate.test` fails on `.from(`/storage outside tests, and on RPCs the app calls that are missing from `docs/sql-export/06_functions.sql`.

**Lists (mobile-first)**
- Sessions: search, status chips, filter by people (OR, searchable multi-select with chips), date range, sort, result count, Load more, all in the URL. Members: search, role chips, sort, Load more.
- Shared: `usePagedList` (newest request wins, failed load-more keeps rows), `MultiSelectCombobox`, `LoadMore`.

**UX/a11y**: PageContainer, wrapping table cells, modal a11y composable (Esc, focus trap), ConfirmDialog instead of `confirm()`, header keyboard menu, `html lang`, 404/forbidden/login redirect, member detail error/empty/back states.

## Database (already applied to production, forward-only, additive)
`docs/migrations/2026-12-09*` (a–m). Each has a rollback note; `docs/sql-export/*` and `docs/context/*` updated. Money parity before/after: 387 snapshots / final 26,805,000 / paid 23,847,000.

Deliberately NOT in this MR (phase 2, after merge + deploy): `DROP POLICY "Auth users full access"`, REVOKE direct table privileges, revoke anon EXECUTE on `calculate_session_costs`, FK indexes, move `pg_trgm` to `extensions`. Doing them first would break the currently deployed app.

## Known limits
- Hiding live costs is enforced in RPCs and UI only; until phase 2, a determined anon user can still read tables directly.
- `SessionDetailView` realtime `.channel(` needs SELECT on its tables, so keep SELECT there when revoking in phase 2.
- No `src/api/*` wrapper layer; the grep/gate test enforces the boundary instead.
- Settings lists (few rows) have no search.

## Verification
Unit/DB tests above. Browser QA (360/390/768/1280): Home, Sessions (+filters, combobox), Members, Pay, Create, Settings, Profile: no horizontal overflow, no console errors; found and fixed the combobox footer hidden under the bottom nav at 360px. Created and cancelled a test session through the UI as admin.

## Deploy order
1. Merge + deploy (migrations already live). 2. Smoke: anon list/pay, admin create/cancel. 3. Phase-2 migration.

🤖 Generated with [Claude Code](https://claude.com/claude-code)
