# Evidencia 03 — Pruebas del refactor (Paso 2)

**Fecha:** 2026-12-02 · **Persistencia:** Supabase `distribuidora-pampa` · **Workflows:** carpeta n8n
`Distribuidora Pampa - Refactor` · Ejecuciones manuales de `Pampa | 1 Entrada de pedidos (web y ventas)`.

**Stock inicial:** Lavandina 120 · Aceite 8 · Yerba 200 · (resto sin cambios)

## Resultados

| # | Caso | Ejecución | Respuesta al emisor | Estado final en la base | ¿Correcto? |
|---|---|---|---|---|---|
| 1 | `camino_feliz` PED-TEST-001 (web) | 374 | `aceptado_en_proceso` | `remito_emitido`, remito `R-20261202-381`, lavandina 120→**115** | ✅ (aviso Slack pendiente, ver nota) |
| 2 | **Mismo pedido otra vez** (web) | 383 | `duplicado` + estado y remito existentes | sin cambios, lavandina **115** | ✅ |
| 3 | **Mismo pedido por el otro canal** (ventas) | 387 | `duplicado` | sin cambios, lavandina **115** | ✅ |
| 4 | `pedido_de_cantidad_grande` Aceite x20 (hay 8) | 391 | `rechazado` · `stock_insuficiente` | `rechazado`, aceite **8** (no se tocó) | ✅ |
| 5 | `producto_fuera_de_catalogo` | 394 | `rechazado` · `producto_inexistente` | `rechazado` | ✅ |
| 6 | `pedido_a_comercio_c004` (inactivo) | 398 | `rechazado` · `comercio_inactivo` | `rechazado` | ✅ |
| 7 | `pedido_con_campos_vacios` | 403 | `rechazado` · `pedido_id_vacio,cantidad_invalida` | no registrable (sin número) | ✅ |
| 8 | **Fuente de stock caída** PED-TEST-006 (interruptor `stock_no_responde` encendido) | 414 | `pendiente` (≈16 s: 4 intentos con esperas de 2, 4 y 8 s) | `pendiente_reintento`, intentos 1 | ✅ |
| 9 | **Reproceso** tras "reparar" la fuente (interruptor apagado) | 419 (Reprocesar pendientes) | — | PED-TEST-006 → `remito_emitido`, remito `R-20261202-424`, yerba 200→190 | ✅ |

**Idempotencia (lo que pide la consigna):** PED-TEST-001 se envió **3 veces** (2 por web y 1 por ventas):
**1 sola fila** en `pedidos` y **1 solo descuento** (120→115). En el sistema original el mismo ejercicio dejó
3 filas y la lavandina en 105 (ver `01-corridas-sistema-original.md`).

**Ningún pedido se perdió en silencio:** los 7 casos terminaron con una respuesta explícita al emisor y un
estado registrado. Los rechazos llevan su motivo.

## Nota: aviso de Slack pendiente

Los pedidos aceptados quedaron en `remito_emitido` y no en `notificado`, porque Slack respondió
`channel_not_found`: los canales `#deposito-pampa` y `#ventas-pampa` todavía no existían en el workspace de
prueba. El sistema hizo lo esperado:
- anotó el error en `ultimo_error` (`notificar: Slack error response: "channel_not_found"`),
- respondió `aceptado_en_proceso`, sin perder el pedido ni el remito,
- el pedido queda en la cola de reproceso ("trabado" más de 10 minutos) para reintentar **solo el aviso**:
  el remito y el descuento no se repiten.

Se completa al crear los canales (ver el siguiente archivo de evidencia).

## Corrección aplicada durante las pruebas

- `ultimo_error` guardaba el objeto técnico completo del error de la consulta de stock. Se cambió el subflujo 5
  para guardar solo el mensaje legible.

## Cierre: reproceso después de crear los canales de Slack (ejecución 426)

Se crearon `#deposito-pampa` y `#ventas-pampa`. Pasados los 10 minutos de margen, se ejecutó
`Pampa | 9 Reprocesar pendientes`:

| Pedido | Antes | Después | Remito | Stock |
|---|---|---|---|---|
| PED-TEST-001 | `remito_emitido` | **`notificado`** | `R-20261202-381` (**el mismo**) | lavandina **115** (sin segundo descuento) |
| PED-TEST-006 | `remito_emitido` | **`notificado`** | `R-20261202-424` (**el mismo**) | yerba **190** (sin segundo descuento) |

El reproceso retomó cada pedido **en el paso exacto donde había quedado**: solo envió los avisos que faltaban.
No emitió un segundo remito ni volvió a descontar stock. Es la prueba de idempotencia de punta a punta.

> `ultimo_error` conserva el último error histórico (`channel_not_found`) aunque el pedido ya esté completo.
> Es intencional: sirve como rastro. El registro completo de eventos se incorpora en el Paso 4 (`log_eventos`).
