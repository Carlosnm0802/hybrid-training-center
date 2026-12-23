-- SEC-12: se cierra el UPDATE directo en pagos (docs/permisos.md, fila 11).
--
-- El front ya edita solo con public.editar_pago_htc (SEC-11), que exige rol
-- admin y motivo y deja bitácora en public.pagos_ediciones. Desde ahora pagos
-- solo cambia por las RPC security definer (crear_pago_htc*, editar_pago_htc):
-- ningún rol actualiza, inserta ni borra pagos directo.
--
-- Nota: 20261221220201_grants_data_api.sql (SEC-21) dice que el UPDATE de
-- pagos se quitaba en SEC-11. Se quitó aquí, en SEC-12, junto con el cambio de
-- pantalla, para no dejar «Editar pago» roto entre un ticket y otro. La
-- migración vieja no se edita.

drop policy "pagos_update_admin_temporal" on public.pagos;

revoke update on public.pagos from authenticated;
