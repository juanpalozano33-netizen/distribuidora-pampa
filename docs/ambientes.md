# Ambientes: pruebas y producción

> Extra credit del Proyecto Integrador 3. Cómo se separa el ambiente de pruebas del productivo y cómo se pasa un cambio de uno al otro sin romper lo que está funcionando.

## 1. Los dos ambientes

| | **Pruebas** | **Producción** |
|---|---|---|
| Para qué | Desarrollar, probar cambios y simular fallas | Recibir los pedidos reales |
| n8n | Instancia de desarrollo `juanpalozano23.app.n8n.cloud` (carpeta *Distribuidora Pampa - Refactor*) | Cuenta n8n Cloud Pro **de Pampa** (se crea en el traspaso, [`infraestructura.md`](infraestructura.md) §6) |
| Base de datos | Supabase `distribuidora-pampa` (`jfzoknvzuxtfwlaghngb`) | Supabase `distribuidora-pampa-prod` (`zzhkpistifieaexspoaq`) |
| Datos | Comercios y stock de ejemplo del curso + pedidos `PED-TEST-*` | Catálogo real de comercios y stock; sin pedidos de prueba |
| Simular fallas (`pruebas_fallas`) | ✅ Se pueden encender (así se probaron T12–T17) | 🔒 Bloqueadas por una restricción en la base (`supabase/produccion/900_bloquear_interruptores.sql`) |
| Slack | Workspace de pruebas (`#deposito-pampa`, `#ventas-pampa`, `#alertas-pampa`) | Workspace de Pampa, mismos nombres de canal |
| Facturación | Simulador (`00-simulador-facturacion.json`) | Proveedor real |
| Claves | Propias del ambiente de pruebas | **Distintas**, generadas el día del traspaso; nunca se copian de pruebas |

**Regla de oro:** las credenciales de un ambiente nunca apuntan al otro. Las de producción se llaman igual que las de pruebas (así los JSON importan sin cambios), pero viven en otra cuenta de n8n y llevan otras claves.

**¿Cómo sé en qué base estoy?** En el SQL Editor de Supabase:
```sql
select conname from pg_constraint where conname = 'pruebas_fallas_bloqueado_en_produccion';
```
Si devuelve una fila, es **producción**. Si no devuelve nada, es pruebas.

## 2. Qué se versiona y dónde

| Pieza | Dónde vive la versión oficial | Se aplica en |
|---|---|---|
| Esquema y funciones de la base | `supabase/migrations/` (001, 003, 004, 005 …) | Pruebas **y** producción, en el mismo orden |
| Datos de ejemplo | `supabase/pruebas/` | Solo pruebas |
| Bloqueo de interruptores | `supabase/produccion/` | Solo producción |
| Workflows | `workflows/refactor/*.json` | Se exportan de pruebas y se importan en producción |
| Credenciales | En ninguna parte del repo: solo los nombres en `.env.example` | Se cargan a mano en cada n8n |

El esquema es **idéntico** en los dos ambientes (incluida la tabla `pruebas_fallas`). Así, lo que se probó es exactamente lo que corre en producción; la única diferencia es que en producción los interruptores no se pueden encender.

## 3. Cómo se pasa un cambio de pruebas a producción

### 3.1 Cambio en la base de datos (nueva función, columna, regla)

1. Escribir la migración nueva en `supabase/migrations/` con el número siguiente (ej. `006_…sql`). **Nunca** se edita una migración ya aplicada.
2. Aplicarla en **pruebas** y correr el plan de pruebas afectado (como mínimo T01, T02, T04 y T12).
3. Commit en Git con el resultado de las pruebas en el mensaje.
4. Aplicarla en **producción** en un horario de poco movimiento, después del pedido de las 8:00 y antes del mediodía.
5. Verificar con `select * from resumen_diario();` y con un pedido real de bajo riesgo.

Si la migración cambia lo que devuelve una función que usa n8n, primero se publica la migración y después el workflow que la usa. Así nunca hay un workflow pidiendo algo que la base todavía no tiene.

### 3.2 Cambio en un workflow

1. Hacer el cambio en **pruebas**, en el subflujo que corresponda.
2. Correr el `Pampa | Plan de pruebas (ejecutable)` (T01–T11) y, si el cambio toca fallas, los casos T12–T20 con los interruptores.
3. Exportar el JSON (*Download*) a `workflows/refactor/` y hacer commit. El diff de Git muestra exactamente qué cambió.
4. En **producción**: abrir el workflow existente, seleccionar todos los nodos y borrarlos, y pegar el contenido del JSON (Ctrl+V). Así es el mismo workflow: conserva su ID, su configuración y los enlaces de los demás. Revisar que las credenciales sigan elegidas y **publicar**. Si es un subflujo, publicarlo antes que el workflow que lo llama.
5. Prueba corta en producción con un pedido real de bajo riesgo y revisar `#alertas-pampa`.

### 3.3 Volver atrás si algo sale mal

| Qué se rompió | Cómo volver |
|---|---|
| Workflow | Pegar el JSON del commit anterior de Git (mismo método que 3.2, paso 4) y publicar. Si el plan de n8n incluye *Workflow history*, también se puede restaurar desde ahí |
| Migración | Escribir una migración nueva que deshaga el cambio (no se borra la anterior). Para datos, Supabase Pro tiene backup diario de 7 días |
| Todo el sistema | Despublicar **1 Entrada** (los formularios reciben error y no se pierde nada), avisar a ventas y escalar (runbook §6) |

## 4. Qué NO se hace

- Probar con pedidos reales en el ambiente de pruebas, o con pedidos `PED-TEST-*` en producción.
- Copiar claves de pruebas a producción "para salir del paso".
- Editar un workflow directamente en producción sin pasar por pruebas. La única excepción es una emergencia documentada en el runbook, y después se trae el cambio a pruebas y a Git.
- Encender un interruptor de `pruebas_fallas` en producción. La base no lo permite.

## 5. Estado actual

| Ambiente | Estado al 02/12/2026 |
|---|---|
| Pruebas | ✅ Funcionando: 13 workflows publicados, 20/20 pruebas pasadas |
| Producción, base | ✅ Proyecto `distribuidora-pampa-prod` creado en `sa-east-1` con las migraciones comunes y el bloqueo de interruptores. Sin datos ni contraseña para `n8n_pampa` (nadie puede conectarse hasta el traspaso) |
| Producción, n8n | ⏳ Se crea con la cuenta de Pampa el día del traspaso ([`infraestructura.md`](infraestructura.md) §6) |

> Nota: el plan gratuito de Supabase permite 2 proyectos activos; para crear el de producción se pausó un proyecto viejo del curso. En producción real, la organización de Pampa usa plan Pro.
