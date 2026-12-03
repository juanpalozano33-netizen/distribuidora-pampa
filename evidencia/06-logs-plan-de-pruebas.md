# Evidencia 06 — Logs de la base después del plan de pruebas (Paso 4)

**Fecha de extracción:** 02/12/2026 · **Ambiente:** pruebas (Supabase `distribuidora-pampa`)
Consultas ejecutadas tal como están en el [runbook](../docs/runbook.md), sobre la base donde corrieron los 20 casos del [plan de pruebas](../docs/plan-de-pruebas.md). Las horas están en hora de Buenos Aires.

## 1. Un pedido que se cayó y el sistema recuperó solo (T14 + T20)

`select * from historia_pedido('PED-TEST-014');` (proveedor de facturación caído a propósito)

| Hora | Paso | Resultado | Detalle | Ejecución n8n |
|---|---|---|---|---|
| 21:21:18 | registro | `recibido` | Papel Higiénico x4 × 3, comercio C-003 | — |
| 21:21:19 | prioridad | `baja` | sin observaciones | — |
| 21:21:20 | cambio_estado | `confirmado` | desde `recibido` | — |
| 21:21:20 | cambio_estado | `stock_descontado` | desde `confirmado` (**recién después de confirmar**) | — |
| 21:21:27 | alerta | `remito_fallo` | 7 Emitir remito: el proveedor no responde | 632 |
| 21:21:28 | fallo | `intento_1` | `emitir_remito: …could not be found` | — |
| 21:21:28 | respuesta | `aceptado_en_proceso` | HTTP **202**, estado `stock_descontado` | 631 |
| 21:44:58 | cambio_estado | `remito_emitido` | `R-20261202-678` (reproceso automático) | — |
| 21:44:59 | cambio_estado | `notificado` | depósito y ventas avisados | — |

Lectura: el stock se descontó **una sola vez**, el remito se emitió **una sola vez**, una persona fue avisada a los 7 segundos de la falla y el reproceso programado completó el pedido sin intervención, unos 23 minutos después.

## 2. Todas las alertas del plan de pruebas

`select … from log_eventos where paso = 'alerta';`

| Hora | Tipo | Pedido | Caso | Ejecución |
|---|---|---|---|---|
| 21:18 | `stock_no_responde` | PED-TEST-012 | T12 fuente de stock caída | 617 |
| 21:19 | `agrupada` (no se reenvió) | PED-TEST-013 | T13 anti-repetición de 15 min | 624 |
| 21:21 | `remito_fallo` | PED-TEST-014 | T14 facturación caída | 632 |
| 21:22 | `error_interno` | PED-TEST-015 | T15 base caída al recibir | 641 |
| 21:22 | `error_workflow` | — | T16 red de seguridad (workflow 12) | 642 |
| 21:30 | `reintentos_agotados` | PED-TEST-017 | T17 pedido que necesita una persona | 659 |

Las 5 alertas enviadas llegaron a `#alertas-pampa`; la sexta quedó agrupada, como estaba diseñado.

## 3. Estado final

**Pedidos por estado:** `notificado` 8 · `rechazado` 3 · en curso 0 · trabados 0.

**Stock** (`select producto, stock_actual from stock;`):

| Producto | Inicial | Final | Conciliación |
|---|---|---|---|
| Lavandina Clásica 1L | 120 | 113 | ✅ −5 (T01) −2 (T13) |
| Yerba Mate 1kg | 200 | 195 | ✅ −4 (T12) −1 (T18) |
| Papel Higiénico x4 | 60 | 55 | ✅ −2 (T08) −3 (T14) |
| Esponja Multiuso x3 | 5 | 2 | ✅ −3 (T09) |
| Aceite de Girasol 900ml | 8 | 8 | ✅ T04 rechazado, sin descuento (en el original quedó en **−12**) |
| Detergente Ultra 5L | 10 | 10 | ✅ sin descuentos |

**Resumen diario** (`select * from resumen_diario();`, lo mismo que publica el workflow 13 a las 8:00):

| Campo | Valor |
|---|---|
| Pedidos 24 h / notificados / rechazados | 11 / 8 / 3 |
| En curso / en cola | 0 / 0 |
| Requieren atención | ninguno |
| Prioridad para revisar a mano | PED-TEST-004 (intento de prompt injection), PED-TEST-018 |
| Stock bajo el umbral | Aceite 8 (umbral 25), Detergente 10 (15), Esponja 2 (30) |
| Alertas 24 h | 6 |

## 4. Verificación posterior: limpieza de credenciales del subflujo 8 (02/12/2026, 21:07 hora Colombia)

Se quitó de los 3 nodos de Slack del subflujo 8 la referencia sin uso a la credencial OAuth2 "Slack account". Se mantuvieron los mismos parámetros, IDs, reintentos y conexiones. La versión anterior queda en el historial del workflow (`49671440…`) para volver atrás si hiciera falta.

Prueba: un pedido de producto inexistente, `PED-TEST-LIMPIEZA-01`, enviado al webhook web (ejecución 730 → orquestador 732 → subflujo 8 ejecución 738).

| Control | Resultado |
|---|---|
| Respuesta al emisor | HTTP **422** `rechazado`, motivo `producto_inexistente` |
| Aviso a `#ventas-pampa` | Slack `ok: true`, publicado por el bot **Pampa Avisos** |
| Stock | Sin cambios (Lavandina 113, Yerba 195, Papel 55, Esponja 2, Aceite 8, Detergente 10) |
| Pedidos en la base | 12: los 11 del plan + este rechazado |

El workflow temporal de la prueba se archivó. La credencial "Slack account" **no se borró**, porque la usan otros workflows de la instancia (proyecto BrightHome y onboarding del Módulo 2).
