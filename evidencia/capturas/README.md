# Capturas de pantalla

Tomadas el 02/12/2026 del ambiente de **pruebas**, después de correr el plan de pruebas. Slack y n8n muestran la hora de Colombia (UTC−5), mientras que la base y los documentos usan la de Buenos Aires (UTC−3). Por ejemplo, 19:21 en Slack son 21:21 en la base.

## 01 — Alertas accionables en `#alertas-pampa`

![Alertas en Slack](01-slack-alertas-pampa.png)

El bot **Pampa Avisos** publicó en el canal las alertas de los casos T14 (remito que no sale), T15 (error interno al recibir), T16 (red de seguridad, workflow 12), el resumen y T17 (pedido que agotó los 5 reintentos). Cada alerta dice **qué pasó, dónde, el impacto y qué hacer**, e incluye el link a la ejecución en n8n. Ninguna lleva datos personales del comercio. Ver [plan de pruebas](../../docs/plan-de-pruebas.md) y [evidencia 06](../06-logs-plan-de-pruebas.md).

> La alerta de T12 (fuente de stock caída) no aparece porque se disparó cuando el canal todavía no existía. Es el hallazgo 2 del plan de pruebas (`channel_not_found`), que se corrigió creando el canal e invitando al bot.

## 02 — Resumen para Operaciones

![Resumen diario](02-slack-resumen-diario.png)

Ejecución manual del workflow **13 Resumen diario** durante las pruebas, con T17 todavía trabado. Muestra lo que Rubén ve cada mañana: pedidos del día, qué requiere atención (y dónde mirar en el runbook), prioridades para revisar a mano, stock bajo el umbral y cantidad de alertas.

## 03 — Ejecuciones en n8n

![Ejecuciones n8n](03-n8n-ejecuciones.png)

Ejecuciones recientes en la instancia de pruebas, todas en verde:
- el **9 Reprocesar pendientes**, que corre solo cada 15 minutos;
- la cadena de un pedido completo: 2 Orquestador → 5 Consultar stock → 6 Confirmar y descontar → 7 Emitir remito → 8 Notificar, en ese orden.

La fila "BrightHome" es de otro proyecto del curso que comparte la instancia.

## 04 — Historia de un pedido recuperado solo (Supabase)

![Historia PED-TEST-014](04-supabase-historia-ped-test-014.jpg)

`historia_pedido('PED-TEST-014')` en el SQL Editor, la misma consulta que usa el runbook (§3). La secuencia es: registro → prioridad → **confirmado → recién ahí stock descontado** → falla del remito con alerta (ejecución 632) → intento 1 → respuesta al emisor → **23 minutos después el reproceso emite el remito** → notificado. La barra flotante del editor tapa una celda; el valor es `aceptado_en_proceso` (detalle completo en [evidencia 06](../06-logs-plan-de-pruebas.md)).
