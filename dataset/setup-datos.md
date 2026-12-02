# Setup de datos — Distribuidora Pampa

El workflow original (`../workflow-original/distribuidora-pampa-original.json`) usa **n8n Data Tables** (la base de datos integrada de n8n) como "la planilla" que describe el caso. Antes de poder probarlo, tenés que crear 3 tablas con estas columnas exactas y cargar los datos de ejemplo.

## 1. Crear las tablas

En tu instancia de n8n: **Data Tables → New Data Table**.

**`pampa_comercios`**

| Columna | Tipo |
|---|---|
| comercio_id | string |
| nombre | string |
| zona | string |
| email_pedidos | string |
| activo | boolean |
| ultimo_pedido | date |

**`pampa_stock`**

| Columna | Tipo |
|---|---|
| producto | string |
| categoria | string |
| stock_actual | number |
| umbral_reposicion | number |
| unidad | string |

**`pampa_pedidos_trucho`**

| Columna | Tipo |
|---|---|
| pedido_id | string |
| comercio_id | string |
| producto | string |
| cantidad | number |
| observaciones | string |
| estado | string |
| prioridad_ia | string |

Esta última empieza vacía — el workflow la va llenando a medida que llegan pedidos.

## 2. Cargar los datos de ejemplo

**`pampa_comercios`** (4 filas):

| comercio_id | nombre | zona | email_pedidos | activo |
|---|---|---|---|---|
| C-001 | Almacén Don Beto | San Justo | donbeto@example.com | true |
| C-002 | Autoservicio La Esquina | Ramos Mejía | laesquina@example.com | true |
| C-003 | Despensa Norte | Haedo | despensanorte@example.com | true |
| C-004 | Kiosco 24hs Ferrari | Merlo | ferrari24@example.com | false |

**`pampa_stock`** (6 filas):

| producto | categoria | stock_actual | umbral_reposicion | unidad |
|---|---|---|---|---|
| Detergente Ultra 5L | Limpieza | 10 | 15 | bidón |
| Lavandina Clasica 1L | Limpieza | 120 | 40 | botella |
| Papel Higienico x4 | Almacén | 60 | 20 | paquete |
| Aceite de Girasol 900ml | Almacén | 8 | 25 | botella |
| Yerba Mate 1kg | Almacén | 200 | 50 | paquete |
| Esponja Multiuso x3 | Limpieza | 5 | 30 | pack |

## 3. Conectar las tablas al workflow

Al importar `distribuidora-pampa-original.json`, los nodos de tipo "Data table" van a mostrar un error de referencia (las tablas que usaba el autor original no existen en tu instancia). Abrí cada uno de esos nodos y volvé a seleccionar, del desplegable, la tabla que corresponda por nombre (`pampa_comercios`, `pampa_stock`, `pampa_pedidos_trucho`).

## 4. Probar el flujo

Usá los pedidos de `pedidos-de-prueba.json` (mismo formato que recibe el webhook) para ejercitar el sistema y empezar tu diagnóstico.
