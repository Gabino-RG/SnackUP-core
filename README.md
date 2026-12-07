# SnackUP · Alumnos, Cocina y Administración

Aplicación web integrada: tres portales Flutter, API FastAPI y base PostgreSQL compartida, con accesos y permisos separados por rol. Esta entrega se trabaja en `codex/integracion-local-completa`; la rama de respaldo se conserva.

## Abrir la instalación existente de esta laptop

1. Ejecutar `INICIAR_SNACKUP.cmd` desde esta copia.
2. Abrir [Alumnos](http://localhost:18080/), [Cocina](http://cocina.localhost:18080/) o [Administración](http://administracion.localhost:18080/).
3. Al terminar, ejecutar `DETENER_SNACKUP.cmd`. Los datos se conservan.

El inicio requiere la configuración privada y PostgreSQL existentes; no crea cuentas ni una base de demostración automáticamente. Después de cambiar el frontend, detener, ejecutar `COMPILAR_SNACKUP.cmd` y volver a iniciar. Los tres builds se comprueban como un conjunto.

[Instalación local y conservación de datos](INTEGRACION_LOCAL.md) · [Alumnos REST](ALUMNOS_REST.md) · [Registro institucional](REGISTRO_INSTITUCIONAL.md).

## Funciones y código

| Componente | Ubicación | Función |
|---|---|---|
| Alumnos | `lib/`, entrada `lib/main.dart` | Registro, catálogo, carrito, pedidos, recogida, chat y calificaciones |
| Cocina y Administración | `app/lib/`, entrada `main_portal_api.dart` | Operación de locales, existencias, pedidos, cierres, chat, opiniones y gestión institucional |
| API y tareas | `backend/snackup/` | Identidad y permisos, reglas transaccionales, medios, correo, notificaciones y tiempo real |
| Contratos | `backend/contracts/` | API V3 y compatibilidad de paneles |
| Operación local | `tools/` | Inicio, parada, compilación y verificación de respaldos |

La valoración de cafetería y las reseñas de platillos son independientes. Los métodos de pago registran la forma prevista; no realizan cobros bancarios. La identidad académica y la carrera requieren un padrón autorizado, además de verificar el correo.

## Despliegue y aceptación

Para Linux: [guía del contenedor integrado](backend/DESPLIEGUE_CONTENEDOR_UNICO.md), que incluye HTTPS, orígenes separados, configuración previa, persistencia y respaldo. Una copia del repositorio no sustituye la configuración privada del servidor. El entorno de captura de correo local no entrega mensajes al correo universitario.

El [informe de preparación de la entrega](docs/qa-preproduccion-2026-12-07.md) reúne los resultados de seguridad, pruebas Windows/Linux, navegadores y capacidad, con sus límites. La [validación de instalación y recuperación](docs/qa-instalacion-registro-2026-12-07.md) y el [recorrido de pedido, calificaciones y registro administrativo](docs/qa-calificaciones-registro-2026-12-07.md) documentan los recorridos funcionales. La capacidad con 2 CPU/2 GiB se evalúa con [este protocolo](docs/protocolo-pesimista-2cpu-2gib.md); no se debe deducir de que el acceso o la ruta de salud respondan.

La aceptación institucional requiere el servidor y DNS reales, entrega SMTP, padrón autorizado, pruebas físicas y medición en el hardware asignado. No se declara completada únicamente por una compilación o un workflow verde.

El ensayo del 7 de diciembre con 2 CPU/2 GiB **no aprobó 1,000 alumnos con actividad mixta**. Aprobar 300 lectores, ocho compras/s aisladas o 1,000 conexiones WSS por separado no sustituye ese resultado. Los detalles y las evidencias están en el informe de preparación.

## Desarrollo y pruebas

- Flutter 3.32.0/Dart 3.8 o la versión compatible verificada, con los lockfiles de cada proyecto. Ejecutar `flutter pub get --enforce-lockfile` y `flutter test --no-pub` en raíz y en `app/`.
- Python 3.12 con `backend/requirements.lock`. La suite completa requiere PostgreSQL, Redis y Caddy aislados: no ejecutarla sobre la base de uso diario.
- GitHub Actions ejecuta análisis y pruebas de ambos frontends, PostgreSQL, compilación Linux, navegadores y escenarios de carga separados. Los artefactos identifican el commit y el alcance.
- No subir secretos, padrones, bases, configuraciones privadas ni respaldos. No fusionar directamente en `main`, `develop` o la rama de respaldo.

Las fuentes Firebase antiguas se conservan por compatibilidad histórica; no son el arranque actual. [README original archivado](docs/HISTORICO_README_FIREBASE.md).
