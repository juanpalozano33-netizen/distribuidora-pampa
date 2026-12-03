# Post-mortem: stock fantasma

> Extra credit del Proyecto Integrador 3. Formato sin culpables: el objetivo es entender por qué el sistema permitía el problema, no quién lo causó.

| | |
|---|---|
| **Incidente** | El stock del sistema bajaba por pedidos que nunca se despacharon ("stock fantasma") |
| **Severidad** | Alta: el stock que ve ventas no coincide con el del depósito; se ofrece mercadería que no hay, o se deja de vender mercadería que sí hay |
| **Detectado por** | Diferencias entre el stock del sistema y el conteo del depósito, y comercios que reclamaban pedidos que nunca llegaron (enunciado del proyecto) |
| **Sistema afectado** | Workflow original del freelance (`workflows/original/`), canales web y ventas |
| **Estado** | ✅ Corregido en el refactor y verificado con pruebas (T01, T04, T14, T20 y conciliación de stock) |
| **Autor** | Juan Pablo Lozano Rodríguez · 02/12/2026 |

## 1. Resumen

El sistema original descontaba el stock **antes** de confirmar el pedido y antes de los pasos que pueden fallar (remito, avisos, IA). Si cualquiera de esos pasos fallaba, el descuento ya estaba hecho y nada lo devolvía ni avisaba a nadie. El depósito no se enteraba del pedido, la mercadería quedaba en la estantería y el sistema la daba por vendida. Los reenvíos duplicados agravaban el problema (descontaban dos y tres veces) y la falta de validación permitía stock negativo.

## 2. Impacto

Medido al reproducir el incidente con el workflow original y el set de pedidos del curso ([`evidencia/01`](../evidencia/01-corridas-sistema-original.md)), con 8 pedidos enviados:

| Producto | Stock inicial | Stock que dejó el sistema | Stock correcto | Diferencia |
|---|---|---|---|---|
| Lavandina Clásica 1L | 120 | 105 | 115 | **−10** (dos reenvíos del mismo pedido descontados de nuevo) |
| Aceite de Girasol 900ml | 8 | **−12** | 8 (el pedido debía rechazarse) | **−20** y stock negativo |
| Papel Higiénico x4 | 60 | 58 | 58* | 0 en número, pero el depósito nunca recibió el aviso |

\* En los 3 pedidos que el original "confirmó", el aviso de Slack falló sin que nadie lo notara. El descuento quedó hecho y el depósito no preparó nada: es exactamente el stock fantasma.

- 3 de 4 pedidos aceptados descontaron stock sin que el depósito recibiera aviso.
- 5 registros para 4 pedidos distintos.
- 0 alertas: ninguna persona se enteró de nada.

## 3. Línea de tiempo

Las fechas del incidente real no están en el material del proyecto, así que la línea de tiempo es la de la **reproducción controlada** del 02/12/2026, ordenada por número de ejecución de n8n. Cada paso muestra en qué momento se perdió la oportunidad de evitar el daño.

| Ejecución | Qué pasó | Momento crítico |
|---|---|---|
| 354 | Llega `PED-TEST-001` (5 lavandinas) por la web. El sistema **descuenta 120→115** y registra el pedido como `confirmado` | 🔴 El stock baja antes de saber si el pedido va a poder completarse |
| 354 | Slack responde `{"ok":false,"error":"invalid_auth"}` con HTTP 200; n8n lo toma como éxito | 🔴 El depósito no se entera y nadie lo sabe |
| 354 | El remito se emite (`R-20261202-355`) pero el número no se guarda | 🟠 Queda un remito sin vincular al pedido |
| 354 | OpenAI falla y la ejecución se corta | 🟠 El error no avisa a nadie y no devuelve el stock |
| 356 | El formulario reenvía `PED-TEST-001`. **Segundo descuento** (115→110) y segundo registro | 🔴 Sin idempotencia, el reenvío repite el daño |
| 358 | `PED-TEST-002`: 20 aceites con 8 en stock. El sistema descuenta igual: **8→−12** | 🔴 No valida que el stock alcance |
| 361 | `PED-TEST-004`: papel 60→58, aviso fallido otra vez | 🔴 Tercer descuento sin despacho |
| 365 | `PED-TEST-001` llega por la **casilla de ventas**. **Tercer descuento** (110→105) | 🔴 Los dos canales no se conocen |
| — | Fin de la corrida: 0 alertas, 0 registros de error útiles | 🔴 Sin detección: el problema solo aparece cuando el depósito cuenta o el comercio reclama |

## 4. Causa raíz

**Pregunta:** ¿por qué el stock del sistema baja sin que la mercadería salga?

1. **¿Por qué baja?** Porque el descuento ocurre al recibir el pedido, no al confirmarlo.
2. **¿Por qué no se devuelve cuando algo falla después?** Porque el proceso no tiene estados intermedios: el pedido pasa de "recibido" a "confirmado" en un solo paso y no existe forma de saber hasta dónde llegó.
3. **¿Por qué nadie lo nota?** Porque las fallas posteriores son silenciosas: Slack responde HTTP 200 con `ok:false`, varias ramas terminan "en verde" sin hacer nada, no hay log ni alertas.
4. **¿Por qué se multiplica?** Porque un pedido reenviado se procesa como nuevo (sin clave única) y el descuento no valida que el stock alcance.
5. **¿Por qué el diseño lo permitía?** Porque el flujo se construyó para el camino feliz: un solo workflow con ramas en paralelo, sin manejo de errores, sobre tablas que no garantizan operaciones atómicas.

**Causa raíz:** el descuento de stock no estaba atado al estado real del pedido. Se hacía antes de confirmarlo, sin control de duplicados ni de cantidad, y sin un registro que permitiera retomar o detectar los pedidos a medio camino.

**Factores que contribuyeron:** fallas silenciosas de Slack (F-08), ausencia de logging (F-11), ramas en paralelo donde un error corta las demás (F-13) y operaciones no atómicas (F-14). Detalle en el [inventario de fallas](inventario-fallas.md).

## 5. Corrección aplicada

| # | Acción | Dónde | Falla que cierra |
|---|---|---|---|
| 1 | **Confirmar primero y descontar después.** `confirmar_pedido()` decide con el stock real sin tocarlo; `descontar_stock()` solo actúa si el pedido está `confirmado` | Subflujo 6 + migración `001` | F-04 |
| 2 | **Descuento atómico y condicionado:** `update … where stock_actual >= cantidad` y `CHECK (stock_actual >= 0)` | Migración `001` | F-07, F-14 |
| 3 | **Un pedido se registra una sola vez:** `pedido_id` es clave primaria; los reenvíos devuelven `duplicado` sin descontar | Subflujo 4 + `registrar_pedido()` | F-03, F-12 |
| 4 | **Estados explícitos** (`recibido → confirmado → stock_descontado → remito_emitido → notificado`). Cada función revisa el estado antes de actuar | Migraciones `001`/`005` | — |
| 5 | **Completar hacia adelante en vez de devolver.** Si un paso posterior al descuento falla, el pedido queda en `stock_descontado` o `remito_emitido` y el reproceso lo completa cada 15 min, sin repetir pasos (remito con `Idempotency-Key`) | Subflujos 7 y 9 | F-05, F-06 |
| 6 | **Detección:** alerta en `#alertas-pampa` al fallar remito o aviso; alerta cuando un pedido agota 5 reintentos; el resumen de las 8:00 lista los pedidos trabados; historial por pedido en `log_eventos` | Subflujos 11, 12, 13 + migración `005` | F-08, F-11 |
| 7 | **Slack con errores reales:** bot con credencial propia; un `ok:false` es un error y se reintenta | Subflujo 8 | F-08 |

**Decisión de diseño:** después de descontar no se devuelve el stock; se garantiza que el pedido termine. El stock ya descontado corresponde a un pedido confirmado que tiene que salir. Lo que faltaba era asegurarse de que salga y, si no puede, que una persona se entere (runbook §4.2 y §5).

## 6. Verificación

| Prueba | Resultado ([plan de pruebas](plan-de-pruebas.md)) |
|---|---|
| T01 camino feliz | Lavandina 120→115, remito guardado, depósito avisado |
| T02 y T03 reenvío por el mismo canal y por el otro | `duplicado`, **sin** segundo descuento |
| T04 20 aceites con 8 en stock | `422 stock_insuficiente`, aceite **sigue en 8** |
| T14 proveedor de facturación caído | Pedido en `stock_descontado` con alerta `remito_fallo` |
| T20 recuperación | El reproceso programado completa el pedido con **1** solo descuento y **1** solo remito |
| Conciliación final | Los 6 productos cierran exactamente contra los pedidos `notificado` |

## 7. Cómo se detectaría hoy

Si volviera a aparecer un pedido con stock descontado que no avanza:

1. **En minutos:** alerta `remito_fallo` o `aviso_fallo` en `#alertas-pampa`, con el pedido y qué hacer.
2. **Si agota los reintentos:** alerta `reintentos_agotados` (necesita una persona).
3. **Al día siguiente:** el resumen de las 8:00 lo lista en "Requieren atención".
4. **A pedido:** la consulta de pedidos trabados del [runbook](runbook.md) (§3).

## 8. Lecciones y pendientes

- **Lección:** el orden de las operaciones también es una regla de negocio. "Descontar al confirmar" no se puede dejar a la forma en que se dibujó el flujo; ahora está escrito en la base y no depende de n8n.
- **Lección:** un 200 no significa éxito. Hay que leer la respuesta (Slack `ok:false`).
- **Pendiente:** conciliación periódica entre el stock del sistema y el conteo físico del depósito. Hoy el sistema garantiza que *su* stock sea coherente con los pedidos, pero no detecta roturas o pérdidas físicas. Responsable sugerido: Operaciones, mensual.
- **Pendiente:** prueba de carga con pedidos simultáneos del mismo producto. La atomicidad está verificada en SQL, no con carga real (ver README, "Fuera de alcance").
