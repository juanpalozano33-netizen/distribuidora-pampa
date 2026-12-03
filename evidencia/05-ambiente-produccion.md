# Evidencia 05 — Ambiente de producción separado (extra credit)

**Fecha:** 02/12/2026 · **Proyecto:** Supabase `distribuidora-pampa-prod` (`zzhkpistifieaexspoaq`, región `sa-east-1`)

## Qué se hizo

1. Se pausó un proyecto viejo del curso, porque el plan gratuito de Supabase permite 2 proyectos activos. No se borró nada y se puede reactivar desde el panel.
2. Se creó `distribuidora-pampa-prod` y se aplicaron las migraciones comunes **001, 003, 004 y 005**, las mismas que en pruebas y en el mismo orden.
3. **No** se aplicó `supabase/pruebas/002_datos_iniciales.sql` (datos de ejemplo): producción arranca vacía.
4. Se aplicó el script solo para producción `supabase/produccion/900_bloquear_interruptores.sql`.

## Verificación (consultas SQL)

| Control | Pruebas | Producción |
|---|---|---|
| Firma del esquema (md5 de tablas, columnas y tipos) | `95de1908…dca692` | `95de1908…dca692` → **idéntico** |
| Funciones que puede ejecutar `n8n_pampa` | 16 | 16, las mismas |
| Permisos de `n8n_pampa` sobre tablas | 0 | 0 |
| Funciones ejecutables por `anon` | 0 | 0 |
| RLS activo en las 5 tablas | sí | sí |
| Contraseña del rol `n8n_pampa` | definida | **sin definir**: nadie puede conectarse hasta el traspaso |
| Pedidos / comercios / stock | datos de prueba | 0 / 0 / 0 |
| Interruptores `pruebas_fallas` | se pueden encender | `stock_no_responde=false`, `base_no_responde=false`, **bloqueados** |

### Prueba del bloqueo

Intento de encender un interruptor en producción:

```sql
update public.pruebas_fallas set activo = true where clave = 'stock_no_responde';
```

Resultado:

```
ERROR: 23514: new row for relation "pruebas_fallas" violates check constraint
"pruebas_fallas_bloqueado_en_produccion"
```

✅ En producción no se puede simular una falla, ni siquiera por error con un usuario administrador.

### Advisor de seguridad de Supabase

Solo un aviso de nivel INFO, *RLS enabled, no policy*, en las 5 tablas. Es intencional y es igual que en pruebas: nadie accede a las tablas por la API pública y n8n entra solo a través de las funciones.
