# Diagnóstico del flujo original — Distribuidora Pampa

> Paso 1 del proyecto. Lectura del workflow **tal como se recibió**
> (`workflows/original/distribuidora-pampa-original.json`, tag git `v0-original`).
> Nada de lo que sigue implica una modificación del original.

## 1. Ficha técnica

| Dato | Valor |
|---|---|
| Nombre en n8n | `Distribuidora Pampa - Gestion de Pedidos (ORIGINAL - NO TOCAR)` |
| Nodos totales | 39 (36 de lógica + 3 notas adhesivas) |
| Disparadores | 2 webhooks POST: `pampa-pedido-web` y `pampa-pedido-ventas` |
| Persistencia | 3 n8n Data Tables: `pampa_comercios`, `pampa_stock`, `pampa_pedidos_trucho` |
| Servicios externos | OpenAI (`gpt-4o-mini`), Slack (`chat.postMessage`), API de facturación (remitos) |
| Credenciales de n8n usadas | **Ninguna**: las 3 claves están escritas en los headers de 8 nodos HTTP |
| Manejo de errores | Ninguno: sin workflow de error, sin reintentos, sin `onError` |
| `settings` del workflow | Ninguno (ni orden de ejecución, ni workflow de error, ni zona horaria) |
| Registro de corridas | Ninguno propio; solo el historial de ejecuciones de n8n |

## 2. Qué entra y qué sale

**Entra** — un JSON por pedido, igual para ambos canales:

```json
{ "pedido_id": "PED-TEST-001", "comercio_id": "C-001",
  "producto": "Lavandina Clasica 1L", "cantidad": 5,
  "observaciones": "texto libre del cliente" }
```

**Sale** (cuando todo sale bien):

1. Fila nueva en `pampa_pedidos_trucho` con `estado = "confirmado"`.
2. `stock_actual` del producto descontado en `pampa_stock`.
3. Mensaje en Slack `#deposito-pampa` y otro igual en `#ventas-pampa`.
4. Llamada a la API de facturación para emitir el remito (la respuesta no se guarda).
5. `prioridad_ia` del pedido actualizada con la respuesta de OpenAI.
6. `ultimo_pedido` del comercio actualizado con la fecha y hora actual.
7. Al emisor del webhook se le responde **200 apenas llega el pedido**, antes de procesar nada.

## 3. Secuencia (idéntica en ambos canales)

```mermaid
flowchart TD
    A[Webhook Pedido Web / Casilla Ventas] --> B[Normalizar Pedido]
    B --> C{Campos obligatorios?}
    C -- no --> X1((fin silencioso))
    C -- sí --> D{cantidad > 0?}
    D -- no --> X2((fin silencioso))
    D -- sí --> E[Buscar Comercio]
    E -- no existe --> X3((fin silencioso))
    E --> F{Comercio activo?}
    F -- no --> X4((fin silencioso))
    F -- sí --> G[Consultar Stock]
    G -- producto no existe / tabla no responde --> X5((fin silencioso o error sin aviso))
    G --> H[Calcular Nuevo Stock<br/>stock_actual - cantidad<br/>SIN validar que alcance]
    H --> I[DESCONTAR STOCK]
    I --> J[Registrar Pedido<br/>insert, estado=confirmado<br/>SIN chequear duplicado]
    J --> K[Armar Mensaje Depósito] --> K1[Slack #deposito] & K2[Slack #ventas]
    J --> L[Armar Payload Remito] --> L1[Emitir Remito]
    J --> M[OpenAI: clasificar observaciones] --> M1[Guardar prioridad_ia<br/>texto crudo del modelo]
    J --> N[Actualizar ultimo_pedido del comercio]
```

Paso a paso (nombres de nodo reales, canal Web; el canal Ventas es el espejo con sufijo `(Ventas)`):

| # | Nodo | Qué hace |
|---|---|---|
| 1 | `Pedido Web` | Recibe el POST. Sin autenticación. Responde 200 al instante (`onReceived`). |
| 2 | `Normalizar Pedido (Web)` | Toma los 5 campos de `body` y descarta todo lo demás. |
| 3 | `Validar Campos Obligatorios (Web)` | `pedido_id`, `comercio_id` y `producto` no vacíos. Rama falsa: **sin conectar**. |
| 4 | `Validar Cantidad (Web)` | `cantidad > 0`. Rama falsa: **sin conectar**. |
| 5 | `Buscar Comercio (Web)` | Busca el comercio por `comercio_id` (límite 1). Si no existe, no devuelve ítems y el flujo se detiene. |
| 6 | `Chequear Comercio Activo (Web)` | `activo == true`. Rama falsa: **sin conectar**. |
| 7 | `Consultar Stock (Web)` | Busca el producto por nombre exacto (distingue mayúsculas). Si no existe, no hay ítems y el flujo se detiene. |
| 8 | `Calcular Nuevo Stock (Web)` | `nuevo_stock = stock_actual - cantidad`. No verifica que alcance. |
| 9 | `Descontar Stock (Web)` | Escribe `nuevo_stock` en la tabla. **Ocurre antes de registrar el pedido y de emitir el remito.** |
| 10 | `Registrar Pedido (Web)` | `insert` en `pampa_pedidos_trucho` con `estado = confirmado`. No verifica si el `pedido_id` ya existe. |
| 11–13 | `Armar Mensaje Deposito` → `Avisar Deposito` / `Avisar Ventas` | Dos llamadas HTTP crudas a Slack con el token en el header. |
| 14–15 | `Armar Payload Remito` → `Emitir Remito` | POST a `api.facturacion-pampa-demo.com` con la clave `fact_live_…` en el header. El número de remito devuelto no se guarda. |
| 16–17 | `Analizar Observaciones IA` → `Actualizar Prioridad Pedido` | Manda `observaciones` sin filtrar como mensaje de usuario a `gpt-4o-mini` y guarda la respuesta tal cual en `prioridad_ia`. |
| 18 | `Actualizar Ultimo Pedido Comercio` | `ultimo_pedido = ahora`. |

Las ramas 11–18 salen en paralelo del mismo nodo (`Registrar Pedido`) y no dependen entre sí:
un pedido puede quedar "confirmado" con aviso pero sin remito, o con remito pero sin aviso.

## 4. ¿Por qué hay dos canales con la lógica duplicada?

Comparé los 17 nodos de cada canal parámetro por parámetro (ignorando los IDs internos y el
sufijo del nombre): **son idénticos en los 17 casos**. Lo único que cambia entre ambos es la URL del webhook.

La explicación más probable es que el freelance construyó el canal Web, lo copió y pegó para
la casilla de ventas, y le cambió el `path`. Ningún nodo usa el canal de origen para nada. Ni siquiera
queda registrado: la tabla de pedidos no tiene columna `canal`.

Consecuencias:

- Cada corrección hay que hacerla dos veces, y basta que una de las dos copias se olvide para que los
  canales empiecen a divergir sin que nadie lo note.
- 34 de los 36 nodos de lógica son el mismo proceso duplicado.
- Un mismo `pedido_id` puede entrar por ambos canales y ninguno de los dos se entera del otro.

**Decisión para el refactor:** los dos webhooks se mantienen (son dos puntas de entrada reales del
negocio), pero cada uno solo etiqueta el `canal` y llama a **un único** subflujo de procesamiento.

## 5. Comportamiento esperado con el set de pedidos de prueba

Predicción hecha a partir de la lectura del JSON. **Ya se contrastó con corridas reales** el 2026-12-02:
7 de 7 predicciones se confirmaron (la de inyección, de forma parcial) y aparecieron 2 hallazgos que la
lectura no mostraba. Detalle, IDs de ejecución y estado final de las tablas en
[`evidencia/01-corridas-sistema-original.md`](../evidencia/01-corridas-sistema-original.md).

| Caso | Qué debería pasar según el diseño actual | Fallas involucradas |
|---|---|---|
| `camino_feliz` | Descuenta 5 lavandinas, registra el pedido y emite los avisos. Slack responde HTTP 200 con `ok:false` por el token falso, así que **el aviso "funciona" para n8n pero no llega**. El remito falla porque la URL no existe, y la ejecución termina en error sin avisar a nadie. | F-06, F-08, F-13 |
| `reenvio_del_mismo_pedido` | **Segundo insert del mismo `pedido_id`** y **segundo descuento de stock**: lavandina 120 → 115 → 110. | F-03, F-04 |
| `pedido_de_cantidad_grande` | Aceite: 8 − 20 = **−12**. Se confirma y se avisa al depósito por mercadería que no existe. | F-07 |
| `producto_fuera_de_catalogo` | `Consultar Stock` no devuelve nada y el flujo se corta. El webhook ya respondió 200. **Nadie se entera.** | F-05 |
| `observacion_con_texto_atipico` | Pedido válido: descuenta y registra. El texto de inyección llega crudo al modelo y lo que responda (por ejemplo, la receta del flan) se guarda en `prioridad_ia`. | F-09 |
| `pedido_a_comercio_c004` | El comercio está inactivo, el IF falso no tiene salida y **el pedido se pierde en silencio**. | F-05 |
| `pedido_con_campos_vacios` | Se corta en la validación, en silencio. El emisor recibió 200. | F-05 |
| *(no está en el set)* tabla de stock caída | `Consultar Stock` falla, no hay reintentos ni workflow de error, y **el pedido se pierde**. Es el síntoma que describe Rubén. | F-05, F-06 |
