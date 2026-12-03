-- =====================================================================
-- SOLO PRODUCCIÓN. Se corre una vez, después de las migraciones 001–005.
-- Las migraciones comunes crean la tabla pruebas_fallas para que el esquema sea
-- idéntico en los dos ambientes (así lo que se probó es lo que corre).
-- En producción, los interruptores quedan apagados de forma permanente:
-- la restricción impide encenderlos, aunque alguien con acceso de administrador lo intente
-- por error. Para volver a encenderlos habría que borrar la restricción a propósito.
-- =====================================================================

update public.pruebas_fallas set activo = false;

alter table public.pruebas_fallas drop constraint if exists pruebas_fallas_bloqueado_en_produccion;
alter table public.pruebas_fallas
  add constraint pruebas_fallas_bloqueado_en_produccion check (activo = false);

comment on table public.pruebas_fallas is
  'PRODUCCIÓN: interruptores de simulación bloqueados (check activo = false). Solo se usan en el ambiente de pruebas.';
