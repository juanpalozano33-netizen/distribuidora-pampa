# Evidencia 02 — Conexión n8n → Supabase con rol de permisos mínimos

**Fecha:** 2026-12-02 · **Ejecución n8n:** 373 (workflow temporal `Pampa - Prueba de conexion Supabase`)

| Prueba | Resultado |
|---|---|
| Conectarse con la credencial `Supabase Pampa (rol n8n_pampa)` | ✅ Conectó como `current_user = n8n_pampa` |
| Ejecutar una función del proceso (`verificar_comercio('C-001')`) | ✅ `existe: true, activo: true` |
| Leer una tabla directamente (`select * from pedidos`) | ✅ **Denegado**: `permission denied for table pedidos` |

## Configuración de la conexión

- Vía **Session pooler** de Supabase (`aws-1-sa-east-1.pooler.supabase.com:5432`), IPv4.
- **SSL `require` + certificado CA de Supabase cargado**: la conexión va cifrada **y** se verifica la identidad
  del servidor. No se usa "Ignore SSL Issues".
- Máximo de 5 conexiones simultáneas (plan gratuito).
- La contraseña del rol la definió el responsable en el SQL Editor de Supabase. No está en el repositorio ni en
  el workflow, y no se compartió por chat.

## Incidentes durante la configuración (útiles para el runbook)

1. `self-signed certificate in certificate chain`: n8n no confiaba en el certificado de Supabase.
   **Solución:** descargar el certificado CA (Database → Settings → SSL Configuration) y pegarlo en el campo
   *CA Certificate* de la credencial.
2. `password authentication failed for user "n8n_pampa"` (dos veces): la contraseña guardada en n8n no
   coincidía con la de la base, por un caracter invisible al copiar. **Solución:** contraseña solo
   alfanumérica, copiada con doble clic, y credencial recreada de cero.
3. Después de cambiar la contraseña varias veces seguidas, el pooler de Supabase quedó 1–2 minutos con la
   contraseña anterior en caché (`DbHandler: Auth error` en los logs de Supavisor).
   **Solución:** esperar y reintentar.
