# Runbook — Sistema de pedidos de Distribuidora Pampa

> **Para:** Operaciones (Rubén Ledesma y quien lo reemplace). No hace falta saber programar.
> **Pregunta que responde:** *"Si el lunes esto falla, ¿me entero y sé qué hacer?"*
> Escrito durante los Pasos 4 y 6. Cada procedimiento fue probado (ver `plan-de-pruebas.md`).

---

## 0. El sistema en un minuto

Los comercios mandan pedidos por el **formulario web** o por la **casilla de ventas**. Por cada pedido, el sistema:

1. Revisa los datos y que el comercio esté activo.
2. Lo anota **una sola vez**: si llega repetido, lo ignora.
3. Se fija si hay stock. Si no alcanza, lo **rechaza** y avisa a ventas.
4. Lo **confirma** y recién ahí **descuenta el stock**.
5. Pide el **remito** al proveedor de facturación.
6. **Avisa** al depósito (`#deposito-pampa`) y a ventas (`#ventas-pampa`).

Si algo falla, el pedido **no se pierde**: queda guardado con su estado, el sistema lo reintenta solo cada 15
minutos y avisa en **`#alertas-pampa`**.

| Dónde | Qué hay |
|---|---|
| Slack `#alertas-pampa` | Alertas y el resumen diario de las 8:00 |
| Slack `#deposito-pampa` / `#ventas-pampa` | Avisos de pedidos listos y de rechazos |
| n8n (juanpalozano23.app.n8n.cloud), carpeta **Distribuidora Pampa - Refactor** | Los procesos automáticos |
| Supabase, proyecto **distribuidora-pampa** | Los datos: pedidos, stock, comercios y la historia de cada pedido |

---

## 1. Qué mirar cada día (5 minutos)

A las **8:00** llega a `#alertas-pampa` el **Resumen diario de pedidos**:

| Línea del resumen | Qué hacer |
|---|---|
| :white_check_mark: *Nada requiere atención* | Nada. Listo |
| :warning: *Requieren atención: PED-…* | Por cada número, seguir la **sección 3** (rastrear) y la **sección 4** según el problema |
| *Prioridad para revisar a mano: PED-…* | Son pedidos cuya observación parecía rara o la IA no pudo leer. Leer la observación (sección 3). Si es urgente de verdad, avisar al depósito |
| *Stock bajo el umbral: …* | Pasarle la lista a Compras |
| *Alertas en las últimas 24 h: N* | Si es más de 5, revisar el canal: puede haber un problema que se repite |

**Si a las 8:15 no llegó el resumen:** el sistema o Slack pueden estar caídos. Ir a la **sección 4.7**.

---

## 2. Las alertas de `#alertas-pampa`

Cada alerta dice **qué pasó**, el **impacto** y **qué hacer**, más un link "Ver la ejecución en n8n" (para el
técnico). La **misma alerta no se repite** más de una vez cada 15 minutos: si llegan 30 pedidos con la
fuente de stock caída, llega **una** alerta, no 30.

| Alerta | ¿Se pierde algún pedido? | Qué hacer |
|---|---|---|
| **La fuente de stock no responde** | No. Quedan en cola | Sección 4.1 |
| **No se pudo emitir un remito** | No. El pedido está confirmado y con stock descontado | Sección 4.2 |
| **No se pudo avisar al depósito por Slack** | No. Tiene remito | Avisar al depósito por teléfono con el número de pedido; sección 4.3 |
| **Un pedido agotó los 5 reintentos automáticos** | **Este pedido ya no avanza solo** | Secciones 3 y 5 |
| **Error interno al recibir un pedido** | Puede que no haya entrado | Sección 4.4 |
| **Un proceso automático falló de forma inesperada** | Depende | Sección 4.5 |

> Ante una caída de la base de datos pueden llegar **dos alertas por el mismo problema** ("Error interno" y
> "Un proceso automático falló"). Es normal: se resuelven juntas.

---

## 3. Rastrear un pedido (dónde quedó y qué le pasó)

1. Entrar a **supabase.com** → proyecto **distribuidora-pampa** → **SQL Editor** → **New query** (o *Create a new snippet*).
2. Pegar esto, cambiando el número de pedido, y apretar **Run**:
   ```sql
   select * from historia_pedido('PED-TEST-001');
   ```
3. Se ve la historia completa, en orden:

| `paso` | `resultado` | Significa |
|---|---|---|
| registro | recibido / rechazado | Entró el pedido (o se rechazó por datos inválidos) |
| registro | duplicado_ignorado | Alguien lo reenvió; **no** se procesó de nuevo (correcto) |
| prioridad | alta / media / baja | Prioridad asignada (`revisar: true` → leer a mano) |
| cambio_estado | confirmado → stock_descontado → remito_emitido → notificado | Avance normal. **notificado = terminado** |
| cambio_estado | rechazado | Rechazado; el motivo está en `detalle` |
| fallo | intento_N | Un paso falló; el error está en `detalle` |
| alerta | (tipo) | Se avisó en `#alertas-pampa` |
| respuesta | aceptado / duplicado / … | Qué se le respondió al formulario o la casilla |

**Para ver el estado actual y la observación del cliente:**
```sql
select pedido_id, estado, motivo_rechazo, nro_remito, prioridad_ia, revisar_prioridad, intentos, ultimo_error, observaciones
from pedidos where pedido_id = 'PED-TEST-001';
```

**Para ver todo lo que está trabado ahora:**
```sql
select pedido_id, estado, intentos, ultimo_error, actualizado_en
from pedidos where estado not in ('notificado', 'rechazado') order by creado_en;
```

---

## 4. Fallas frecuentes y cómo resolverlas

### 4.1 La fuente de stock no responde
- **Síntoma:** alerta "La fuente de stock no responde"; pedidos en estado `pendiente_reintento`.
- **Qué hacer:**
  1. Mirar **status.supabase.com**. Si hay incidente, esperar.
  2. **No reenviar pedidos.** Cuando vuelva, el reproceso los completa solo (en menos de 15 minutos).
  3. Si dura más de 1 hora, avisar a ventas para que informe demoras a los comercios.
- **Cómo saber que se resolvió:** la sección 3 muestra los pedidos en `notificado`.

### 4.2 Remito que no sale
- **Síntoma:** alerta "No se pudo emitir un remito"; pedido en `stock_descontado`.
- **Qué hacer:**
  1. Ver si el sistema del proveedor de facturación anda. El sistema reintenta solo cada 15 min (hasta 5 veces).
  2. **Si llega la alerta de "5 reintentos"**, emitir el remito **a mano** en el sistema del proveedor y
     registrarlo, cambiando número de pedido y de remito:
     ```sql
     select * from registrar_remito('PED-XXX', 'R-NUMERO-MANUAL');
     update pedidos set intentos = 0, alertado_en = null where pedido_id = 'PED-XXX';
     ```
     La segunda línea habilita al pedido para que el sistema lo retome. En el siguiente ciclo (≤ 15 min)
     avisa al depósito solo, sin pedir otro remito.
- **Importante:** el stock **ya está descontado**. No hay que descontarlo de nuevo.

### 4.3 Avisos de Slack que no llegan
- **Síntoma:** alerta "No se pudo avisar al depósito", o pedidos en `remito_emitido` que no avanzan.
- **Causas típicas y solución:**
  - `channel_not_found`: el canal se renombró o borró, o el bot no está invitado. En el canal, escribir `/invite @Pampa Avisos`.
  - `invalid_auth` / `token_revoked`: se desinstaló la app de Slack. Avisar al responsable técnico (sección 6).
- **Mientras tanto:** avisar al depósito por teléfono con el número de pedido.

### 4.4 Error interno al recibir un pedido
- **Síntoma:** alerta "Error interno al recibir un pedido". El formulario o la casilla recibió un error 500.
- **Qué hacer:**
  1. Buscar el pedido (sección 3).
  2. **Si no está:** pedir al comercio o al vendedor que lo **reenvíe con el mismo número**. No se duplica.
  3. **Si está:** el sistema lo va a completar solo.

### 4.5 "Un proceso automático falló de forma inesperada"
- **Qué hacer:** abrir el link de la alerta. Ahí se ve el proceso con un nodo en **rojo** y su error.
  - Si el error menciona **"password authentication failed"** o **"certificate"**: ver sección 4.6.
  - Si menciona **"permission denied"**: alguien cambió permisos en la base. Escalar (sección 6).
  - Si no se entiende: escalar (sección 6) con el link de la alerta.

### 4.6 n8n no puede conectarse a la base
- **Síntoma:** errores `password authentication failed for user "n8n_pampa"` o `self-signed certificate`.
- **Causas vistas durante la puesta en marcha:**
  - Contraseña copiada con un espacio o un salto de línea invisible. Volver a pegarla en la credencial
    `Supabase Pampa (rol n8n_pampa)`, copiándola con doble clic.
  - Después de cambiar la contraseña, Supabase puede tardar **1–2 minutos** en tomarla. Esperar y reintentar.
  - Error de certificado: volver a cargar el certificado de Supabase en el campo *CA Certificate* de la
    credencial (Supabase → Database → Settings → SSL Configuration → Download certificate).

### 4.7 No llegó el resumen de las 8:00
1. Entrar a n8n → **Pampa | 13 Resumen diario para Operaciones** → pestaña **Executions**. Si la corrida
   está en rojo, ver el error (4.5 / 4.6).
2. Si no hay ninguna corrida, el workflow puede estar desactivado: abrirlo y verificar que diga **Published**.
3. Para ver el resumen igual: abrir ese workflow y tocar **Execute workflow**.

---

## 5. Reintentar un pedido a mano

Usar cuando un pedido **agotó los 5 reintentos** y ya se resolvió la causa (volvió el proveedor, se arregló Slack, etc.).

1. En Supabase → **SQL Editor**, cambiando el número:
   ```sql
   update pedidos set intentos = 0, alertado_en = null where pedido_id = 'PED-XXX';
   ```
2. Esperar el próximo ciclo (≤ 15 min) **o** forzarlo: n8n → **Pampa | 9 Reprocesar pendientes** →
   **Execute workflow**.
3. Confirmar con la sección 3 que llegó a `notificado`.

> Es seguro: el sistema retoma desde el paso donde quedó. **No** vuelve a descontar stock ni emite un segundo
> remito.

**Nunca** hacer, porque rompe la trazabilidad: borrar pedidos, cambiar `stock_actual` a mano para "arreglar"
un pedido, o reenviar un pedido con **otro** número.

---

## 6. A quién escalar

| Situación | A quién | Qué mandarle |
|---|---|---|
| Error que no está en la sección 4, `permission denied`, app de Slack desinstalada | Responsable técnico del sistema: **Juan Pablo Lozano Rodríguez** (contacto: ver la ficha interna de proveedores de Pampa; no se publica en este repositorio) | El link "Ver la ejecución en n8n" de la alerta y el número de pedido |
| Supabase caído más de 1 hora | Responsable técnico + aviso a Ventas | — |
| Proveedor de facturación caído | Soporte del proveedor | Números de pedido afectados (sección 3, consulta de trabados) |
| Sospecha de clave filtrada | Responsable técnico, **el mismo día** | Rotar credenciales (sección 7) |

---

## 7. Tareas de mantenimiento

| Cada | Tarea | Cómo |
|---|---|---|
| 90 días | Rotar la clave de los webhooks (`X-Pampa-Token`) | En n8n editar la credencial `Webhook Pedidos Pampa` y actualizar la misma clave en el formulario web y la casilla de ventas, **el mismo día** |
| 90 días | Rotar la contraseña de la base | `alter role n8n_pampa with password '…';` en Supabase y pegarla en la credencial (ver 4.6) |
| Mensual | Revisar costos y cuota | Ver `modelo-costos.xlsx`. En n8n → **Settings → Usage**: si las ejecuciones del mes pasan del 80% de la cuota dos meses seguidos, avisar al responsable técnico (ver `infraestructura.md` §5) |
| Si se pausa el sistema | Dejar de recibir pedidos | n8n → **Pampa | 1 Entrada de pedidos** → **Unpublish**. Los formularios recibirán error; avisar a ventas |
