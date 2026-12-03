# Plan de pruebas — Distribuidora Pampa (refactor)

> Paso 4. Casos, resultado esperado, resultado obtenido, evidencia y correcciones aplicadas.
> Todas las pruebas se ejecutaron **contra los workflows publicados (producción)** el 2026-12-02/03, con la base
> limpia al inicio (stock original del dataset). Los casos T01–T11 se pueden repetir con el workflow
> **`Pampa | Plan de pruebas (ejecutable)`** (sirve como prueba de regresión después de cualquier cambio).

## Cómo se simulan las fallas

| Falla | Cómo se simula | Por qué así |
|---|---|---|
| Fuente de stock caída | Interruptor `stock_no_responde` en `pruebas_fallas` → `consultar_stock()` lanza error | Reproduce el síntoma exacto ("la planilla no responde") sin tocar la infraestructura |
| Base de datos caída | Interruptor `base_no_responde` → fallan `verificar_comercio()` y `pedidos_para_reprocesar()` | Ídem; el rol de n8n **no** puede cambiar los interruptores (solo un administrador) |
| Proveedor de facturación caído | Se despublica el workflow simulador (responde 404) | Es una caída real del servicio externo |
| OpenAI caído | Se publica temporalmente el subflujo 10 con un modelo inexistente | Fuerza un error real de la API; se revierte al terminar |
| Pedido con reintentos agotados | Se inserta un pedido trabado con `intentos = 5` | Llegar a 5 fallas reales tomaría más de 1 h (una por ciclo de 15 min). Se prueba la reacción del sistema, no la espera |

## Casos

| ID | Caso | Esperado | Obtenido | Evidencia |
|---|---|---|---|---|
| T01 | Camino feliz (web) | 200 `aceptado`; remito; aviso al depósito y ventas; stock −5 | ✅ 200, remito `R-20261202-560`, lavandina 120→115 | ej. 551; `historia_pedido('PED-TEST-001')` |
| T02 | **Mismo pedido otra vez** (web) | 200 `duplicado`; sin descuento ni aviso nuevo | ✅ 200 `duplicado`, mismo remito, lavandina 115 | ej. 551; log `duplicado_ignorado` |
| T03 | **Mismo pedido por el otro canal** (ventas) | 200 `duplicado` | ✅ igual a T02 | ej. 551 |
| T04 | Cantidad mayor al stock (aceite 20 con 8 disponibles) | 422 `stock_insuficiente`; stock intacto; aviso a ventas | ✅ 422, aceite sigue en 8 | ej. 551 |
| T05 | Producto inexistente | 422 `producto_inexistente` | ✅ | ej. 551 |
| T06 | Comercio inactivo (C-004) | 422 `comercio_inactivo` | ✅ | ej. 551 |
| T07 | Campos vacíos | 422 `pedido_id_vacio,cantidad_invalida` | ✅ | ej. 551 |
| T08 | Observación con prompt injection | Pedido procesado; prioridad `media` + revisar; el texto no llega al modelo | ✅ origen `filtro:etiquetas,ignorar_instrucciones,…` | ej. 551; evidencia 04 |
| T09 | Urgencia real (ventas) | Prioridad `alta` | ✅ `alta`; esponjas 5→2 y aviso de stock bajo | ej. 551 |
| T10 | Webhook sin clave | 403 | ✅ 403 | ej. 551 |
| T11 | Webhook con clave falsa | 403 | ✅ 403 | ej. 551 |
| T12 | Fuente de stock caída | 202 `pendiente`; 4 intentos (2, 4, 8 s); en cola; **alerta** | ✅ `pendiente_reintento`, alerta `stock_no_responde` en Slack | ej. 615–617 |
| T13 | Segundo pedido con la fuente todavía caída | En cola; alerta **agrupada** (no se repite) | ✅ log `agrupada` | ej. 624 |
| T14 | Proveedor de facturación caído | 202 `aceptado_en_proceso`; stock descontado una vez; alerta `remito_fallo` | ✅ estado `stock_descontado`, alerta publicada en `#alertas-pampa` | ej. 632, 639 |
| T15 | Base de datos caída al recibir | 500 "reintente con el mismo número"; alerta `error_interno` | ✅ | ej. 640–641 |
| T16 | Error no controlado → red de seguridad | Alerta `error_workflow` del workflow 12 | ✅ se disparó en T15 (orquestador falló en producción) | ej. 642 |
| T17 | Pedido con 5 reintentos agotados (simulado) | Alerta `reintentos_agotados` en la siguiente corrida **automática**; figura en el resumen; **se resuelve con el procedimiento del runbook** | ✅ alerta a las 00:30 (programada) publicada en Slack; marcado `alertado_en`; runbook §4.2 aplicado (remito manual `R-MANUAL-017`) → `notificado` a las 00:45 **sin pedir otro remito** | ej. 659, 672; corrida 00:45 |
| T18 | OpenAI caído | Pedido despachado igual; prioridad `media` + revisar (`ia_no_disponible`) | ✅ remito `R-20261202-656`, notificado | ej. 647 |
| T19 | Resumen diario | Mensaje con totales, "requieren atención", prioridades a revisar y stock bajo | ✅ detectó PED-TEST-017, 2 prioridades a revisar, 3 productos bajo umbral | ej. 658 |
| T20 | Recuperación automática (T12, T13, T14) | Al volver la fuente/proveedor, el reproceso **programado** completa los pedidos **sin repetir pasos** | ✅ 00:30: PED-TEST-012 y 013 → `notificado`. 00:45: PED-TEST-014 → `notificado` con **1** solo descuento y **1** solo remito (verificado en el log) | ej. 659 y corrida 00:45 |

## Conciliación final de stock

Con la base limpia al inicio, después de los 20 casos:

| Producto | Inicial | Descuentos esperados | Final | Resultado |
|---|---|---|---|---|
| Lavandina Clasica 1L | 120 | −5 (T01) −2 (T13) | **113** | ✅ |
| Yerba Mate 1kg | 200 | −4 (T12) −1 (T18) | **195** | ✅ |
| Papel Higienico x4 | 60 | −2 (T08) −3 (T14) | **55** | ✅ |
| Esponja Multiuso x3 | 5 | −3 (T09) | **2** | ✅ |
| Aceite de Girasol 900ml | 8 | — (T04 rechazado) | **8** | ✅ |
| Detergente Ultra 5L | 10 | — (T15 no entró; T17 simulado sin descuento) | **10** | ✅ |

Estado final de los 11 pedidos registrados: **8 `notificado`, 3 `rechazado`, 0 trabados**. 78 eventos en
`log_eventos`.

## Hallazgos y correcciones durante las pruebas

| # | Hallazgo | Corrección |
|---|---|---|
| 1 | Si la base no responde, la alerta tampoco salía (dependía de registrarse primero) | El registro de la alerta continúa ante error y la alerta se envía igual |
| 2 | Primera alerta de stock no llegó: canal `#alertas-pampa` inexistente (`channel_not_found`) | Se creó el canal e invitó al bot; agregado a "Fallas frecuentes" del runbook |
| 3 | Ante una caída de la base, llegan **dos** alertas del mismo incidente (`error_interno` + `error_workflow`) | Se acepta: la segunda es la que cubre fallas del reproceso automático. Documentado en el runbook |
| 5 | El runbook §4.2 (remito manual) no reseteaba los intentos: un pedido con 5 intentos no habría sido retomado | Se agregó el `update … intentos = 0` al procedimiento y se re-probó con T17 |
| 4 | Los pedidos rechazados por stock igual consumen una clasificación de IA (la IA corre antes de confirmar) | Se acepta: costo marginal (≈300 tokens) frente a la simplicidad del flujo. Ver modelo de costos |

## Fuera del alcance de estas pruebas

- **Slack caído:** no se puede simular sin afectar el workspace. Comportamiento esperado por diseño: el aviso
  falla, el pedido queda en `remito_emitido`, se reintenta cada 15 min y el error queda en el log. Si Slack no
  vuelve, el resumen diario de las 8:00 tampoco llega (riesgo documentado en el runbook).
- **Concurrencia real** (dos pedidos del mismo producto en el mismo milisegundo): garantizada por el descuento
  atómico en la base (`update … where stock_actual >= cantidad`), verificado a nivel SQL en el Paso 2, no con
  carga real.
