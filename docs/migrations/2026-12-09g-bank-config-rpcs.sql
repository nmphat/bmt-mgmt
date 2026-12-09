-- 2026-12-09g: bank_config RPCs. Additive, forward-only. Applied via MCP (bank_config_rpcs).
-- list: anon+authenticated (the payment page needs the receiving account). add / set_active / delete: admin only,
-- serialised with an advisory lock so exactly one account is active; delete promotes another when the active one goes.
-- Verified in a rolled-back transaction: non-admin denied, blank rejected, two "make active" adds leave one active,
-- set_active works, deleting the active account leaves one active, blank template -> 'compact2'.
-- ROLLBACK: DROP FUNCTION list_bank_configs(), add_bank_config(text,text,text,text,boolean),
--           set_active_bank_config(uuid), delete_bank_config(uuid);
CREATE OR REPLACE FUNCTION public.list_bank_configs()
 RETURNS TABLE(id uuid, bank_id text, account_number text, account_name text, template text, is_active boolean)
 LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp
AS $function$
  SELECT b.id, b.bank_id, b.account_number, b.account_name, COALESCE(b.template, 'compact2'), COALESCE(b.is_active, false)
  FROM bank_config b
  ORDER BY COALESCE(b.is_active, false) DESC, b.bank_id ASC, b.id ASC;
$function$;

CREATE OR REPLACE FUNCTION public.add_bank_config(p_bank_id text, p_account_number text, p_account_name text, p_template text DEFAULT 'compact2', p_make_active boolean DEFAULT false)
 RETURNS uuid
 LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp
AS $function$
DECLARE v_id uuid; v_first boolean;
BEGIN
  IF NOT EXISTS (SELECT 1 FROM members WHERE user_id = auth.uid() AND role = 'admin') THEN
    RAISE EXCEPTION 'Chỉ admin được thực hiện thao tác này';
  END IF;
  IF btrim(COALESCE(p_bank_id,'')) = '' OR btrim(COALESCE(p_account_number,'')) = '' OR btrim(COALESCE(p_account_name,'')) = '' THEN
    RAISE EXCEPTION 'Thiếu mã ngân hàng, số tài khoản hoặc tên tài khoản';
  END IF;
  -- Serialise so two concurrent calls cannot leave two active rows.
  PERFORM pg_advisory_xact_lock(hashtext('bank_config'));
  SELECT NOT EXISTS (SELECT 1 FROM bank_config) INTO v_first;
  IF p_make_active OR v_first THEN UPDATE bank_config SET is_active = false WHERE is_active; END IF;
  INSERT INTO bank_config (bank_id, account_number, account_name, template, is_active)
  VALUES (upper(btrim(p_bank_id)), btrim(p_account_number), btrim(p_account_name),
          COALESCE(NULLIF(btrim(COALESCE(p_template,'')), ''), 'compact2'), (p_make_active OR v_first))
  RETURNING bank_config.id INTO v_id;
  RETURN v_id;
END;
$function$;

CREATE OR REPLACE FUNCTION public.set_active_bank_config(p_id uuid)
 RETURNS void
 LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp
AS $function$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM members WHERE user_id = auth.uid() AND role = 'admin') THEN
    RAISE EXCEPTION 'Chỉ admin được thực hiện thao tác này';
  END IF;
  PERFORM pg_advisory_xact_lock(hashtext('bank_config'));
  IF NOT EXISTS (SELECT 1 FROM bank_config WHERE id = p_id) THEN
    RAISE EXCEPTION 'Không tìm thấy tài khoản ngân hàng: %', p_id;
  END IF;
  UPDATE bank_config SET is_active = (id = p_id);
END;
$function$;

CREATE OR REPLACE FUNCTION public.delete_bank_config(p_id uuid)
 RETURNS void
 LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp
AS $function$
DECLARE v_was_active boolean;
BEGIN
  IF NOT EXISTS (SELECT 1 FROM members WHERE user_id = auth.uid() AND role = 'admin') THEN
    RAISE EXCEPTION 'Chỉ admin được thực hiện thao tác này';
  END IF;
  PERFORM pg_advisory_xact_lock(hashtext('bank_config'));
  DELETE FROM bank_config WHERE id = p_id RETURNING COALESCE(is_active,false) INTO v_was_active;
  IF NOT FOUND THEN RAISE EXCEPTION 'Không tìm thấy tài khoản ngân hàng: %', p_id; END IF;
  -- Keep exactly one active account when any remain.
  IF v_was_active THEN
    UPDATE bank_config SET is_active = true
    WHERE id = (SELECT id FROM bank_config ORDER BY bank_id, id LIMIT 1);
  END IF;
END;
$function$;

REVOKE EXECUTE ON FUNCTION public.add_bank_config(text,text,text,text,boolean) FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.set_active_bank_config(uuid) FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.delete_bank_config(uuid) FROM PUBLIC, anon;
GRANT  EXECUTE ON FUNCTION public.add_bank_config(text,text,text,text,boolean) TO authenticated;
GRANT  EXECUTE ON FUNCTION public.set_active_bank_config(uuid) TO authenticated;
GRANT  EXECUTE ON FUNCTION public.delete_bank_config(uuid) TO authenticated;
REVOKE EXECUTE ON FUNCTION public.list_bank_configs() FROM PUBLIC;
GRANT  EXECUTE ON FUNCTION public.list_bank_configs() TO anon, authenticated;
