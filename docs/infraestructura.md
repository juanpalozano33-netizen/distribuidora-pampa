# Infraestructura: dónde corre y por qué

> Paso 5 del proyecto. Precios consultados el 02/12/2026. El detalle de los números está en [`modelo-costos.xlsx`](modelo-costos.xlsx).

## 1. Decisión en una línea

**n8n Cloud plan Pro (pago anual) + Supabase plan Pro, ambos en cuentas a nombre de Distribuidora Pampa.** Costo estimado: **~USD 80 por mes** (~USD 0,02 por pedido) para ~115 pedidos por día.

## 2. Cómo queda armado

| Pieza | Dónde corre | Qué hace | Plan |
|---|---|---|---|
| Motor de flujos | n8n Cloud (administrado por n8n) | Recibe pedidos, coordina los pasos, reintenta, avisa | Pro, pago anual |
| Base de datos | Supabase, región São Paulo (`sa-east-1`) | Pedidos, stock, historial de eventos y reglas de negocio (funciones SQL) | Pro |
| Inteligencia artificial | API de OpenAI (`gpt-4o-mini`) | Sugiere prioridad del pedido (no bloquea si falla) | Pago por uso |
| Avisos | Slack, bot "Pampa Avisos" con permiso `chat:write` | Avisos a depósito, ventas y alertas | Gratuito |
| Facturación | Proveedor externo (hoy simulado con `Pampa | Simulador facturación`) | Emite el remito | Del proveedor |

Por qué São Paulo para la base: es la región más cercana a Argentina, y como n8n llama a la base varias veces por pedido, la cercanía reduce la demora de cada pedido.

## 3. Opciones evaluadas y descartadas

### 3.1 ¿Dónde corre n8n?

| Opción | Costo/mes | Por qué sí / por qué no | Decisión |
|---|---|---|---|
| Seguir en la cuenta personal del freelance (sistema original) | Lo paga él | Si el freelance se va, cierra la cuenta o deja de pagar, Pampa se queda sin sistema y sin acceso a las claves. Es la falla F-10 / S-04 | ❌ Descartada |
| n8n Cloud **Starter** | ~USD 26 | Cuota de 2.500 ejecuciones/mes. Solo los pedidos ya son ~3.400/mes: **no alcanza** | ❌ Descartada |
| n8n Cloud **Pro** | ~USD 55 (anual) / ~USD 66 (mensual) | Cuota de 10.000; el sistema usa ~7.900 con 20% de margen. Sin servidores que mantener, actualizaciones a cargo de n8n | ✅ **Elegida** |
| n8n **Community en servidor propio** (VPS) | ~USD 12 de servidor + ~4 h/mes de mantenimiento | Licencia gratis y sin cuota, pero alguien tiene que actualizar, respaldar y vigilar el servidor. Con el costo de esas horas sale **más caro** que Pro, y Rubén pidió algo que no dependa de saber técnico | ❌ Hoy. ✅ Si el volumen supera Pro (ver §5) |
| n8n **Business** | ~€667 (anual) | Licencia para servidor propio con SSO y más cuota. Sobredimensionado para 115 pedidos/día | ❌ Descartada |

### 3.2 ¿Dónde se guardan los datos?

| Opción | Por qué no / por qué sí | Decisión |
|---|---|---|
| Google Sheets (sistema original) | Sin transacciones: dos pedidos simultáneos pueden descontar el mismo stock; sin control de acceso fino; las claves quedaban en el flujo | ❌ |
| n8n Data Tables | Simples y dentro de n8n, pero sin restricciones (`CHECK stock >= 0`), sin funciones atómicas y sin usuario de base con permisos mínimos | ❌ |
| **Supabase (PostgreSQL)** | Transacciones, stock que nunca queda negativo, idempotencia por clave primaria, usuario `n8n_pampa` que solo puede ejecutar 12 funciones | ✅ |

### 3.3 ¿Supabase Free o Pro?

| | Free (USD 0) | Pro (USD 25) |
|---|---|---|
| Espacio | 500 MB (alcanza para años: ~15 MB/mes de pedidos + historial) | 8 GB |
| Pausa por inactividad | Tras 1 semana sin uso. **No aplica**: el reproceso consulta la base cada 15 minutos | No se pausa |
| Backups | **No tiene** | Diarios, 7 días de retención |

**Decisión: Pro.** Los USD 25 compran una cosa concreta: si alguien borra datos por error o la base se corrompe, se recuperan los pedidos del día anterior. Para un sistema que maneja pedidos y stock reales, perder eso cuesta más que USD 25. Si el presupuesto obliga, el escenario A del modelo (Supabase Free) funciona igual, pero hay que hacer un respaldo manual semanal (`pg_dump`) y aceptar el riesgo.

## 4. Cómo se cuentan las ejecuciones (lo que define el plan)

n8n cobra por **ejecución del workflow principal**, no por paso ni por subflujo:

| Workflow | Ejecuciones/mes | Nota |
|---|---|---|
| `1 Entrada de pedidos` | ~3.420 + ~170 reenvíos | 1 por pedido; los duplicados cuentan aunque el sistema los ignore |
| `9 Reprocesar pendientes` | 2.880 | Cada 15 minutos, haya o no algo pendiente |
| `13 Resumen diario` | 30 | |
| `12 Capturar errores` | ~35 | Supuesto prudente |
| Subflujos `2`–`8`, `10`, `11` | **0** | La documentación de n8n indica que solo cuenta la ejecución principal |
| **Total** | **~6.500** (≈7.900 con 20% de margen) | Cuota Pro: 10.000 |

Dato a tener presente: **el reproceso es ~44% de las ejecuciones** aunque casi nunca encuentre nada. Es la primera palanca si hay que ahorrar: pasarlo a cada 30 minutos libera ~1.440 ejecuciones/mes; el costo es que un pedido trabado tarda hasta 30 minutos (en vez de 15) en reintentarse.

## 5. Cuándo revisar esta decisión (punto de quiebre)

Con los supuestos del modelo, **Pro alcanza hasta ~170 pedidos por día** (manteniendo el 20% de margen). Por encima:

- Primero: espaciar el reproceso (con 30 minutos el techo sube a ~215 pedidos/día).
- Después: el siguiente escalón publicado de n8n es Business (~€667/mes), y ahí **conviene n8n Community en servidor propio** (~USD 117/mes con mantenimiento). La hoja *Punto de quiebre* lo calcula para distintos volúmenes.

> Supuesto conservador: no se modeló la compra de ejecuciones adicionales sobre Pro porque no está publicada con precio. Antes de migrar a servidor propio, consultar a n8n si existe esa opción.

**Señal para revisar:** el uso de ejecuciones del mes en n8n (Settings → Usage) pasa del 80% de la cuota dos meses seguidos.

## 6. Plan de traspaso a cuentas de Pampa

Hoy el sistema refactorizado corre en la instancia de desarrollo de Juan Pablo (responsable técnico). Para producción todo pasa a cuentas cuyo dueño es la empresa:

| # | Paso | Quién |
|---|---|---|
| 1 | Crear cuenta n8n Cloud Pro con un email de la empresa (ej. `sistemas@…`), no personal | Pampa (Rubén) |
| 2 | Invitar al responsable técnico como miembro, **no como dueño** | Pampa |
| 3 | Transferir el proyecto `distribuidora-pampa-prod` (ya creado, con el esquema y sin datos, ver [`ambientes.md`](ambientes.md)) a una organización de Pampa, pasarla a Pro, cargar el catálogo real y definir la contraseña de `n8n_pampa`. El proyecto `distribuidora-pampa` queda como ambiente de pruebas | Responsable técnico + Pampa |
| 4 | Importar los JSON de `/workflows/refactor` (no tienen claves) | Responsable técnico |
| 5 | Crear las 5 credenciales nuevas (ver `.env.example`) con claves **nuevas**, no las de desarrollo | Responsable técnico |
| 6 | Publicar de abajo hacia arriba: subflujos `11`, `10`, `8`…`3`, después `2`, `12`, `9`, `13` y por último `1 Entrada` | Responsable técnico |
| 7 | Correr el plan de pruebas reducido (T01, T03, T05, T12) y conciliar stock | Responsable técnico |
| 8 | Cambiar la URL del webhook y la clave `X-Pampa-Token` en el formulario web y la casilla de ventas | Pampa + responsable técnico |
| 9 | Despublicar y archivar todo en la instancia de desarrollo; rotar las claves que se usaron ahí | Responsable técnico |

Con esto se cierran **F-10** (sistema en cuenta de un tercero) y **S-04** de la auditoría.

## 7. Configuración recomendada de la instancia de producción

- **Retención de ejecuciones**: guardar ejecuciones fallidas 30 días y exitosas 7 días. Las ejecuciones contienen las observaciones del pedido (R-02); no hace falta guardarlas más.
- **Usuarios nominales**: cada persona con su propio usuario; nada de usuarios compartidos (R-04).
- **Zona horaria**: `America/Argentina/Buenos_Aires` (el resumen diario sale a las 8:00 hora local).
