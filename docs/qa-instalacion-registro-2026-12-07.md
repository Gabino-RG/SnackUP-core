# Instalación local, registro y recuperación — 7 de diciembre de 2026

Rama: `codex/integracion-local-completa`. Alcance: unificar el arranque local y comprobar alta, confirmación de correo, autorización y recuperación de contraseña. No es una certificación de toda la aplicación, de capacidad de carga ni de producción.

La publicación posterior del candidato, la actualización de dependencias y las validaciones completas se registran en el [informe de preproducción](qa-preproduccion-2026-12-07.md). Este documento conserva los resultados y las compilaciones del ensayo original de instalación.

## Instalación resultante

Los tres portales usan una API y PostgreSQL 17.11, conservando sesiones y permisos por origen. El entorno Python ya no depende del entorno virtual de otra copia del proyecto. Los accesos antiguos de arranque remiten a esta misma instalación.

| Componente | Acceso |
|---|---|
| Alumnos | http://localhost:18080/ |
| Cocina | http://cocina.localhost:18080/ |
| Administración | http://administracion.localhost:18080/ |
| Correo capturado localmente | http://localhost:8025/ |

Usar `INICIAR_SNACKUP.cmd`, `DETENER_SNACKUP.cmd` y, después de cambios de código, `COMPILAR_SNACKUP.cmd`. La guía completa está en [INTEGRACION_LOCAL.md](../INTEGRACION_LOCAL.md).

La compilación publica los tres portales como un conjunto comprobado y conserva sus builds anteriores. El arranque rechaza fuentes desactualizadas y detecta cambios de configuración, intérprete o credenciales activas antes de reutilizar un proceso.

Lote final: `db6b3ccec7f4414ca185e2f888453679`.
SHA256 de fuentes del conjunto: `77a0681d238a5f396da73879f1923e0adee26115df371ea7e6e9dff66461de6f`.

## Protección de los datos

Antes de intervenir se creó un respaldo de **30 tablas, 612 filas y una imagen** y se comprobó su restauración en una base separada, comparando los datos. El respaldo y las configuraciones privadas están fuera de Git.

Las pruebas visuales utilizaron un clon PostgreSQL temporal, con un registro académico QA exclusivo de ese clon. Los formularios llamaron a la API real y los mensajes recorrieron SMTP hasta Mailpit. No se simularon respuestas exitosas ni se modificaron contraseñas de la instalación principal para el ensayo. El clon se eliminó al terminar, después de comprobar que las 30 tablas principales seguían idénticas a la instantánea inicial.

Tras iniciar y reiniciar la aplicación principal, se compararon nuevamente todas las tablas:

- **28 tablas sin cambios**, incluidas cuentas, contraseñas, padrón, locales, productos, pedidos, chats, opiniones, sesiones y tokens de verificación.
- Sin cambios en imágenes, conexión a la base, clave de sesiones ni configuración Push.
- El proceso normal de retención eliminó **24 eventos antiguos ya publicados** y **dos registros de entrega Push** de `outbox_events` y `push_deliveries`. Esas tablas operativas sí cambiaron; sus registros originales siguen incluidos en el respaldo verificado. La limpieza corresponde a `backend/snackup/jobs.py`, no al procedimiento de registro.
- Sin cambios en la referencia de respaldo `respaldo/2026-10-13-antes-restablecimiento`, que conserva el commit `006ef99e461d1ced33116ef338bcf3e9d7b2ec4d`. No se hizo push ni fusión.

Evidencia: [comparación de datos](../outputs/unificacion-local-2026-12-07/data-preservation.json).

## Casos funcionales desde las pantallas

Navegador: Edge con Playwright; vistas de 390 × 844 y 1440 × 1000. Se probaron formularios y navegación del build web real. Estas vistas no equivalen a una prueba física de teléfono en esta intervención.

| Caso | Resultado observado |
|---|---|
| Alta de alumno con coincidencia en el padrón del clon y aceptación de privacidad | Cuenta creada desde la UI y correo de confirmación recibido por SMTP local. |
| Acceso antes de confirmar el correo | Rechazado con HTTP 403 y explicación visible. |
| Confirmación del enlace recibido | HTTP 204; acceso posterior HTTP 200 y perfil académico visible. |
| Recuperación del alumno | Correo nuevo recibido; cambio de contraseña HTTP 204. |
| Sesión anterior y contraseña anterior tras restablecer | La sesión anterior vuelve al acceso; contraseña anterior rechazada con HTTP 401. |
| Reutilización del enlace consumido | Rechazada con HTTP 422 y mensaje de enlace expirado o utilizado. |
| Recuperación de la cuenta existente de Cocina | Correo con origen `cocina.localhost`; cambio y posterior acceso correctos. Solo se cambió la cuenta del clon. |
| Recuperación de la cuenta maestra de Administración | Correo con origen `administracion.localhost`; cambio y posterior acceso correctos. Solo se cambió la cuenta del clon. |
| Solicitud de nueva cuenta de Cocina | Alta y confirmación desde UI; acceso bloqueado con HTTP 403 hasta la autorización maestra. |
| Intento de asignar un local que ya tiene operador activo | Rechazado con HTTP 409; no sustituyó la cuenta existente. |
| Autorización y asignación a un local libre del clon | La cuenta maestra verificó la identidad QA, asignó el local y guardó la decisión. La nueva cuenta entró al tablero del local asignado. |
| Enlace de alumno abierto en la misma pestaña con diálogo anterior | Falló inicialmente: el diálogo ocultaba el formulario. Se corrigió y la repetición final mostró el formulario, retiró el token de la URL y guardó la contraseña con HTTP 204. |
| Enlace de Cocina y Administración abierto sobre otra pantalla | Tras la corrección, reemplazó la navegación anterior, retiró el token de la URL y completó ambos cambios con HTTP 204. |
| Acceso final con las contraseñas recuperadas en los tres portales | Tres respuestas HTTP 200 y pantallas privadas correspondientes visibles. |

La corrección escucha los nuevos enlaces de recuperación, descarta las rutas o diálogos que cubrían el formulario y reinicia su estado sin usar el token como clave de interfaz. Abrir el enlace no autentica al usuario ni envía el cambio de contraseña automáticamente.

La repetición final no registró errores JavaScript de página ni respuestas HTTP 5xx. Los dos eventos de página sin descripción de la primera pasada permanecen en el registro inicial; no se presentan como diagnóstico de un fallo diferente. Se conservan por separado las incidencias anteriores a la corrección.

No se hizo un alta nueva de administrador desde UI en este ensayo. Se verificaron la recuperación y acceso de la cuenta maestra, así como el circuito común de solicitudes y aprobación con una cuenta de Cocina. La autorización administrativa adicional está cubierta por pruebas automatizadas de identidad.

**Seguimiento del mismo día:** el [ensayo de calificaciones y registro administrativo](qa-calificaciones-registro-2026-12-07.md) completó posteriormente el alta desde UI, confirmación, bloqueo previo a la aprobación, autorización y comprobación de permisos de un administrador nuevo. Sus evidencias corresponden a otro clon temporal.

Evidencias:

- [Resultados de la repetición final](../outputs/unificacion-local-2026-12-07/browser-final.json).
- [Resultados iniciales](../outputs/unificacion-local-2026-12-07/browser-intermediate.json) y [peticiones sin cuerpos ni tokens](../outputs/unificacion-local-2026-12-07/requests.jsonl).
- [Recuperación corregida en móvil](../outputs/unificacion-local-2026-12-07/capturas/23-recuperacion-misma-pestana-corregida.png).
- [Cocina autorizada en móvil](../outputs/unificacion-local-2026-12-07/capturas/21-cocina-autorizada.png).
- [Alumnos, build final](../outputs/unificacion-local-2026-12-07/capturas/27-alumnos-version-final-movil.png).
- [Cocina, build final](../outputs/unificacion-local-2026-12-07/capturas/28-cocina-version-final-pc.png).
- [Administración, build final](../outputs/unificacion-local-2026-12-07/capturas/29-administracion-version-final-pc.png).

## Arranque y conservación entre reinicios

| Comprobación | Resultado |
|---|---|
| Inicio normal con configuración privada y Python dedicado | API, PostgreSQL y buzón listos. |
| Segundo inicio sin cambios | Reutilizó el mismo proceso; no creó otra instancia. |
| Parada con `-StopPostgres` | API, buzón y PostgreSQL propios detenidos; puertos 18080, 8025, 1025 y 55432 libres. |
| Nuevo inicio | Los servicios volvieron a estar listos y las tres páginas respondieron HTTP 200. |
| Correos antes/después | Ocho mensajes antes y ocho después; buzón persistente conservado. |
| Opciones de acceso | Contraseña y registro habilitados en los tres portales; Google permanece deshabilitado. |

Evidencia: [reinicio](../outputs/unificacion-local-2026-12-07/lifecycle-final.json) y [disponibilidad principal](../outputs/unificacion-local-2026-12-07/main-availability.json).

## Pruebas automatizadas y alcance pendiente

- Identidad, aislamiento de portales y configuración de servicios: **140 aprobadas**; cuatro casos de bloqueo PostgreSQL se separaron para ejecutarse con el motor real.
- Control del buzón y coherencia de compilaciones: **25 aprobadas**.
- Resolución y huella del entorno local, incluyendo rotación de secretos activos: **12 aprobadas**.
- Regresión Flutter de enlaces, navegación e identidad: **31 aprobadas**; análisis estático de los archivos afectados sin incidencias.
- Concurrencia de identidad en PostgreSQL real: **4 aprobadas**, en 2.49 segundos. Se comprobaron renovación simultánea de sesiones, bloqueo al aprobar solicitudes, bloqueo al importar el padrón y revocación concurrente durante una escritura del perfil. La base vacía temporal se eliminó al terminar. [Resultados](../outputs/unificacion-local-2026-12-07/identity-postgres-c0a892f825024bc9a74c36e4477756f3/resultados.json) y [log](../outputs/unificacion-local-2026-12-07/identity-postgres-c0a892f825024bc9a74c36e4477756f3/pytest.log).

En conjunto: **212 pruebas aprobadas**. Los cuatro casos inicialmente omitidos por falta de PostgreSQL en esa ejecución se ejecutaron después y aprobaron. Permanece una advertencia de deprecación de Starlette/httpx en pytest; no provocó fallos.

Los tests de unidad usan sus fixtures aislados; los casos visuales anteriores usaron PostgreSQL, API y SMTP reales del ensayo. Una respuesta de salud se usa únicamente para el control de procesos, no para acreditar el registro ni el cambio de contraseña.

**El correo se captura en esta laptop. No llega al buzón universitario.** Para operar institucionalmente siguen pendientes el remitente SMTP real, el padrón autorizado y el entorno de TI. El alumno requiere coincidencia activa entre correo y matrícula; el correo por sí solo no determina la carrera. Personal requiere confirmación y aprobación de la cuenta maestra. No se eliminaron esas validaciones para facilitar las pruebas.

Mailpit se mantiene solo en loopback, sin reenvío externo. El modo de captura sin TLS es explícito y exclusivo del lanzador local; el modo de proveedor conserva la exigencia de transporte cifrado.
