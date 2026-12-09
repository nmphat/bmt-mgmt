-- 2026-12-09l: list_shuttle_types becomes SECURITY DEFINER (it was SECURITY INVOKER and relied on the anon SELECT policy,
-- which the lockdown phase removes). Same signature and result. Applied via MCP (list_shuttle_types_security_definer).
-- ROLLBACK: recreate it without SECURITY DEFINER.
CREATE OR REPLACE FUNCTION public.list_shuttle_types()
 RETURNS SETOF shuttle_types
 LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp
AS $function$
  SELECT * FROM public.shuttle_types ORDER BY sort_order ASC, name ASC;
$function$;
