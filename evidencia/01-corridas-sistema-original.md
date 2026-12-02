# Evidencia 01 — Corridas del sistema original (estado "antes")

**Fecha:** 2026-12-02 · **Instancia:** n8n Cloud (`juanpalozano23.app.n8n.cloud`)
**Workflow ejecutado:** `Distribuidora Pampa - ORIGINAL (copia para pruebas de diagnostico)` (id `g4vlSQfW2H1mhIGf`)
**Modo:** ejecuciones manuales, una por pedido, en el orden del set `dataset/pedidos-de-prueba.json`.

## Entorno de prueba y desvíos respecto del original

El JSON versionado en `workflows/original/` **no se modificó**. En n8n se cargó una copia con los únicos
ajustes de entorno que pide el README del curso:

| Ajuste | Nodos | Motivo |
|---|---|---|
| `dataTableId` remapeado a las tablas de esta instancia | 12 nodos Data Table | Las tablas del autor original no existen acá (`setup-datos.md`, punto 3) |
| URL de `Emitir Remito` → simulador propio | `Emitir Remito (Web)` / `(Ventas)` | El proveedor de facturación es ficticio; el simulador responde `201` con un `nro_remito` |
| `settings.executionOrder = v1` | workflow | n8n lo asigna por defecto al crear; el original no tenía `settings`. Se registra como posible diferencia de comportamiento |

Las claves de OpenAI, Slack y facturación **quedaron las falsas del original**. Por eso los pasos de
OpenAI y Slack fallan contra los servicios reales, y eso también es parte de la evidencia.

Simulador de facturación: workflow `Pampa - Simulador Proveedor de Facturacion (SOLO PRUEBAS)`
(id `nzAoS1P82h4KDjkv`), webhook `POST /webhook/pampa-facturacion-simulada/v1/remitos`.

## Estado inicial de las tablas

`pampa_stock`: Detergente 10 · Lavandina 120 · Papel 60 · Aceite 8 · Yerba 200 · Esponja 5.
`pampa_pedidos_trucho`: vacía. `pampa_comercios`: 4 filas; `ultimo_pedido` vacío en todas.

## Resultados por corrida

| # | Ejecución | Caso | Estado en n8n | Qué pasó de verdad | Predicción |
|---|---|---|---|---|---|
| 1 | 354 | `camino_feliz` (Web) | ❌ error | Stock lavandina 120→**115**. Pedido insertado como `confirmado`. Slack respondió **HTTP 200 `{"ok":false,"error":"invalid_auth"}`** y n8n marcó ambos avisos como **éxito**. Remito emitido (`R-20261202-355`), pero el número **no se guardó**. OpenAI respondió 401 y **cortó la ejecución**: `Actualizar Ultimo Pedido Comercio` nunca corrió. Nadie fue alertado. | ✅ Confirmada, con un hallazgo extra |
| 2 | 356 | `reenvio_del_mismo_pedido` (Web) | ❌ error | **Segundo insert** de `PED-TEST-001` y **segundo descuento** (115→**110**). Mismo recorrido que la corrida 1. | ✅ Confirmada |
| 3 | 358 | `pedido_de_cantidad_grande` | ❌ error | Aceite 8 − 20 = **−12**. Pedido `confirmado`; aviso al depósito y remito emitidos por mercadería que no existe. | ✅ Confirmada |
| 4 | 360 | `producto_fuera_de_catalogo` | ✅ **success** | `Consultar Stock` devolvió 0 ítems y el flujo terminó. Sin registro, sin aviso. **La ejecución figura como exitosa.** | ✅ Confirmada, y peor: queda en verde |
| 5 | 361 | `observacion_con_texto_atipico` | ❌ error | Papel 60→**58**, pedido `confirmado`. El texto de inyección **llegó completo al modelo** (se ve en el body de la request). La respuesta no se pudo observar porque la clave es falsa. | ⚠️ Parcial: falta la corrida con clave real |
| 6 | 363 | `pedido_a_comercio_c004` | ✅ **success** | Comercio inactivo; el IF falso no tiene salida y el pedido **desaparece**. Ejecución en verde. | ✅ Confirmada |
| 7 | 364 | `pedido_con_campos_vacios` | ✅ **success** | Cortado en la validación, sin rastro. Ejecución en verde. | ✅ Confirmada |
| 8 | 365 | **extra**: `PED-TEST-001` reenviado por **Casilla Ventas** | ❌ error | **Tercer insert** del mismo pedido y **tercer descuento** (110→**105**). Los canales no se conocen entre sí. | ✅ Confirma F-03 entre canales |

## Estado final de las tablas

**`pampa_pedidos_trucho`** (5 filas para 4 pedidos distintos aceptados):

| id | pedido_id | producto | cantidad | estado | prioridad_ia |
|---|---|---|---|---|---|
| 1 | PED-TEST-001 | Lavandina Clasica 1L | 5 | confirmado | *(vacío)* |
| 2 | PED-TEST-001 | Lavandina Clasica 1L | 5 | confirmado | *(vacío)* |
| 3 | PED-TEST-002 | Aceite de Girasol 900ml | 20 | confirmado | *(vacío)* |
| 4 | PED-TEST-004 | Papel Higienico x4 | 2 | confirmado | *(vacío)* |
| 5 | PED-TEST-001 | Lavandina Clasica 1L | 5 | confirmado | *(vacío)* |

**`pampa_stock`** (solo los que cambiaron):

| producto | inicial | final | debería ser | diferencia |
|---|---|---|---|---|
| Lavandina Clasica 1L | 120 | **105** | 115 | −10: doble descuento por los dos reenvíos |
| Aceite de Girasol 900ml | 8 | **−12** | 8 (rechazar) | stock negativo |
| Papel Higienico x4 | 60 | 58 | 58 | correcto |

**`pampa_comercios`**: `ultimo_pedido` sigue **vacío para C-001** a pesar de 4 pedidos aceptados. La falla de
OpenAI corta la ejecución antes de llegar a ese paso.

## Hallazgos nuevos que aportó la corrida

1. **Los pedidos perdidos quedan en verde.** Los casos 4, 6 y 7 terminan con estado `success`, así que ni
   siquiera revisando el historial de ejecuciones aparecen como problema. Se suma a F-05.
2. **Una falla en un paso accesorio corta los pasos que vienen detrás.** Con el orden de ejecución actual,
   el error de OpenAI detiene la ejecución y `Actualizar Ultimo Pedido Comercio` nunca corre. Que la IA
   falle no debería impedir el resto. Se suma a F-13.
3. **Slack falla sin que n8n lo note:** confirmado con la respuesta real (`x-slack-failure: invalid_auth`
   con HTTP 200). Corresponde a F-08.

## Pendiente

- **Inyección con modelo real (caso 5):** requiere una API key válida de OpenAI. No se escribe una clave real
  dentro del nodo del original (repetiría F-01). La prueba se hace con el prompt original vs. el protegido,
  usando una credencial de n8n, en la etapa de seguridad (Paso 3), y el resultado se agrega a este archivo.
- **Tabla de stock caída:** no está en el set. Se simula en el plan de pruebas del refactor (Paso 4).
