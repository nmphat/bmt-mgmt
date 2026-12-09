-- 2026-12-09n: unmatched bank transfers. Additive, forward-only.
-- Problem: sepay-webhook dropped any incoming transfer whose content had no CL/GR code (or an unknown code), and the
-- leftover of an over-paid group QR. Nothing was stored, so the admin could not tell who had paid.
-- Now the webhook (service role) stores them in unmatched_payments; the admin lists, assigns or dismisses them via RPC.
-- Table is closed to anon/authenticated (RLS on, no policy, grants revoked): every read/write goes through the RPCs.
-- ROLLBACK: DROP FUNCTION count_unmatched_payments(), list_unmatched_payments(text), list_unmatched_candidates(uuid),
--           assign_unmatched_payment(uuid,uuid), dismiss_unmatched_payment(uuid); DROP TABLE unmatched_payments;
CREATE TABLE IF NOT EXISTS public.unmatched_payments (
  id uuid PRIMARY KEY DEFAULT uuid_generate_v4(),
  transaction_id text NOT NULL UNIQUE,           -- bank/SePay reference; also the idempotency key for webhook retries
  amount numeric NOT NULL CHECK (amount > 0),
  content text,                                  -- raw transfer content
  reason text NOT NULL CHECK (reason IN ('no_code', 'code_not_found', 'group_overpay')),
  code text,                                     -- CL/GR code found in content, if any
  status text NOT NULL DEFAULT 'open' CHECK (status IN ('open', 'assigned', 'dismissed')),
  assigned_snapshot_id uuid REFERENCES public.session_costs_snapshot(id),
  resolved_at timestamptz,
  created_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS unmatched_payments_status_created_idx ON public.unmatched_payments (status, created_at DESC);
ALTER TABLE public.unmatched_payments ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.unmatched_payments FROM anon, authenticated;

CREATE OR REPLACE FUNCTION public.count_unmatched_payments()
 RETURNS integer
 LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp
AS $function$
BEGIN
  IF NOT public.is_admin_caller() THEN RAISE EXCEPTION 'Chỉ admin được thực hiện thao tác này'; END IF;
  RETURN (SELECT count(*)::int FROM unmatched_payments WHERE status = 'open');
END;
$function$;

CREATE OR REPLACE FUNCTION public.list_unmatched_payments(p_status text DEFAULT 'open')
 RETURNS TABLE(id uuid, amount numeric, content text, reason text, code text, status text, created_at timestamptz,
               resolved_at timestamptz, assigned_member_name text)
 LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp
AS $function$
BEGIN
  IF NOT public.is_admin_caller() THEN RAISE EXCEPTION 'Chỉ admin được thực hiện thao tác này'; END IF;
  RETURN QUERY
  SELECT u.id, u.amount, u.content, u.reason, u.code, u.status, u.created_at, u.resolved_at, m.display_name
  FROM unmatched_payments u
  LEFT JOIN session_costs_snapshot s ON s.id = u.assigned_snapshot_id
  LEFT JOIN members m ON m.id = s.member_id
  WHERE (p_status IS NULL OR u.status = p_status)
  ORDER BY u.created_at DESC
  LIMIT 200;
END;
$function$;

-- Outstanding debts the admin can assign a transfer to. Exact-amount and name-in-content matches come first.
CREATE OR REPLACE FUNCTION public.list_unmatched_candidates(p_id uuid)
 RETURNS TABLE(snapshot_id uuid, member_name text, session_title text, session_start timestamptz, remaining numeric,
               payment_code text, exact_amount boolean, name_hint boolean)
 LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp
AS $function$
DECLARE
  v_amount numeric;
  v_content text;
  v_norm text;
BEGIN
  IF NOT public.is_admin_caller() THEN RAISE EXCEPTION 'Chỉ admin được thực hiện thao tác này'; END IF;
  SELECT u.amount, u.content INTO v_amount, v_content FROM unmatched_payments u WHERE u.id = p_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'Không tìm thấy giao dịch: %', p_id; END IF;
  v_norm := lower(translate(COALESCE(v_content, ''), 'àáạảãâầấậẩẫăằắặẳẵèéẹẻẽêềếệểễìíịỉĩòóọỏõôồốộổỗơờớợởỡùúụủũưừứựửữỳýỵỷỹđ', 'aaaaaaaaaaaaaaaaaeeeeeeeeeeeiiiiiooooooooooooooooouuuuuuuuuuuyyyyyd'));
  RETURN QUERY
  SELECT * FROM (
    SELECT s.id, m.display_name, se.title, se.start_time,
           (s.final_amount - COALESCE(s.paid_amount, 0)) AS remaining,
           s.payment_code,
           ((s.final_amount - COALESCE(s.paid_amount, 0)) = v_amount) AS exact_amount,
           EXISTS (
             SELECT 1
             FROM unnest(string_to_array(lower(translate(m.display_name, 'àáạảãâầấậẩẫăằắặẳẵèéẹẻẽêềếệểễìíịỉĩòóọỏõôồốộổỗơờớợởỡùúụủũưừứựửữỳýỵỷỹđ', 'aaaaaaaaaaaaaaaaaeeeeeeeeeeeiiiiiooooooooooooooooouuuuuuuuuuuyyyyyd')), ' ')) w
             WHERE length(w) >= 3 AND position(w IN v_norm) > 0
           ) AS name_hint
    FROM session_costs_snapshot s
    JOIN members m ON m.id = s.member_id
    JOIN sessions se ON se.id = s.session_id
    WHERE s.status <> 'paid' AND (s.final_amount - COALESCE(s.paid_amount, 0)) > 0
  ) c
  ORDER BY c.exact_amount DESC, c.name_hint DESC, c.start_time DESC
  LIMIT 100;
END;
$function$;

-- Assign an open transfer to a debt. Same bookkeeping as the webhook for a transfer: the payment row keeps the bank's
-- transaction_id, status turns 'paid' within the same 1000đ tolerance check_qr_status uses.
CREATE OR REPLACE FUNCTION public.assign_unmatched_payment(p_id uuid, p_snapshot_id uuid)
 RETURNS void
 LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp
AS $function$
DECLARE
  u unmatched_payments%ROWTYPE;
  v_final numeric;
  v_paid numeric;
  v_new_paid numeric;
BEGIN
  IF NOT public.is_admin_caller() THEN RAISE EXCEPTION 'Chỉ admin được thực hiện thao tác này'; END IF;
  SELECT * INTO u FROM unmatched_payments WHERE id = p_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Không tìm thấy giao dịch: %', p_id; END IF;
  IF u.status <> 'open' THEN RAISE EXCEPTION 'Giao dịch đã được xử lý'; END IF;

  SELECT final_amount, COALESCE(paid_amount, 0) INTO v_final, v_paid
  FROM session_costs_snapshot WHERE id = p_snapshot_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Không tìm thấy khoản nợ: %', p_snapshot_id; END IF;

  INSERT INTO session_payments (snapshot_id, amount, transaction_id, raw_content, payment_method, note)
  VALUES (p_snapshot_id, u.amount, u.transaction_id, u.content, 'transfer', 'Gán thủ công (không khớp mã)');

  v_new_paid := v_paid + u.amount;
  UPDATE session_costs_snapshot
  SET paid_amount = v_new_paid,
      status = CASE WHEN v_new_paid >= v_final - 1000 THEN 'paid'::public.payment_status ELSE 'partial'::public.payment_status END
  WHERE id = p_snapshot_id;

  UPDATE unmatched_payments SET status = 'assigned', assigned_snapshot_id = p_snapshot_id, resolved_at = now() WHERE id = p_id;
END;
$function$;

CREATE OR REPLACE FUNCTION public.dismiss_unmatched_payment(p_id uuid)
 RETURNS void
 LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp
AS $function$
BEGIN
  IF NOT public.is_admin_caller() THEN RAISE EXCEPTION 'Chỉ admin được thực hiện thao tác này'; END IF;
  UPDATE unmatched_payments SET status = 'dismissed', resolved_at = now() WHERE id = p_id AND status = 'open';
  IF NOT FOUND THEN RAISE EXCEPTION 'Giao dịch không còn ở trạng thái chờ xử lý'; END IF;
END;
$function$;

REVOKE ALL ON FUNCTION public.count_unmatched_payments(), public.list_unmatched_payments(text),
  public.list_unmatched_candidates(uuid), public.assign_unmatched_payment(uuid, uuid),
  public.dismiss_unmatched_payment(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.count_unmatched_payments(), public.list_unmatched_payments(text),
  public.list_unmatched_candidates(uuid), public.assign_unmatched_payment(uuid, uuid),
  public.dismiss_unmatched_payment(uuid) TO authenticated;
