# Alumnos REST dentro de SnackUP integrado

Guía vigente desde el **7 de diciembre de 2026**. Alumnos, Cocina, Administración y backend forman parte de la misma versión local de trabajo. El procedimiento de instalación, compilación y conservación de datos está en [INTEGRACION_LOCAL.md](INTEGRACION_LOCAL.md).

## Arranque actual

Abrir `INICIAR_SNACKUP.cmd` desde la raíz y entrar en `http://localhost:18080/`. Cocina utiliza `http://cocina.localhost:18080/` y Administración `http://administracion.localhost:18080/`. Los tres portales se conectan a la API y PostgreSQL de la instalación integrada.

`tools/iniciar_backend.ps1` y `tools/abrir_alumnos.ps1` son accesos de compatibilidad al mismo arranque. Ya no inician el proxy de Alumnos en 8000 ni la API separada en 8001. La opción `-SinCompilar` no modifica el comportamiento: las compilaciones se hacen explícitamente con `COMPILAR_SNACKUP.cmd` y los servicios detenidos.

El integrado utiliza configuración privada exterior al repositorio, no `backend/.env`. Los datos de otros entornos Docker, Firebase o ensayos anteriores no se trasladan automáticamente.

## Rutas y funciones activas

La entrada `lib/main.dart` utiliza `AuthWrapper`, las pantallas de `lib/student/auth_screens.dart` y `StudentApi`. El contrato de Alumnos es `/api/v1`. Los archivos antiguos de pantallas de negocio y Firebase que permanezcan en el árbol no definen el acceso activo del alumno.

Funciones implementadas:

- Inicio y cierre de sesión, renovación, registro con padrón, reenvío de confirmación y recuperación de contraseña.
- Documentos de protección de datos y privacidad en el registro, con aceptación requerida por el formulario antes de habilitar Crear cuenta.
- Acceso de rol `ALUMNO`; las cuentas de Cocina y Administración utilizan sus propios portales y permisos.
- Locales, menú, búsqueda, productos, disponibilidad, imágenes y reseñas.
- Favoritos con notas y carrito persistido por el backend.
- Compra explícita por local, notas, medio de pago previsto y recogida programada cuando corresponde.
- Pedidos activos, historial, cancelación permitida por el estado, volver a pedir y código privado de recogida.
- Calificación de cafetería con aspectos separados, reseñas individuales de platillos y lectura de opiniones.
- Chat con Cocina y controles de suscripción a notificaciones.
- Actualizaciones Socket.IO y reconciliación REST al recuperar la conexión.

La presencia de una función en el código no acredita todas sus variantes. Los ensayos y sus límites están relacionados al final de esta guía.

## Identidad y correo de desarrollo

El dominio permitido de Alumnos es `utsjr.edu.mx`. Además se requiere coincidencia activa de correo y matrícula en el padrón y confirmación del correo. Carrera y grupo se obtienen del registro académico. Un correo con el dominio correcto no autoriza por sí solo el alta.

El correo local se captura en Mailpit, `http://localhost:8025/`; no se transmite a Internet. Registro, confirmación, recuperación y posterior acceso deben comprobarse desde las pantallas y sus mensajes correspondientes. El acuse genérico de registro no significa que una cuenta se haya creado.

La preparación actual del ensayo usa un clon temporal y un registro QA exclusivo de ese clon para conservar la base principal. No se cambian contraseñas de cuentas existentes ni se crean autorizaciones en la base principal para fabricar el recorrido. Véanse [REGISTRO_LOCAL.md](REGISTRO_LOCAL.md) y [REGISTRO_INSTITUCIONAL.md](REGISTRO_INSTITUCIONAL.md).

El modo de captura local y los proveedores SMTP usan configuraciones distintas. Incorporar el bloque SMTP local al archivo privado sin reemplazar push ni regenerar la clave VAPID. El diagnóstico de configuración y las consultas de salud no prueban recepción de correos ni de notificaciones.

## Sesión y dirección de la API

En web, `StudentApi` utiliza por defecto el mismo origen de la página más `/api/v1`. Al abrir `http://localhost:18080/`, las solicitudes se dirigen a `http://localhost:18080/api/v1`. No iniciar únicamente `flutter run` en un puerto aleatorio y asumir que ese servidor también ejecuta FastAPI.

El access token se mantiene en memoria y la renovación utiliza la cookie HttpOnly del backend. Web Locks coordina operaciones de sesión entre pestañas. Las contraseñas y los tokens no se guardan como preferencias de interfaz. Las identidades de los tres portales permanecen separadas por hostname.

Para dos alumnos diferentes, usar perfiles o contextos de navegador independientes: dos pestañas del mismo hostname comparten la sesión de ese perfil. El ensayo de un rol tampoco acredita los permisos de otro.

La distribución nativa Android/iOS y una instalación pública HTTPS requieren sus correspondientes SDK, configuración y pruebas. Esta guía describe la versión web local integrada.

## Compilaciones y pruebas de código

`COMPILAR_SNACKUP.cmd` prepara Alumnos, Cocina y Administración desde el mismo estado de fuentes, verifica sus manifiestos y conserva los builds previos antes de publicar el conjunto. El inicio rechaza una compilación ausente u obsoleta. La configuración privada no debe apuntar a builds de otra copia.

Para preparar paquetes o ejecutar pruebas de Alumnos desde la raíz:

```powershell
flutter pub get --enforce-lockfile
flutter test --no-pub
```

Los paneles tienen sus propias dependencias y pruebas en `app/`. Las pruebas unitarias y de widgets se reportan por separado del recorrido real del navegador. No es necesario configurar Firebase para los accesos REST actuales.

## Reglas del pedido y las calificaciones

- El carrito puede contener varios locales; cada compra confirma explícitamente uno.
- El backend valida identidad, precio, cantidad, disponibilidad y total; la interfaz no confirma un importe inventado.
- La clave de idempotencia conserva la identidad de la compra al recuperar una respuesta perdida. El intento debe resolverse antes de crear otro del mismo local.
- Los cambios concurrentes del carrito o de un producto requieren reconciliación; no se debe presentar un segundo pedido como solución a una respuesta perdida.
- El código de recogida pertenece al pedido y se valida desde Cocina. La matrícula no sustituye ese código.
- Efectivo, Tarjeta, Transferencia y ValeComida registran el método previsto. La aplicación no ejecuta cargos bancarios ni acredita transferencias por seleccionar una opción.
- La valoración de cafetería y las reseñas de platillos son operaciones distintas. El dashboard administrativo recibe las opiniones de cafetería; no debe interpretarse una reseña de producto como si alimentara ese mismo agregado.

El ensayo posterior del 7 de diciembre comprobó desde las pantallas ambas acciones y sus peticiones: dos reseñas de platillos no modificaron las opiniones administrativas; las valoraciones de cafetería sí aparecieron con sus aspectos y filtros académicos. Se aclararon los textos, se separaron los borradores por producto y el detalle del pedido ahora recuerda los productos reseñados al reabrirlo. [Resultados y capturas](docs/qa-calificaciones-registro-2026-12-07.md).

El backend conserva por compatibilidad V3.2 el cuerpo `{stars, comment}` en `/orders/{id}/reviews` como alias de valoración de cafetería. La UI actual envía las reseñas de productos con `{reviews: [...]}` y usa `/rating` para la cafetería. El síntoma histórico no se reprodujo en este recorrido; no se atribuye una causa al incidente antiguo ni se modificaron sus datos.

## Ensayos aislados e instrucciones antiguas

`tools/run_student_fixture.py` y `tools/serve_students.mjs` pertenecen a procedimientos de desarrollo o ensayos anteriores. No son el inicio de la base PostgreSQL conservada y no deben ejecutarse sobre los puertos de la instalación integrada para aparentar que se está probando esa misma base. Una prueba aislada debe identificar explícitamente su configuración, base y puertos y conservarse separada de los datos principales.

Se retiraron de esta guía los comandos antiguos que reutilizaban 18080 con un fixture SQLite y las credenciales ficticias que pertenecían a otros entornos. Las fuentes y evidencias históricas se conservan en el repositorio; no se borran sus registros para sustituir resultados.

## Evidencia y alcance

- [Pruebas de catálogo, navegación, mensajes y paginación](docs/qa-catalogo-alumnos-cocina-2026-11-06.json).
- [Recorridos integrados, QR y Android](docs/qa-integracion-2026-11-06.md).
- [Privacidad y sesiones](docs/qa-privacidad-2026-11-06.json).
- [Correo en el ensayo del 6 de noviembre](docs/qa-correo-2026-11-06.json).
- [Accesos separados por rol](docs/ACCESOS_SEPARADOS.md).

Cada archivo acredita únicamente el entorno, revisión y casos que describe. La guía actual no anuncia como aprobada una comprobación de UI que todavía no tenga su evidencia correspondiente.
