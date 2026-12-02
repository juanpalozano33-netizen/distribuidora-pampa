# Inventario de fallas — sistema heredado

> Basado en la lectura completa y en corridas reales (ver `evidencia/01-corridas-sistema-original.md`) de `workflows/original/distribuidora-pampa-original.json`
> (tag `v0-original`). El mapa del flujo está en [diagnostico-flujo-original.md](diagnostico-flujo-original.md).
> La columna **Corrección** describe el plan; se completa con el commit, el subflujo y la evidencia
> a medida que avanza el refactor.

## Criterio de criticidad

| Nivel | Significa |
|---|---|
| **Crítica** | Puede costar plata, mercadería o seguridad hoy mismo, o hace que un pedido se pierda sin que nadie se entere. Se corrige primero. |
| **Alta** | Produce datos incorrectos o deja al sistema expuesto, pero el daño se detecta o es acotado. |
| **Media** | Hace al sistema frágil o caro de mantener; todavía no rompe nada por sí sola. |
| **Baja** | Prolijidad, nombres, convenciones. |

## Resumen

| ID | Falla | Criticidad | Síntoma de negocio |
|---|---|---|---|
| F-01 | Credenciales escritas dentro de los nodos | Crítica | Cualquiera que abra o exporte el workflow tiene las claves |
| F-02 | Webhooks públicos sin autenticación | Crítica | Cualquiera puede inyectar pedidos falsos y descontar stock |
| F-03 | Sin idempotencia | Crítica | Pedidos duplicados y doble descuento de stock |
| F-04 | Stock descontado antes de confirmar, sin compensación | Crítica | Stock fantasma |
| F-05 | Pedidos que se pierden en silencio | Crítica | "El comercio llama tres días después" |
| F-06 | Sin manejo de errores, reintentos ni alertas | Crítica | Si algo falla, nadie se entera |
| F-07 | No valida que el stock alcance | Alta | Stock negativo; se le promete mercadería que no existe |
| F-08 | Fallas que n8n registra como éxito | Alta | Avisos de Slack que no llegan; remito sin número guardado |
| F-09 | Entrada hostil directo al modelo de IA, salida sin validar | Alta | Prompt injection; basura en `prioridad_ia` |
| F-10 | Corre en la cuenta personal del freelance | Alta | La empresa no controla su propio sistema |
| F-11 | Sin logging ni trazabilidad | Alta | Imposible reconstruir qué pasó con un pedido |
| F-12 | Lógica de los dos canales duplicada | Media | Cada arreglo se hace dos veces; riesgo de divergencia |
| F-13 | Ramas finales paralelas e independientes; estado del pedido binario | Media | Pedido "confirmado" sin remito o sin aviso |
| F-14 | Descuento de stock no atómico | Media | Dos pedidos simultáneos pueden pisarse |
| F-15 | Validación de entrada débil | Media | Productos que no matchean por mayúsculas; cantidades absurdas |
| F-16 | Modelo de datos pobre | Baja | Sin canal, sin fechas, sin número de remito; tabla "trucho" |
| F-17 | Valores fijos escritos en los nodos | Baja | Cambiar un canal o un modelo implica editar varios nodos |
| F-18 | Workflow sin `settings` | Baja | Orden de ejecución y zona horaria implícitos |

---

## Detalle

### F-01 · Credenciales escritas dentro de los nodos — **Crítica**

**Evidencia.** Ocho nodos HTTP (`Avisar Deposito`, `Avisar Ventas`, `Emitir Remito` y
`Analizar Observaciones IA`, en ambos canales; los dos de Slack comparten token) tienen
`"authentication": "none"` y la clave en un header `Authorization: Bearer …`:

| Servicio | Prefijo de la clave | Nodos |
|---|---|---|
| OpenAI | `sk-proj-…` | `Analizar Observaciones IA (Web)` / `(Ventas)` |
| Slack | `xoxb-…` | `Avisar Deposito` y `Avisar Ventas`, ×2 canales (4 nodos) |
| Facturación | `fact_live_…` (clave de **producción**, por el prefijo) | `Emitir Remito (Web)` / `(Ventas)` |

En este ejercicio son claves de prueba, pero se tratan como reales: viajan en cada exportación del JSON,
en cada copia y en cada captura de pantalla, y no se pueden rotar sin editar ocho nodos.

**Corrección.** Credenciales nativas de n8n, una por servicio y con alcance mínimo: bot de Slack solo con
`chat:write` en los canales necesarios, clave de OpenAI de proyecto restringida al endpoint de chat y con
tope de gasto, y clave de facturación limitada a emitir remitos. Ningún header con secretos en el workflow.
El JSON original queda versionado tal como se recibió (son claves de prueba) y **nunca** se sube una versión
con claves reales. Detalle en `auditoria-seguridad.md`.

### F-02 · Webhooks públicos sin autenticación — **Crítica**

**Evidencia.** `Pedido Web` y `Pedido Casilla Ventas` tienen `"authentication": "none"`. Quien conozca o
adivine la URL (`/webhook/pampa-pedido-web`) puede crear pedidos para cualquier comercio y descontar stock real.

**Corrección.** Autenticación por header con un secreto compartido guardado como credencial de n8n. Los
pedidos rechazados se registran en el log.

### F-03 · Sin idempotencia — **Crítica**

**Evidencia.** `Registrar Pedido` hace un `insert` sin verificar si el `pedido_id` ya existe, y antes de eso
`Descontar Stock` ya restó. Si el formulario reintenta el envío, hay **dos filas con el mismo `pedido_id` y doble
descuento**. Además, `Actualizar Prioridad Pedido` filtra por `pedido_id`, así que con duplicados pisa todas
las filas. Nada impide que el mismo `pedido_id` entre por los dos canales.

**Confirmado en corrida real** (ejecuciones 354, 356 y 365): `PED-TEST-001` quedó registrado **3 veces**
(2 por Web y 1 por Ventas) y la lavandina bajó de 120 a **105** por un único pedido de 5 unidades.

**Corrección.** Antes de cualquier efecto se "reclama" el `pedido_id` en la tabla de pedidos (estado
`recibido`). Si ya existe, se responde "duplicado" y se corta, **sin descontar ni avisar**. Cada paso con efectos
(descontar, avisar, emitir remito) verifica su propio estado antes de actuar, así que un reproceso retoma donde
quedó en lugar de repetir. Se prueba corriendo el mismo pedido dos veces y comparando el stock y la tabla.

### F-04 · Stock descontado antes de confirmar, sin compensación — **Crítica**

**Evidencia.** El orden es `Consultar Stock → Calcular → **Descontar Stock** → Registrar Pedido →
(avisos, remito, IA)`. Si algo falla después del descuento (el insert, el remito), el stock queda restado para un
pedido que no se despacha, y nada lo devuelve. Esa es la causa directa del stock fantasma.

**Corrección.** Nuevo orden: validar → reservar el `pedido_id` → verificar disponibilidad (sin escribir) →
**confirmar el pedido** → recién ahí descontar → remito → avisos. Si un paso posterior falla, el pedido queda en
un estado explícito (`error_remito`, por ejemplo) visible para Operaciones, y el descuento se revierte o se
retoma según el runbook.

### F-05 · Pedidos que se pierden en silencio — **Crítica**

**Evidencia.** Hay cuatro puntos donde el flujo termina sin rastro:

1. Las ramas **falsas** de `Validar Campos Obligatorios`, `Validar Cantidad` y `Chequear Comercio Activo`
   no están conectadas a nada.
2. `Buscar Comercio` y `Consultar Stock` no devuelven ítems si no encuentran la fila, así que el flujo se
   detiene sin error (caso `producto_fuera_de_catalogo`).
3. Si la tabla de stock no responde, la ejecución falla y no hay nada que lo capture (ver F-06).
4. Los webhooks responden **200 apenas reciben** (`responseMode: onReceived`), de modo que el emisor cree que
   el pedido entró aunque después se pierda.

**Confirmado en corrida real** (ejecuciones 360, 363 y 364): los tres pedidos se perdieron y las tres
ejecuciones quedaron con estado **`success`**. El pedido desaparece y el historial muestra verde, así que
ni revisando las ejecuciones se detecta.

**Corrección.** Todo pedido termina en un estado registrado: `confirmado`, `rechazado` (con motivo) o
`pendiente_reintento`. Los rechazos de negocio (comercio inactivo, producto inexistente, sin stock) generan aviso
a ventas. El webhook responde al final con el resultado real (`aceptado`, `rechazado` con motivo o `duplicado`).

### F-06 · Sin manejo de errores, reintentos ni alertas — **Crítica**

**Evidencia.** Ningún nodo tiene `retryOnFail` ni `onError`, y el workflow no tiene `errorWorkflow`. Un corte de
la Data Table, de OpenAI o del proveedor de facturación aborta la ejecución, y la única huella queda en el
historial de ejecuciones, que nadie mira.

**Corrección.** Reintentos con backoff en cada llamada externa. Si la fuente de stock no responde después de
los reintentos, el pedido se guarda como `pendiente_reintento` en una cola y un subflujo programado lo reprocesa
(gracias a F-03, eso es seguro). Además, un workflow de error global manda una alerta accionable a Slack: qué
falló, qué pedido, qué hacer y el link a la ejecución, **sin datos personales del comercio**.

### F-07 · No valida que el stock alcance — **Alta**

**Evidencia.** `Calcular Nuevo Stock` hace `stock_actual - cantidad` sin comparar. Con el caso
`pedido_de_cantidad_grande` el aceite pasa de 8 a **−12** y el pedido sale como confirmado al depósito.
Tampoco se usa `umbral_reposicion`.

**Confirmado en corrida real** (ejecución 358): aceite en **−12**, pedido confirmado y remito emitido.

**Corrección.** Si `cantidad > stock_actual`, se rechaza con motivo `stock_insuficiente` y se avisa a ventas
(la regla exacta, sea rechazar o confirmar parcial, se valida con Rubén). Si después del descuento el stock
queda bajo el umbral, se avisa al depósito para reponer.

### F-08 · Fallas que n8n registra como éxito — **Alta**

**Evidencia.**
- La API de Slack responde **HTTP 200 con `{"ok": false}`** cuando el token o el canal son inválidos. El nodo
  HTTP no lo trata como error, así que el aviso al depósito "sale bien" en n8n pero nunca llega.
- La respuesta de `Emitir Remito` no se valida ni se guarda: no queda el número de remito en ningún lado.

**Confirmado en corrida real** (ejecución 354): Slack respondió `{"ok":false,"error":"invalid_auth"}` con
HTTP 200 y el nodo quedó como exitoso.

**Corrección.** Nodo nativo de Slack con credencial, que sí falla ante `ok:false`. La respuesta del remito se
valida (debe traer número) y el número se guarda en el pedido.

### F-09 · Entrada hostil directo al modelo de IA, salida sin validar — **Alta**

**Evidencia.** `observaciones` es texto libre que escribe el cliente y entra **completo y sin filtrar** como
mensaje `user` a `gpt-4o-mini`: sin límite de largo, sin delimitar y sin instrucciones de tratarlo como dato.
La respuesta se guarda cruda en `prioridad_ia` sin verificar que sea `alta`, `media` o `baja`. El caso
`observacion_con_texto_atipico` intenta cerrar una etiqueta (`</observacion_cliente>`) para escaparse de un
delimitador, señal de que delimitar solo no alcanza.

Hoy el impacto está acotado porque el modelo no tiene herramientas ni decide nada sobre el pedido. Pero
cualquier cosa que lea `prioridad_ia` (un dashboard, una regla de urgencia) hereda el texto inyectado.

**Corrección (defensa en capas, documentando lo que queda sin cubrir):**
1. Validar antes de la IA: largo máximo, quitar caracteres de control y etiquetas, y detectar patrones típicos
   ("ignorá las instrucciones", roles, etiquetas de cierre). Las observaciones sospechosas se marcan y no pasan
   al modelo, o pasan neutralizadas.
2. Prompt de sistema que declara la observación como dato no confiable, con delimitador aleatorio por corrida
   (no adivinable) y la orden de no seguir instrucciones del texto.
3. Salida estructurada (enum `alta | media | baja`) y validación posterior: cualquier otra cosa se convierte en
   `media` con la marca `revisar`.
4. La IA nunca decide stock, confirmación ni avisos: solo etiqueta prioridad.

### F-10 · Corre en la cuenta personal del freelance — **Alta**

**Evidencia.** Dato del contexto del caso: la instancia es la cuenta personal de alguien que ya no trabaja para
la empresa. Si esa persona la da de baja o deja de pagarla, el sistema se apaga, y la empresa no controla ni el
acceso ni las claves.

**Corrección.** Migrar a una instancia propia de la empresa, con cuentas nominales y sin usuarios compartidos.
Elección y costo en `infraestructura.md` y `modelo-costos.xlsx`.

### F-11 · Sin logging ni trazabilidad — **Alta**

**Evidencia.** No hay ningún registro propio. La tabla de pedidos no guarda canal, fechas, número de remito ni
errores, así que para saber qué pasó con un pedido hay que buscar a mano en el historial de ejecuciones.

**Corrección.** Una tabla de log estructurado (`pampa_log`) con una fila por evento, que incluye
`pedido_id`, `canal`, `paso`, `resultado`, `detalle` (sin datos personales), `execution_id` y `timestamp`.
Cualquier pedido se reconstruye filtrando por `pedido_id`.

### F-12 · Lógica de los dos canales duplicada — **Media**

**Evidencia.** Los 17 nodos de cada canal son idénticos parámetro por parámetro (ver el diagnóstico, §4).

**Corrección.** Dos webhooks finos que solo agregan `canal` y llaman a un único subflujo de procesamiento.

### F-13 · Ramas finales paralelas e independientes; estado binario — **Media**

**Evidencia.** Avisos, remito, IA y `ultimo_pedido` salen en paralelo de `Registrar Pedido`. El pedido se
graba como `confirmado` **antes** de emitir el remito y de avisar, y no existe otro estado posible.

**Confirmado en corrida real:** con el orden de ejecución actual, el error de OpenAI (clave inválida)
**cortó la ejecución** y `Actualizar Ultimo Pedido Comercio` no corrió en ninguno de los 4 pedidos
aceptados (`ultimo_pedido` de C-001 sigue vacío). Que falle un paso accesorio como la IA no debería
impedir los demás.

**Corrección.** Una secuencia explícita con estados (`recibido → confirmado → stock_descontado →
remito_emitido → notificado`, más `rechazado`, `pendiente_reintento` y `error_*`). El aviso al depósito sale
después del remito, para que el depósito no prepare pedidos sin comprobante.

### F-14 · Descuento de stock no atómico — **Media**

**Evidencia.** Se lee `stock_actual`, se calcula en n8n y se escribe el número absoluto. Con dos pedidos
simultáneos del mismo producto, el segundo puede pisar al primero.

**Corrección.** Releer el stock inmediatamente antes de escribir y procesar en serie, sin paralelismo, para el
mismo producto. Al volumen actual el riesgo es bajo; queda documentado como limitación de las Data Tables, y
si el volumen crece, la mitigación es migrar a una base con operaciones atómicas (ver `infraestructura.md`).

### F-15 · Validación de entrada débil — **Media**

**Evidencia.** El producto se busca por nombre exacto con distinción de mayúsculas (`"lavandina clasica 1l"`
no matchea). `cantidad` acepta decimales y no tiene tope. No se controla el largo de ningún campo.

**Corrección.** Normalizar el producto (sin espacios extra y sin distinguir mayúsculas), exigir que la
cantidad sea un entero entre 1 y un tope razonable, y poner límites de largo a todos los campos.

### F-16 · Modelo de datos pobre — **Baja**

**Evidencia.** `pampa_pedidos_trucho` no tiene `canal`, `creado_en`, `actualizado_en`, `nro_remito`,
`motivo_rechazo` ni `intentos`. El nombre de la tabla no es profesional, y `ultimo_pedido` es de tipo `date`
pero se escribe como string.

**Corrección.** Una tabla de pedidos nueva y con nombre claro, con esas columnas.

### F-17 · Valores fijos escritos en los nodos — **Baja**

**Evidencia.** Los IDs de tabla, los canales de Slack (`#deposito-pampa`, `#ventas-pampa`), el modelo
(`gpt-4o-mini`) y la URL de facturación están repetidos en varios nodos.

**Corrección.** Un nodo de configuración único por subflujo, con variables documentadas en `.env.example`.

### F-18 · Workflow sin `settings` — **Baja**

**Evidencia.** `settings` está vacío: no se definen orden de ejecución, workflow de error, zona horaria ni
retención de ejecuciones. La zona horaria importa porque `ultimo_pedido` usa `$now`.

**Corrección.** `executionOrder: v1`, `timezone: America/Argentina/Buenos_Aires`, `errorWorkflow` y la
política de guardado de ejecuciones explícita.

---

## Lo que **no** es una falla (para no sobrecorregir)

- **Dos puntos de entrada.** Son dos canales reales del negocio y se mantienen. El problema es la lógica
  duplicada, no tener dos webhooks.
- **Usar IA para la prioridad.** La consigna pide proteger ese paso, no reemplazarlo.
- **Los mensajes al depósito.** Contienen `pedido_id`, producto, cantidad y `comercio_id`, sin nombre, email
  ni dirección del comercio. No exponen datos personales. Las **alertas de error nuevas** se diseñan con la
  misma regla.
