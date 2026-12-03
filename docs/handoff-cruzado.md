# Handoff cruzado: guía para la prueba con un compañero

> Validación opcional de la consigna: otra persona opera el sistema **solo con la documentación**, sin que el autor le explique nada. Si necesita preguntar algo, ese paso del runbook se corrige.

## Para el autor (antes de empezar)

1. Darle al compañero acceso de **solo lectura/ejecución** a: la carpeta *Distribuidora Pampa - Refactor* en n8n, el canal `#alertas-pampa` y el SQL Editor del proyecto Supabase **de pruebas** (`distribuidora-pampa`). Nunca de producción.
2. Elegir **una** falla de la tabla de abajo, prepararla **sin decirle cuál es** y avisarle solo: *"Algo se rompió. Usá el runbook."*
3. No contestar preguntas durante la prueba. Anotar cada vez que el compañero se trabe.

| Falla simulada | Cómo prepararla (autor) | Qué tendría que encontrar y hacer el compañero (runbook) |
|---|---|---|
| **A. Fuente de stock caída** | `update pruebas_fallas set activo = true where clave = 'stock_no_responde';` y mandar un pedido nuevo `PED-TEST-H01` con el plan de pruebas | Alerta "La fuente de stock no responde" → §4.1: no reenviar, revisar Supabase, esperar el reproceso. Cuando el autor apague el interruptor, verificar que el pedido llegue a `notificado` (§3) |
| **B. Pedido trabado sin reintentos** | Tomar un pedido notificado de prueba y dejarlo trabado: `update pedidos set estado = 'stock_descontado', intentos = 5, nro_remito = null, alertado_en = null where pedido_id = 'PED-TEST-H02';` (antes, crear `PED-TEST-H02` con un envío normal) | Alerta "agotó los 5 reintentos" (≤ 15 min) o el resumen diario → §3 rastrear el pedido → §5 reintentar a mano y comprobar que pase a `notificado` sin descontar stock de nuevo |
| **C. "¿Dónde está mi pedido?"** | Solo decirle: *"El comercio C-002 reclama el pedido PED-TEST-009"* | §3: `historia_pedido('PED-TEST-009')` → responder en qué estado está, con qué remito y si el depósito fue avisado |

## Para el compañero

Tenés el [runbook](runbook.md) y nada más. Tu objetivo:

1. Darte cuenta de **qué** falló y **qué impacto** tiene.
2. Resolverlo o dejarlo encaminado siguiendo el runbook.
3. Confirmar que el pedido afectado quedó bien (estado final y stock).

Cuando termines, completá esta hoja.

## Hoja de resultado

| Pregunta | Respuesta |
|---|---|
| Falla elegida (A, B o C) | |
| ¿Te enteraste por una alerta, por el resumen o por la consulta? | |
| Minutos hasta entender qué pasaba | |
| Minutos hasta resolverlo | |
| ¿Tuviste que preguntarle algo al autor? ¿Qué? | |
| Paso del runbook que no se entendía o faltaba | |
| Estado final del pedido (`historia_pedido`) | |
| ¿El stock quedó bien? (¿se descontó una sola vez?) | |

**Criterio de éxito:** resolvió sin preguntar nada. Cada pregunta es un cambio pendiente en el runbook. Se corrige el runbook y se registra en este archivo.

## Después de la prueba (autor)

- Apagar el interruptor: `update pruebas_fallas set activo = false;`
- Revisar que no quedaron pedidos trabados: consulta de trabados del runbook (§3).
- Registrar abajo qué se cambió en el runbook.

### Registro de pruebas realizadas

| Fecha | Compañero | Falla | ¿Preguntó algo? | Cambio en el runbook |
|---|---|---|---|---|
| | | | | |
