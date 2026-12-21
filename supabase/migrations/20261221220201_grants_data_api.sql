-- SEC-21: GRANT explícitos para la Data API (matriz en docs/permisos.md).
--
-- - Las tablas de public ya no reciben SELECT/INSERT/UPDATE/DELETE por
--   defecto. Aquí se declaran, para que no dependan del entorno.
-- - revoke all primero: deja el mismo resultado en una BD nueva y en un
--   proyecto que conserve los permisos amplios antiguos (quita también
--   TRUNCATE, REFERENCES, TRIGGER y MAINTAIN).
-- - GRANT dice qué operaciones existen; RLS (SEC-04/05/07) sigue decidiendo
--   qué filas y qué rol. Nadie recibe DELETE. anon no recibe nada.
-- - Cada tabla nueva tiene que declarar sus permisos en su migración.

revoke all on
  public.alumnos,
  public.checkins,
  public.pagos,
  public.usuarios,
  public.planes
from anon, authenticated;

grant select, insert, update on public.alumnos to authenticated;
grant select, insert         on public.checkins to authenticated;
-- TEMPORAL: el update de pagos se quita en SEC-11.
grant select, update         on public.pagos to authenticated;
grant select, insert, update on public.usuarios to authenticated;
grant select, insert, update on public.planes to authenticated;
