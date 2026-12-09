-- 2026-12-09d: app_settings (key/value) + get_app_settings / set_app_setting. Additive, forward-only.
-- Applied to production via MCP (migration: app_settings_and_rpcs). Table has RLS on and NO policies and no grants:
-- reachable only through the RPCs. get_app_settings: SECURITY DEFINER, anon+authenticated (read-only jsonb).
-- set_app_setting: SECURITY DEFINER, admin check, whitelist of keys (app_timezone), timezone must exist in
-- pg_timezone_names. Seed: app_timezone = 'Asia/Ho_Chi_Minh'.
-- Verified in a rolled-back transaction: non-admin denied, bad tz rejected, unknown key rejected, change applied.
-- ROLLBACK: DROP FUNCTION get_app_settings(), set_app_setting(text,text); DROP TABLE app_settings;

CREATE TABLE IF NOT EXISTS public.app_settings (
  key        text PRIMARY KEY,
  value      text NOT NULL,
  updated_at timestamptz NOT NULL DEFAULT now()
);
ALTER TABLE public.app_settings ENABLE ROW LEVEL SECURITY;  -- no policies, no grants: RPC-only
INSERT INTO public.app_settings (key, value) VALUES ('app_timezone', 'Asia/Ho_Chi_Minh') ON CONFLICT (key) DO NOTHING;

CREATE OR REPLACE FUNCTION public.get_app_settings()
 RETURNS jsonb
 LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp
AS $function$
  SELECT COALESCE(jsonb_object_agg(key, value), '{}'::jsonb) FROM public.app_settings;
$function$;

CREATE OR REPLACE FUNCTION public.set_app_setting(p_key text, p_value text)
 RETURNS void
 LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp
AS $function$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM members WHERE user_id = auth.uid() AND role = 'admin') THEN
    RAISE EXCEPTION 'Chỉ admin được thực hiện thao tác này';
  END IF;
  IF p_key IS NULL OR p_key NOT IN ('app_timezone') THEN
    RAISE EXCEPTION 'Cài đặt không hợp lệ: %', p_key;
  END IF;
  IF p_key = 'app_timezone' AND NOT EXISTS (SELECT 1 FROM pg_timezone_names WHERE name = p_value) THEN
    RAISE EXCEPTION 'Múi giờ không hợp lệ: %', p_value;
  END IF;
  INSERT INTO app_settings (key, value, updated_at) VALUES (p_key, p_value, now())
  ON CONFLICT (key) DO UPDATE SET value = EXCLUDED.value, updated_at = now();
END;
$function$;

REVOKE EXECUTE ON FUNCTION public.set_app_setting(text,text) FROM PUBLIC, anon;
GRANT  EXECUTE ON FUNCTION public.set_app_setting(text,text) TO authenticated;
REVOKE EXECUTE ON FUNCTION public.get_app_settings() FROM PUBLIC;
GRANT  EXECUTE ON FUNCTION public.get_app_settings() TO anon, authenticated;
