# Solo ambiente de pruebas

`002_datos_iniciales.sql` carga los comercios y el stock de ejemplo del curso (`dataset/setup-datos.md`).
Se corre **solo en el proyecto de pruebas**, después de `migrations/001`. En producción se carga el catálogo
real de comercios y stock (ver [`docs/ambientes.md`](../../docs/ambientes.md)).

Los pedidos de prueba usan siempre el prefijo `PED-TEST-` para poder distinguirlos y limpiarlos.
