# Distribuidora Pampa — Sistema de pedidos refactorizado

Proyecto Integrador – Módulo 3 (Henry). Autor: Juan Pablo Lozano Rodríguez.

> **Pregunta de Rubén Ledesma (jefe de Operaciones):** "Si el lunes que viene esto falla, ¿yo me entero y sé qué hacer?"
> **Respuesta:** sí. Cada falla llega a `#alertas-pampa` con *qué pasó, qué impacto tiene y qué hacer*, con link a la ejecución; todos los días a las 8:00 llega un resumen; y el [runbook](docs/runbook.md) explica cada caso sin conocimientos técnicos.

![Arquitectura antes y después](docs/arquitectura.png)

---

## 1. Qué hace

Recibe los pedidos de ~400 comercios por dos canales (formulario web y casilla de ventas) y, para cada uno:

1. Verifica la clave del emisor y valida los datos y el comercio.
2. Lo registra **una sola vez** (si llega repetido responde "duplicado" y no hace nada más).
3. Sugiere una prioridad leyendo las observaciones con IA, **protegida contra prompt injection**.
4. Consulta el stock (con reintentos) y **confirma el pedido antes de descontar** el stock. Si no alcanza, lo rechaza entero y avisa a ventas.
5. Pide el remito al proveedor de facturación (con reintentos y clave de idempotencia).
6. Avisa al depósito y a ventas por Slack.
7. Responde al emisor el resultado real (`200` aceptado/duplicado, `202` en proceso, `422` rechazado, `500` error).

Si algo falla en el camino, el pedido **no se pierde**: queda en un estado conocido, se reintenta solo cada 15 minutos (hasta 5 veces) y se avisa a una persona.

## 2. Qué se corrigió

Las 18 fallas del sistema original están en [`docs/inventario-fallas.md`](docs/inventario-fallas.md). Las críticas y altas:

| Falla del original | Cómo quedó |
|---|---|
| F-01 Credenciales escritas dentro de 8 nodos | Todas en credenciales de n8n; los JSON exportados no contienen secretos |
| F-02 Webhooks sin autenticación | Header `X-Pampa-Token` obligatorio (sin clave o con clave falsa: `403`) |
| F-03 Sin idempotencia: reenvíos duplicaban pedidos y descuentos | `pedido_id` es clave primaria; registro con `on conflict`; remito con `Idempotency-Key` |
| F-04 Stock descontado antes de confirmar | Orden fijo: confirmar → descontar (función atómica, `CHECK stock_actual >= 0`) |
| F-05 Pérdidas silenciosas | Cada salida tiene respuesta, estado en la base y, si corresponde, alerta |
| F-06 Sin manejo de errores | Reintentos con backoff 2/4/8 s, cola de reproceso, workflow de captura de errores |
| F-07 No validaba que el stock alcanzara | Regla de negocio: stock insuficiente → pedido rechazado entero y aviso a ventas |
| F-08 Fallas registradas como éxito (Slack `ok:false`) | Bot de Slack con errores reales + reintentos; el pedido solo pasa a `notificado` si el aviso salió |
| F-09 IA expuesta a entrada hostil | 4 barreras: filtro, delimitador aleatorio, salida JSON acotada, validación de la respuesta |
| F-10 Corría en la cuenta del freelance | Plan de traspaso a cuentas de Pampa ([`infraestructura.md`](docs/infraestructura.md) §6) |
| F-11 Sin logging | Historial automático por trigger en `log_eventos` (sin observaciones ni datos personales) |

Evidencia: 20/20 pruebas pasadas con conciliación final de stock ([`docs/plan-de-pruebas.md`](docs/plan-de-pruebas.md)) y corridas documentadas en [`/evidencia`](evidencia).

## 3. Estructura del repositorio

```
workflows/original/     JSON original, sin modificar (sha256 2d7c0e24…a1aa20, release y tag v0-original)
workflows/refactor/     JSON de los 13 subflujos + simulador de facturación (sin secretos)
supabase/migrations/    001, 003–005: esquema común a pruebas y producción
supabase/pruebas/       002: datos de ejemplo del curso (solo pruebas)
supabase/produccion/    900: bloqueo de interruptores de simulación (solo producción)
docs/                   diagnóstico, inventario de fallas, auditoría de seguridad, plan de pruebas,
                        infraestructura, modelo de costos (.xlsx), runbook, arquitectura.png
evidencia/              corridas del original y del refactor, con números de ejecución, y capturas/ de Slack, n8n y Supabase
dataset/                material del curso (pedidos de prueba)
.env.example            nombres de todas las variables/secretos (sin valores)
```

| Workflow | Archivo | Qué hace | Disparador |
|---|---|---|---|
| 1 Entrada de pedidos | `01-entrada-pedidos.json` | Webhooks web y ventas con clave; responde el resultado | Webhook |
| 2 Orquestador | `02-orquestador.json` | Llama a los pasos en orden y decide el estado | Subflujo |
| 3 Validar | `03-validar-pedido.json` | Formato y comercio activo | Subflujo |
| 4 Registrar | `04-registrar-pedido.json` | Registro único (anti-duplicados) | Subflujo |
| 5 Consultar stock | `05-consultar-stock.json` | Reintentos 2/4/8 s; si sigue caído, a la cola | Subflujo |
| 6 Confirmar y descontar | `06-confirmar-y-descontar.json` | Confirma y recién ahí descuenta | Subflujo |
| 7 Emitir remito | `07-emitir-remito.json` | Proveedor de facturación con `Idempotency-Key` | Subflujo |
| 8 Notificar | `08-notificar.json` | Slack a depósito y ventas | Subflujo |
| 9 Reprocesar | `09-reprocesar-pendientes.json` | Retoma pedidos en cola o trabados | Cada 15 min + manual |
| 10 Prioridad IA | `10-clasificar-prioridad-ia.json` | gpt-4o-mini con 4 barreras; nunca frena el pedido | Subflujo |
| 11 Enviar alerta | `11-enviar-alerta.json` | `#alertas-pampa`, accionable, anti-repetición | Subflujo |
| 12 Capturar errores | `12-capturar-errores.json` | Red de seguridad (Error Trigger) | Error de cualquier workflow |
| 13 Resumen diario | `13-resumen-diario.json` | Resumen para Operaciones | 8:00 (Buenos Aires) |
| Simulador facturación | `00-simulador-facturacion.json` | Reemplaza al proveedor real en pruebas | Webhook |

Toda la lógica de negocio crítica (registro único, confirmación, descuento atómico, cola, alertas) vive en **funciones SQL** de Supabase, y n8n solo puede ejecutarlas: el rol `n8n_pampa` no tiene permisos sobre las tablas.

## 4. Setup (instalación desde cero)

Requisitos: cuenta n8n Cloud (plan Pro) y proyecto Supabase (plan Pro), ambos a nombre de la empresa; workspace de Slack; cuenta de OpenAI con límite de gasto.

1. **Base de datos.** En Supabase → SQL Editor, correr en orden `supabase/migrations/001`, `003`, `004` y `005`. Después, según el ambiente: en **pruebas** `supabase/pruebas/002_datos_iniciales.sql`; en **producción** `supabase/produccion/900_bloquear_interruptores.sql` y la carga del catálogo real ([`docs/ambientes.md`](docs/ambientes.md)). Por último, definir la contraseña del rol de n8n (no se guarda en ningún archivo):
   ```sql
   alter role n8n_pampa with password '<clave-larga-al-azar>';
   ```
2. **Slack.** Crear una app con un solo permiso (`chat:write`), instalarla y invitar el bot a `#deposito-pampa`, `#ventas-pampa` y `#alertas-pampa`.
3. **Credenciales en n8n.** Crear las 5 credenciales que lista [`.env.example`](.env.example), con esos mismos nombres. En la de Slack, restringir el dominio a `slack.com`.
4. **Importar workflows** (n8n → *Import from file*) de `workflows/refactor/`. Al importar, n8n asigna IDs nuevos, así que hay que:
   - en cada nodo *Execute Workflow*, volver a elegir el subflujo de la lista;
   - en *Settings* de cada subflujo, actualizar *"This workflow can be called by"* con los IDs nuevos del 2 (y del 1, 9 y 12 para el 11);
   - en *Settings* de 1, 2, 9 y 13, elegir **12 Capturar errores** como *Error workflow*;
   - reemplazar la URL de la instancia de desarrollo (`juanpalozano23.app.n8n.cloud`) por la de producción en los links de alerta (1, 2, 9) y la URL del proveedor real en el nodo *Pedir remito al proveedor* (7).
5. **Publicar de abajo hacia arriba:** 11, 10, 8, 7, 6, 5, 4, 3 → 2 → 12, 9, 13 → por último **1 Entrada** (n8n no deja publicar un workflow que llama a un subflujo sin publicar).
6. **Probar** con los casos T01, T03, T05 y T12 del [plan de pruebas](docs/plan-de-pruebas.md) y conciliar el stock.
7. **Conectar los canales:** cargar la URL del webhook y la clave `X-Pampa-Token` en el formulario web y en la casilla de ventas.

## 5. Decisiones de diseño

| Decisión | Alternativa descartada | Por qué |
|---|---|---|
| Subflujos con una responsabilidad cada uno, un orquestador | Un solo workflow (como el original) | Cada paso se prueba y se reintenta por separado; no hay nodos duplicados por canal; los subflujos no consumen cuota de ejecuciones |
| Supabase (PostgreSQL) con funciones SQL | Google Sheets / n8n Data Tables | Transacciones, stock nunca negativo, clave primaria para idempotencia y un usuario con permisos mínimos |
| Estados explícitos del pedido (`recibido → confirmado → stock_descontado → remito_emitido → notificado`, o `rechazado` / `pendiente_reintento`) | Un solo "confirmado" | El reproceso sabe desde dónde retomar sin repetir pasos |
| Stock insuficiente = rechazar el pedido entero | Entrega parcial | Decisión de negocio acordada; más simple de explicar al comercio |
| Reintento inmediato con backoff + cola cada 15 min (máx. 5) | Reintentar indefinidamente | Caídas cortas se resuelven solas; las largas no saturan y terminan en una persona |
| La IA solo sugiere prioridad y nunca frena un pedido | IA en el camino crítico | Si OpenAI falla o la entrada es hostil, el pedido sigue con prioridad `media` y "revisar a mano" |
| Alertas con anti-repetición de 15 min y sin datos personales | Una alerta por cada error | Evita que el canal se llene y que se ignoren las alertas |

Seguridad en detalle: [`docs/auditoria-seguridad.md`](docs/auditoria-seguridad.md).

## 6. Dónde corre y cuánto cuesta

**n8n Cloud Pro (pago anual) + Supabase Pro**, en cuentas de Pampa. Estimación: **~USD 80 por mes** (~USD 0,02 por pedido) con ~115 pedidos por día. OpenAI cuesta menos de USD 1 al mes y Slack es gratuito.

- Starter no alcanza: el sistema usa ~6.500 ejecuciones por mes (~7.900 con margen) y Starter incluye 2.500.
- Pro alcanza hasta ~170 pedidos por día. Por encima de eso conviene n8n Community en servidor propio (hoja *Punto de quiebre*).
- Opciones descartadas, plan de traspaso desde la cuenta de desarrollo y configuración de producción: [`docs/infraestructura.md`](docs/infraestructura.md). Supuestos y cálculos editables: [`docs/modelo-costos.xlsx`](docs/modelo-costos.xlsx).

## 7. Fuera de alcance

- **Slack caído:** si Slack no responde, el pedido queda en `remito_emitido` y se reintenta, pero la alerta y el resumen diario tampoco llegan (salen por el mismo Slack). Lo que queda es la consulta de pedidos trabados del runbook (§3) y el registro en la base; un segundo canal de alertas (email) queda como mejora.
- **Concurrencia real:** el descuento de stock es atómico en la base, pero no se hicieron pruebas de carga con pedidos simultáneos.
- **Proveedor de facturación real:** se usó un simulador; falta validar el contrato real (formato de respuesta, idempotencia del lado del proveedor).
- **Prompt injection:** las 4 barreras reducen el riesgo pero no lo eliminan; por eso la IA no decide nada crítico (ver auditoría, "Qué NO cubre").
- **Alta y edición de comercios y productos:** se hacen directamente en la base; no hay interfaz.

## 8. Extra credit

| Consigna | Entregable |
|---|---|
| Ambiente de pruebas separado, con datos propios y proceso para promover cambios | [`docs/ambientes.md`](docs/ambientes.md): dos proyectos Supabase con el mismo esquema (pruebas con datos de ejemplo; producción vacía y con los interruptores de simulación bloqueados), separación de credenciales y proceso de promoción y vuelta atrás. Verificación en [`evidencia/05`](evidencia/05-ambiente-produccion.md). La instancia n8n de producción se crea con la cuenta de Pampa en el traspaso |
| Post-mortem de un incidente histórico | [`docs/post-mortem-stock-fantasma.md`](docs/post-mortem-stock-fantasma.md): línea de tiempo (reproducción con el original), 5 porqués, corrección aplicada y verificación |
| Comparativa de costo entre dos infraestructuras con punto de quiebre | Hoja *Punto de quiebre* de [`docs/modelo-costos.xlsx`](docs/modelo-costos.xlsx) e [`infraestructura.md`](docs/infraestructura.md) §5: n8n Cloud Pro vs. n8n Community en servidor propio; conviene migrar a partir de ~170 pedidos/día |

## 9. Operación

El [runbook](docs/runbook.md) es para Operaciones: qué mirar cada día, qué significa cada alerta, cómo rastrear un pedido, fallas frecuentes, cómo reintentar a mano y a quién escalar. Responsable técnico: Juan Pablo Lozano Rodríguez.

### Notas de la instancia de desarrollo

- Para validar el runbook con otra persona (opcional en la consigna) está la guía [`docs/handoff-cruzado.md`](docs/handoff-cruzado.md).
- Los workflows de prueba temporales están archivados; se conserva sin publicar `Pampa | Plan de pruebas (ejecutable)` para pruebas de regresión.
- Se conserva sin publicar la copia del original usada en el diagnóstico (solo se cambiaron IDs de tablas y la URL del simulador).
- Ningún workflow de Pampa usa la credencial anterior "Slack account" (la referencia sobrante del subflujo 8 se quitó y se verificó con un pedido de prueba, ver `evidencia/06`). Esa credencial **no se borra**: la usan otros proyectos del curso en la misma instancia.
