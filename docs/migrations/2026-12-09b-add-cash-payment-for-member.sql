-- 2026-12-09b: atomic cash payment for one member, oldest debt first.
-- Replaces the client-side loop in CashPaymentModal (one add_manual_payment call per snapshot, partial failure
-- left some snapshots paid and others not, and re-read each row without a lock).
-- Admin only. One transaction: either every allocation is written or none. Caps at the member's total debt.
-- ROLLBACK: DROP FUNCTION public.add_cash_payment_for_member(uuid, numeric, text);
CREATE OR REPLACE FUNCTION public.add_cash_payment_for_member(p_member_id uuid, p_amount numeric, p_note text DEFAULT 'Tiền mặt')
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path = public, pg_temp
AS $function$
DECLARE
    r RECORD;
    v_left NUMERIC;
    v_pay NUMERIC;
    v_allocated NUMERIC := 0;
    v_count INT := 0;
BEGIN
    IF NOT EXISTS (SELECT 1 FROM members WHERE user_id = auth.uid() AND role = 'admin') THEN
        RAISE EXCEPTION 'Chỉ admin được thực hiện thao tác này';
    END IF;
    IF p_member_id IS NULL THEN
        RAISE EXCEPTION 'p_member_id is required';
    END IF;
    IF p_amount IS NULL OR p_amount <= 0 THEN
        RAISE EXCEPTION 'p_amount must be > 0';
    END IF;

    v_left := p_amount;

    FOR r IN
        SELECT scs.id, (scs.final_amount - scs.paid_amount) AS remaining
        FROM session_costs_snapshot scs
        JOIN sessions s ON s.id = scs.session_id AND s.deleted_at IS NULL
        WHERE scs.member_id = p_member_id AND scs.final_amount - scs.paid_amount > 0
        ORDER BY s.start_time ASC, scs.id ASC
        FOR UPDATE OF scs
    LOOP
        EXIT WHEN v_left <= 0;
        v_pay := LEAST(r.remaining, v_left);
        PERFORM add_manual_payment(r.id, v_pay, p_note);
        v_left := v_left - v_pay;
        v_allocated := v_allocated + v_pay;
        v_count := v_count + 1;
    END LOOP;

    RETURN jsonb_build_object('allocated', v_allocated, 'snapshots_paid', v_count, 'unallocated', v_left);
END;
$function$;

REVOKE EXECUTE ON FUNCTION public.add_cash_payment_for_member(uuid, numeric, text) FROM PUBLIC, anon;
GRANT  EXECUTE ON FUNCTION public.add_cash_payment_for_member(uuid, numeric, text) TO authenticated;
