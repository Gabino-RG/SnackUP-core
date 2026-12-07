# Preparación y validación de entrega · 7 de diciembre de 2026

Rama de trabajo: `codex/integracion-local-completa`. La última revisión publicada con sus jobs funcionales aprobados es `7eb8aab696af5a8740c0953dcbcf1c9bcfd099a4`, que incorpora la agrupación de actualizaciones del catálogo y conserva las correcciones anteriores. La comparación A/B de uno y dos workers de `2ae81a9` terminó: ambos perfiles completaron sus nueve escenarios válidos y ambos incumplieron los objetivos de capacidad. El nuevo frontend aprobó su comprobación integrada aislada y ya está instalado localmente; aún no equivale a una entrega institucional ni a capacidad aprobada. Se conservan tanto el baseline `0d4721c8c6126037d28bc1184b873e597d8a37a3` como los dos perfiles posteriores de `2ae81a9`. La rama de respaldo permanece en `006ef99e461d1ced33116ef338bcf3e9d7b2ec4d`. No hubo fusión en otras ramas ni despliegue institucional.

**Estado actual: validación funcional local aprobada; aceptación de producción pendiente.** `7eb8aab` aprobó CI funcional Linux y el frontend de Alumnos en el primer intento. La corrección de Mailpit conserva sus 33 controles Windows y el reinicio real; el backend no cambió entre `7351e99` y `7eb8aab`. La cobertura backend reúne 662 casos distintos entre ambas plataformas. El frontend de catálogo aprobó 103 pruebas VM, cuatro de Web Locks en Chrome, análisis REST y comprobación integrada real en 18180, con la limitación de actualización manual de Cocina descrita abajo. La instalación principal ya sirve el lote `1ec527bd035c4071bcdfbdb007f0de23`, con datos y servicios preservados. La carga A/B está cerrada con fallos en ambos perfiles. **No aprobado para 1,000 alumnos con actividad mixta en el perfil de 2 CPU/2 GiB.** La aceptación del entorno institucional sigue pendiente. Este informe no declara una aplicación libre de todo defecto ni sustituye pruebas en el servidor definitivo.

## Correcciones de esta entrega

- Dependencias: Pillow 13.0.0, dnspython 2.9.2, opentelemetry-api 1.45.2 y pyasn1 0.6.5. La auditoría inicial tenía 68 filas que correspondían a 49 avisos distintos, con 19 duplicados. Tras los parches, OSV no devolvió avisos para las 209 versiones exactas de paquetes PyPI/Pub consultadas. Se excluyen sistema operativo, SDK, contenedores y vulnerabilidades desconocidas. [Triaje y fuentes](../outputs/preproduccion-2026-12-07/dependencias-triaje.md), [auditoría corregida](../outputs/preproduccion-2026-12-07/dependencias-osv-corregidas.json).
- Medios: las dos rutas de carga solo habilitan decodificadores JPEG, PNG y WebP antes de interpretar el archivo. Conservan validación, límites de imagen, permisos y recodificación.
- Orígenes: Alumnos, Cocina y Administración reciben la misma validación estricta; se detectan equivalencias IDNA/IPv6 y se rechazan autoridades ambiguas o roles sobre el mismo hostname.
- Parada Linux: el supervisor espera el cierre del proxy y API antes de detener Redis.
- Respaldo Linux: un bundle se publica solo después de validar dump, medios y checksums; un fallo conserva respaldos anteriores y retira el temporal incompleto.
- Preflight: `backend/deploy/unified/preflight.py` comprueba configuración sin exponer secretos. Detecta dominios de ejemplo, secretos débiles/reutilizados, parámetros SMTP y VAPID opcional; no certifica entrega, DNS ni capacidad.
- CI: se añadieron análisis, pruebas y compilaciones de los paneles, consulta de avisos conocidos y 12 comprobaciones de acceso en dos motores y dos tamaños.
- Se incorporan las correcciones de instalación/recuperación y calificaciones documentadas en sus ensayos específicos del mismo día.

## Pruebas locales de la entrega inicial

| Grupo | Resultado | Alcance |
|---|---|---|
| Backend con PostgreSQL 17.11, Redis 7.4.11 y Caddy 2.11.8 | 562 aprobadas, 0 fallos, 2 omitidas | Suite completa con dependencias corregidas y fuentes estables. Las dos omisiones requieren Linux. |
| Alumnos Flutter | 79 aprobadas | Suite completa y análisis estático de la aplicación REST. |
| Cocina/Administración Flutter | 203 aprobadas | Suite completa, incluyendo layouts, teclado móvil, roles, errores y datos REST; análisis estático sin incidencias. |
| Herramientas de instalación/build | 24 aprobadas | Resolución de entorno y coherencia de compilaciones. |
| Edge 158.0.4370.61 | 6/6 | Accesos anónimos, capacidades y validación de formularios de tres portales a 1440×1000 y 390×844. |
| Compilaciones release | 3/3 | Alumnos, Cocina y Administración; lote `a9ca79172c31452eb606c638aca20383`. |

[Detalle por caso del backend](../outputs/preproduccion-2026-12-07/backend-postgres-07a7b49839674435b767340530875c7f/resultados.json), [log](../outputs/preproduccion-2026-12-07/backend-postgres-07a7b49839674435b767340530875c7f/pytest.log), [navegador local](../outputs/preproduccion-2026-12-07/navegador-edge-local.json).

Las 562 pruebas incluyen medios, preflight y las regresiones dirigidas; no se vuelven a sumar sus ejecuciones preliminares. El primer ensayo de 548 casos usó las dependencias anteriores y fuentes que cambiaron durante la ejecución: no es la validación final.

El intento de lanzar los binarios descargables de Chromium/WebKit en Windows no pudo iniciarlos porque faltaban sus ejecutables. Se conservó como fallo de preparación y se ejecutó Edge instalado, sin sustituir respuestas HTTP. Chromium y WebKit sí se comprobaron en Linux. Las capturas locales esperan a que termine la animación de validación de Flutter; no se modificó el color de la UI para la captura.

## GitHub Actions del candidato inicial `0d4721c`

| Ejecución | Resultado observado |
|---|---|
| [Alumnos](https://github.com/Gabino-RG/SnackUP-core/actions/runs/47898410582) | 79 pruebas, análisis y compilación aprobados. |
| [Cocina y Administración](https://github.com/Gabino-RG/SnackUP-core/actions/runs/47898410908) | 203 pruebas, análisis y dos compilaciones aprobados. |
| [PostgreSQL y contenedor Linux](https://github.com/Gabino-RG/SnackUP-core/actions/runs/47898409884) | Backend: 551 aprobadas, 13 omitidas exclusivamente por ser controles Windows del buzón. Auditoría OSV: 209 versiones, 0 avisos. |
| Contenedor del mismo workflow | Tres builds, supervisor, 42 comprobaciones HTTP/Socket.IO antes y otras 42 tras detener Redis y recuperar el contenedor. 12/12 accesos Chromium/WebKit en PC y tamaño móvil. |
| [Carga de 2 CPU/2 GiB](https://github.com/Gabino-RG/SnackUP-core/actions/runs/47898410764) | No aprobada: cinco de nueve escenarios pasan; fallan acceso por latencia, lecturas, ráfaga y operación mixta. Todas las mediciones fueron válidas, sin OOM ni reinicios. |

Las omisiones se complementan: Windows ejecutó los 13 controles de buzón y Linux ejecutó los dos de supervisor/backup GNU. La unión corresponde a **564 casos distintos**, no a 1,113 pruebas distintas. [Estado y artifacts](../outputs/produccion-2026-12-07/github-0d4721c/estado-ci.json).

Los navegadores CI aceptan el certificado autofirmado de pruebas; no acreditan HTTPS público. En el ensayo de carga, el cliente HTTP valida la CA temporal y el hostname por separado. Los formularios de CI no habilitan registro/recuperación cuando no hay SMTP, mientras el ensayo local usa captura SMTP real.

La publicación documental `c5c103a` repitió el contenedor sin cambiar el código de aplicación. En su primer intento, Chromium/Alumnos/PC agotó la espera de opciones de acceso; los otros once accesos aprobaron. La repetición del mismo job, código y umbrales aprobó los doce accesos y la recuperación de Redis. Se conserva el primer fallo y su causa no se atribuye sin evidencia: [intento inicial](../outputs/produccion-2026-12-07/github-c5c103a/estado-ci-attempt1.json), [repetición](../outputs/produccion-2026-12-07/github-c5c103a/estado-ci-attempt2.json).

## Corrección adicional del acceso web

La revisión posterior encontró un defecto independiente: si `navigator.locks.request` rechazaba su promesa antes de invocar la operación, `Future.wait` seguía esperando un resultado que nunca se completaría. Se cambió a propagación inmediata del error (`eagerError: true`), conservando la serialización de la renovación de sesión y sin compartir tokens entre pestañas.

Un runner Dart compilado desde la fuente real reprodujo el bloqueo antes del cambio y aprobó **4/4 casos en Edge** después: rechazo previo al callback, retorno, liberación tras error y serialización. [Comparación antes/después](../outputs/preproduccion-2026-12-07/web-locks-antes-despues.json). La suite nativa de Alumnos volvió a aprobar sus 79 casos. El test dedicado de navegador se incorpora explícitamente a CI; la preparación local con Flutter/Windows no llegó a ejecutar esos casos por un 404 de CanvasKit del SDK, por lo que se usó el runner Dart independiente. **No está demostrado que este defecto causara el timeout anterior de CI.**

La comprobación de navegadores conserva ahora diagnósticos acotados al fallar: fase, estados de recursos, errores por clase, disponibilidad de Web Locks y captura anónima. No registra cookies, tokens, cuerpos, URLs con parámetros ni nombres de bloqueos. Mantiene los mismos 60 segundos y no añade un reintento que convierta fallos en aprobaciones.

Se comprobó el diagnóstico abortando exclusivamente la petición de opciones de acceso en un navegador de prueba: el resultado siguió siendo fallido, guardó el error de red y la captura anónima, y la UI mostró su aviso de conexión. Es un [fallo inducido para verificar la instrumentación](../outputs/preproduccion-2026-12-07/diagnostico-fallo-inducido/validacion-instrumentacion.json), no un defecto espontáneo ni una prueba de carga.

Después del cambio se recompilaron los tres portales como lote `fb99778e0da34d9da8f72d26c4e3cf9a`, con huella de fuentes `20eac34b0767fc414043017838817168e49031bb2a425f0fbadf3d777d9529bf`. La instalación principal volvió a iniciar y [Edge aprobó nuevamente sus seis accesos](../outputs/preproduccion-2026-12-07/navegador-edge-lock-fix.json). Las compilaciones anteriores se conservan. Esta repetición no sustituye las pruebas físicas pendientes.

## GitHub Actions posterior: `0cfe499`

Los jobs funcionales ejecutados sobre `0cfe499de050721459659a250eeb0706cbbea0c8` aprobaron en su primer intento. Corresponden a la corrección de Web Locks y sus diagnósticos; **no incluyen los cambios de rendimiento publicados después en `2ae81a9`**.

| Ejecución | Resultado observado en ese SHA |
|---|---|
| [Alumnos](https://github.com/Gabino-RG/SnackUP-core/actions/runs/47908956811) | Análisis, 79 pruebas habituales, cuatro pruebas reales de Web Locks en Google Chrome 158.0.8127.88 y compilación release aprobados. |
| [Backend/PostgreSQL](https://github.com/Gabino-RG/SnackUP-core/actions/runs/47908956986/job/146940917475) | 551 aprobadas, 13 omisiones de controles exclusivos de Windows. OSV: 209 versiones exactas consultadas, cero avisos dentro de ese alcance. |
| [Contenedor Linux](https://github.com/Gabino-RG/SnackUP-core/actions/runs/47908956986/job/146940916886) | Tres portales compilados, dos pruebas de supervisor/backup Linux, 42 comprobaciones HTTP/Socket.IO antes y 42 después del reinicio, 12/12 formularios anónimos Chromium/WebKit en PC y tamaño móvil; limpieza aprobada. |
| [Carga pesimista](https://github.com/Gabino-RG/SnackUP-core/actions/runs/47908956313) | Omitida por no llevar el marcador de carga. **No es una prueba de carga aprobada**; permanece el resultado fallido de `0d4721c`. |

[Estado de CI y límites de interpretación](../outputs/produccion-2026-12-07/github-0cfe499/estado-ci.json), [manifiesto de artifacts con hashes comprobados](../outputs/produccion-2026-12-07/github-0cfe499/artifact-manifest.json). Los casos repetidos no se suman como pruebas distintas. Los formularios anónimos no prueban inicio de sesión ni pedidos; el certificado de prueba no acredita HTTPS institucional. El timeout del primer intento documental `c5c103a` conserva su resultado y su causa no demostrada.

## Candidato de rendimiento `2ae81a9` — comparación completada, capacidad no aprobada

La publicación incorpora cuatro cambios sobre `0cfe499`. Se midieron después en la comparación de uno y dos workers; ninguno aprobó todos los objetivos y se mantiene el ensayo anterior como referencia histórica:

- **Reserva de admisión para mutaciones:** con once plazas generales y una mutación simultánea, lecturas y accesos de login utilizan hasta diez plazas; queda capacidad para mutar cuando hay presión de lecturas. Se mantiene el semáforo general, la serialización de mutaciones, el plazo total de espera y la liberación al terminar la operación y su limpieza. `capacity=1` continúa funcionando. No se concede prioridad por roles declarados en cabeceras ni se omite autorización. La plaza reservada no se presta a lecturas cuando está ociosa; las mediciones posteriores abarcan el cambio completo, sin aislar el coste específico de esa reserva. Las consultas operativas de Cocina todavía comparten la clase de lecturas.
- **Paginación con menos consultas:** `_page_rows` evita `COUNT` únicamente cuando la primera página contiene menos elementos que el límite, incluida una primera página vacía. Conserva `COUNT` para páginas completas o posteriores, además de filtros, orden y formato de respuesta. La autorización continúa consultando el estado vigente; no se añadió una caché de permisos.
- **Diagnóstico de HTTP 503:** cada operación del generador registra un contador por código de error permitido o `UNKNOWN`. No guarda cuerpos, mensajes, tokens ni valores arbitrarios. Los tiempos, estados HTTP, políticas de reintento y criterios de aprobación se mantienen; registrar el origen de un rechazo no lo convierte en éxito.
- **Comparación A/B de uno y dos workers:** el marcador explícito `[load-2gib-ab]` prepara ambos perfiles del mismo SHA, con `fail-fast: false`, recursos y artifacts separados por perfil, y concurrencia separada por SHA/worker. El perfil predeterminado sigue usando uno. Ambos conservan app/PostgreSQL/TLS de 1,152/512/384 MiB, CPU 0–1, duraciones y SLO. Dos workers son procesos API: permiten hasta 30 conexiones de sus pools, dos mutaciones y cuatro verificadores Argon2 agregados, dentro del mismo presupuesto; no significan dos hilos. Debe compararse el hardware asignado a cada runner antes de atribuir diferencias únicamente a los workers.

Validación dirigida ya terminada:

| Grupo | Evidencia observada | Límite |
|---|---|---|
| Admisión e identidad/operaciones | 119 aprobadas, siete omitidas: seis requieren PostgreSQL y una Redis. Incluye 16 casos nuevos de admisión. Los tres casos de presión GET/login agotaban el plazo de la mutación antes y permiten ejecutarla después. | Ensayo dirigido con fixtures aislados; las omisiones se cubrieron después con PostgreSQL y Redis reales en la suite conjunta. |
| Paginación | 12/12 casos SQLite, incluyendo privacidad y revocación. Microperfil PostgreSQL 17.11: 3,240 GET secuenciales entre las variantes evaluadas; el ciclo locales/productos/pedidos vacíos pasa de 14 a 11 SELECT en la variante elegida. | ASGI dentro del proceso, sin red/TLS, concurrencia ni límite de dos CPU. No acredita capacidad para 1,000 usuarios. |
| Instrumentación y A/B | 119 casos distintos aprobados tanto con entorno predeterminado como con `WORKERS=2`; validación Compose real para selección omitida/uno/dos, mismo presupuesto, y rechazo de cuatro. | Comprueba el instrumento y su configuración; no ejecutó la carga de ninguno de los dos perfiles. |

Evidencia mínima: [admisión y skips exactos](../outputs/produccion-2026-12-07/admision-reserva-resultados.json), [microperfil de lecturas y decisión](../outputs/preproduccion-2026-12-07/perfil-lecturas-0fb63f4a353245cba881d066603f0d13/comparacion.json), [12 casos de paginación](../outputs/preproduccion-2026-12-07/lecturas-12-casos-sqlite.xml), [pruebas del instrumento A/B](../outputs/preproduccion-2026-12-07/worker-ab-tests.json), [configuración A/B](../outputs/preproduccion-2026-12-07/worker-ab-config-validation.json). Las dos selecciones de 119 casos cubren grupos diferentes y contienen regresiones reutilizadas; no se presenta su suma como cobertura distinta de toda la aplicación.

La nueva suite completa con PostgreSQL 17.11, Redis 7.4.11 y Caddy 2.11.8 terminó con **640 aprobadas, cero fallos y dos omisiones de controles exclusivos de Linux**, en 244.88 s de pytest. Las fuentes y las 85 versiones fijadas permanecieron estables; también se verificaron los 19 archivos adicionales de carga y workflows. La base temporal se eliminó, Redis dedicado se detuvo y la huella de la principal continuó idéntica: 30 tablas y 586 filas. [Resultado y casos](../outputs/preproduccion-2026-12-07/backend-postgres-8d31570a83f8437087509cdd7c0f75f2/resultados.json), [log](../outputs/preproduccion-2026-12-07/backend-postgres-8d31570a83f8437087509cdd7c0f75f2/pytest.log), [fuentes adicionales estables](../outputs/preproduccion-2026-12-07/fullsuite-extra-sources-result.json). Estos 640 incluyen las regresiones dirigidas; no se suman otra vez. Linux también aprobó sobre el SHA publicado, como se detalla a continuación. La matriz real de carga posterior concluyó sin modificar umbrales ni borrar el resultado fallido anterior. Las mejoras de código, los microperfiles y la aprobación del CI funcional **no autorizan declarar resuelto el objetivo de 1,000 alumnos**. La instalación y los datos principales no se utilizaron como base de carga; la aceptación física y los recursos de TI siguen pendientes según las secciones finales.

## CI funcional y navegador del candidato `2ae81a9`

El [workflow funcional de `2ae81a9`](https://github.com/Gabino-RG/SnackUP-core/actions/runs/47914014489) terminó aprobado en su **primer intento**, sin reejecuciones:

| Ejecución | Resultado observado |
|---|---|
| [Backend/PostgreSQL Linux](https://github.com/Gabino-RG/SnackUP-core/actions/runs/47914014489/job/146958856810) | **629 aprobadas**, 13 omisiones exclusivas de Windows, cero fallos; 249.15 s de pytest. OSV consultó 209 versiones exactas sin avisos conocidos dentro de su alcance. |
| [Contenedor Linux](https://github.com/Gabino-RG/SnackUP-core/actions/runs/47914014489/job/146958856131) | Tres portales compilados, dos pruebas del supervisor Linux, **42 comprobaciones HTTP/Socket.IO antes y 42 después** del reinicio controlado; **12/12 accesos anónimos** Chromium 151.0.7922.34 y WebKit 26.5, en PC y tamaño móvil. Limpieza aprobada. |
| Edge local 158.0.4370.61 | **6/6 accesos anónimos** de Alumnos, Cocina y Administración, a 1440×1000 y 390×844. Navegación y opciones de acceso HTTP 200; validación del formulario y capturas tras la animación. |

Windows ejecutó los 13 casos que Linux omite, y Linux ejecutó los dos que Windows omite: **640 + 2 y 629 + 13 corresponden a 642 casos distintos de esta revisión**, no a 1,269 casos diferentes. Los ensayos dirigidos y las repeticiones de navegador tampoco se suman como cobertura nueva.

[Resumen, jobs y límites](../outputs/produccion-2026-12-07/github-2ae81a9/estado-ci.json), [casos backend](../outputs/produccion-2026-12-07/github-2ae81a9/backend.xml), [historial del seguimiento](../outputs/produccion-2026-12-07/github-2ae81a9/history.json), [manifiesto y hashes de artifacts](../outputs/produccion-2026-12-07/github-2ae81a9/artifact-manifest.json), [Edge local 6/6](../outputs/produccion-2026-12-07/navegador-edge-2ae81a9-utf8.json). Capturas de ejemplo: [Administración en PC](../outputs/produccion-2026-12-07/navegador-edge-2ae81a9-utf8-capturas/edge-administracion-pc.png) y [Cocina en tamaño móvil](../outputs/produccion-2026-12-07/navegador-edge-2ae81a9-utf8-capturas/edge-cocina-movil.png).

La primera pasada local aprobó seis accesos, aunque algunas capturas mostraron texto a mitad de su animación. El [intento posterior `-estable`](../outputs/produccion-2026-12-07/navegador-edge-2ae81a9-estable.json) falló en los seis casos por un error al preparar la copia del script: `read_text()` sin codificación explícita interpretó UTF-8 como Windows-1252 y convirtió el selector `Contraseña` en `ContraseÃ±a`. La página y sus opciones respondían HTTP 200, pero el instrumento buscaba otro texto. Se corrigió la lectura y escritura de la copia a UTF-8 y se esperaron 1,200 ms únicamente antes de capturar; el ensayo aprobó seis accesos con las mismas aserciones y sin cambiar la aplicación. **Este fallo corresponde al instrumento local, no a una intermitencia demostrada de SnackUP**; tampoco explica el timeout histórico de `c5c103a`, cuya causa continúa sin demostrarse. Se conservan las tres pasadas y sus huellas en el [registro del método de captura](../outputs/produccion-2026-12-07/navegador-edge-2ae81a9-metodo.json).

Estos accesos siguen siendo pruebas de formularios anónimos: no acreditan pedidos autenticados, una prueba física de teléfono ni HTTPS institucional. La [carga A/B del mismo SHA](https://github.com/Gabino-RG/SnackUP-core/actions/runs/47914014773) concluyó con ambos perfiles fallidos. Cada uno creó y entregó 900 pedidos por HTTP, pero también registró 1,000 desconexiones inesperadas acumuladas y entregas WebSocket faltantes. No se demuestra que los cierres fueran simultáneos ni su causa. Las compras HTTP que finalizaron no convierten ese escenario en aprobado: después de los cierres ya no permanecía la carga original de 1,000 conexiones. Los resultados y las diferencias de hardware se consolidan en la sección de capacidad; el baseline fallido de `0d4721c` permanece documentado por separado.

## CI funcional posterior: `7351e99`

El [workflow de `7351e991b4af5f9490c1633956074045328ed475`](https://github.com/Gabino-RG/SnackUP-core/actions/runs/47916734896) aprobó los jobs funcionales en su **primer intento**. Esta revisión publica la corrección de propiedad del buzón local; todavía no incluye el candidato de catálogo descrito a continuación.

| Grupo | Resultado observado |
|---|---|
| [Backend/PostgreSQL Linux](https://github.com/Gabino-RG/SnackUP-core/actions/runs/47916734896/job/146968566392) | **629 aprobadas, 33 omitidas**, cero fallos; 167.52 s. Las 33 omisiones corresponden exclusivamente al control del buzón Windows. OSV consultó 209 versiones exactas sin avisos conocidos dentro de su alcance. |
| Windows: control del buzón | **33/33 aprobadas**, incluyendo los 20 casos nuevos y los 13 anteriores; procesos nativos comprobados con PowerShell 5.1 y 7. |
| [Contenedor Linux](https://github.com/Gabino-RG/SnackUP-core/actions/runs/47916734896/job/146968566732) | Tres portales compilados, dos controles del supervisor Linux, 42 comprobaciones HTTP/Socket.IO antes y otras 42 tras recuperar Redis, **12/12 accesos anónimos** en Chromium/WebKit y tamaños PC/móvil; limpieza aprobada. |

La comparación de los identificadores de casos en los XML confirma que los 629 aprobados en Linux y los 33 de Windows no se solapan: **662 casos backend distintos** en esta revisión. Los dos controles Linux ya están cubiertos por la suite; su repetición en el job del contenedor no añade casos nuevos. Tampoco se suman los 640 de la pasada Windows anterior ni las selecciones y repeticiones como pruebas distintas.

[Estado de CI](../outputs/produccion-2026-12-07/github-7351e99/estado-ci.json), [casos Linux](../outputs/produccion-2026-12-07/github-7351e99/backend.xml), [33 casos Windows](../outputs/produccion-2026-12-07/mailbox-ownership-after.xml), [manifiesto de artifacts](../outputs/produccion-2026-12-07/github-7351e99/artifact-manifest.json), [accesos de navegador](../outputs/produccion-2026-12-07/github-7351e99/browsers.json). Los accesos son anónimos y el certificado es de pruebas; no acreditan pedidos, teléfono físico ni HTTPS institucional. Este CI funcional no sustituye la carga A/B de `2ae81a9`.

## Actualizaciones de catálogo — comprobación real e instalación local

La revisión del tráfico real de las pantallas encontró que cada evento de producto invalidaba el estado general y podía hacer que varias vistas volvieran a consultar datos. El candidato separa las revisiones de catálogo y cafeterías de las urgentes de pedidos/chat. Agrupa los eventos de catálogo en una ventana fija con variación por cliente de 1,750 a 2,000 ms, que no se reinicia con cada evento; Home consulta destacados por cambios de producto y solo vuelve a pedir cafeterías cuando corresponde. Este plazo describe la programación de la notificación: no incluye la respuesta del servidor, la red ni la limitación de temporizadores del navegador en segundo plano.

Las lecturas GET de catálogo y reseñas públicas comparten únicamente la solicitud en curso cuando coinciden sesión y consulta normalizada. No se conservan respuestas completadas ni se almacenan permisos en una caché. Las lecturas privadas y la autenticación quedan fuera de esa agrupación. Si llega otra revisión durante una lectura, se obtiene un snapshot final, con un máximo de dos lecturas por Future y reconciliación posterior acotada si continúan los eventos. Favoritos, carrito y detalle mantienen un único vuelo de lectura por vista y una marca de actualización pendiente, conservan datos de la misma sesión al refrescar y descartan los de una sesión anterior. Las rutas ocultas posponen sus GET y se actualizan al volver.

**Resultados locales: 103/103 pruebas de Alumnos y análisis REST sin incidencias.** Son los 79 casos anteriores más 14 de catálogo y 10 de detalle, no 103 casos nuevos. Las regresiones usan `MockClient` para interceptar HTTP y una fixture de socket que invoca los callbacks registrados por la aplicación: comprueban conteos, temporizadores, errores, navegación, cambio de identidad, reseñas y lecturas lentas; **no son una prueba de PostgreSQL ni de entrega por una red real**. Los cuatro casos exclusivos de Web Locks en navegador no forman parte de esta suite VM.

[Resumen y huellas de fuentes](../outputs/preproduccion-2026-12-07/catalog-refresh-resultados.json), [suite completa](../outputs/preproduccion-2026-12-07/catalog-refresh-full-suite.log), [análisis REST](../outputs/preproduccion-2026-12-07/catalog-refresh-analyze-rest.log), [regresiones de catálogo](../test/student_catalog_refresh_test.dart), [regresiones de detalle](../test/student_product_refresh_test.dart). El análisis más amplio también encuentra nueve avisos informativos preexistentes en `business_home_screen.dart`, una pantalla heredada fuera de estas rutas REST; no se presentan como corregidos por este cambio.

Las notificaciones API de pedido/chat, resync, sesión y refresco manual no esperan la ventana de catálogo. Esto **no significa que el chat se dibuje inmediatamente**: la pantalla existente de chat consulta cada diez segundos y esta entrega conserva ese comportamiento. Tampoco las pruebas HTTP/Socket.IO del generador de carga ejecutan 1,000 aplicaciones Flutter con sus vistas y recargas; no acreditan ese número de alumnos usando Android o navegadores completos.

Los tres portales del candidato se compilaron en staging con Flutter 3.32.0, lote `1ec527bd035c4071bcdfbdb007f0de23` y huella de fuentes `73e086c3adc8f16f152b707092a34f3afb72b7a31fdb1c3c1656ff6744fc11bf`. La [compilación aislada](../outputs/preproduccion-2026-12-07/catalog-candidate-build.json) no sustituyó directorios servidos, no detuvo el servidor ni cambió la base de datos. La instalación principal mantuvo el lote anterior `fb99778e0da34d9da8f72d26c4e3cf9a` durante la preparación y las pruebas. Después de aprobar la comprobación real descrita a continuación, se publicó localmente el nuevo lote con verificación de preservación.

### Comprobación integrada real del catálogo

Se ejecutó Edge 158.0.4370.61 contra un clon PostgreSQL aislado en 18180, con HTTP y Socket.IO reales, sin interceptar respuestas ni simular eventos. La primera edición se hizo desde la pantalla de Cocina; la ráfaga posterior utilizó cinco escrituras API autorizadas para medir su agrupación, mientras Alumnos mostraba las actualizaciones.

| Caso | Persistencia y resultado en Alumnos | Consultas observadas |
|---|---|---|
| Cocina edita el precio desde su pantalla | $35.50 → $36.75, versión 18 → 19, valor persistido y visible; observado a los 2,436 ms. | Un evento `product.updated`, un GET de destacados y cero GET de cafeterías. |
| Cinco ediciones API durante 71 ms | Valores $37.01 a $37.05, versiones 20 a 24; último valor persistido y visible a los 2,425 ms. | Cinco eventos `product.updated`, un GET de destacados y cero GET de cafeterías. |
| Cocina consulta las ediciones realizadas externamente | Conservaba $36.75; tras pulsar **Actualizar catálogo** mostró el valor persistido $37.05. | Actualización manual aprobada; **no se observó actualización automática por esas ediciones externas**. |

Los dos tiempos son observaciones de estos recorridos, no percentiles ni garantías de latencia. Se revisaron tamaños 1440×1000 y 390×844 en Edge y se guardaron catorce capturas; el tamaño móvil **no es un teléfono físico**. Las seis escrituras incrementaron seis veces la versión del producto y conservaron su stock y nombre. La base principal mantuvo sus huellas de 30 tablas y 586 filas y su configuración; las sesiones, precio y registros transaccionales cambiaron únicamente en el clon de QA.

[Resultado de los recorridos reales y límites](../outputs/produccion-2026-12-07/catalogo-real/resultado.json), [preservación de la principal](../outputs/produccion-2026-12-07/catalogo-real/preservacion.json), [manifiesto de capturas y hashes](../outputs/produccion-2026-12-07/catalogo-real/manifest.json). Ejemplos: [Alumnos PC después de editar desde Cocina](../outputs/produccion-2026-12-07/catalogo-real/despues-ui-student-pc.png), [Alumnos móvil después de la ráfaga](../outputs/produccion-2026-12-07/catalogo-real/despues-rafaga-student-movil.png), [Cocina actualizada manualmente](../outputs/produccion-2026-12-07/catalogo-real/cocina-actualizada-movil.png). Tras la revisión se detuvo el entorno de QA en 18180 y se eliminó únicamente su base temporal: la [limpieza](../outputs/produccion-2026-12-07/catalogo-real/limpieza.json) verificó la propiedad de sus procesos, las huellas originales intactas y los tres portales principales operativos. Las evidencias y copias privadas se conservan. No se contactó SMTP, Push ni servicios institucionales y no se declara capacidad para 1,000 alumnos.

### Publicación comprobada en la instalación principal

Se verificaron dos copias íntegras del candidato antes de detener la API y el buzón mediante los scripts canónicos de PowerShell 5.1, **sin detener PostgreSQL**. Se sustituyeron exclusivamente los tres directorios de portales, bajo rutas verificadas sin enlaces ni junctions, y los anteriores quedaron conservados en `build/local-integrated/catalog-e9df56ce6b0146e6b2e0429ca160e005/previous`. La copia `recovery` verificada permite recuperar el candidato conservando fuentes y manifiestos; no fue necesario utilizarla.

La parada e inicio terminaron con código cero. `/health/ready` y `/health/integration` devolvieron HTTP 200 y estado `ready`; los nueve archivos HTTP comprobados de Alumnos, Cocina y Administración coincidieron con sus compilaciones. El verificador confirmó el lote `1ec527bd035c4071bcdfbdb007f0de23` y la huella `73e086c3adc8f16f152b707092a34f3afb72b7a31fdb1c3c1656ff6744fc11bf` en la configuración privada vigente.

Las huellas antes/después confirmaron **30 tablas y 586 filas, una imagen, 16 mensajes de Mailpit, configuración, migración y fuentes backend sin cambios**. PostgreSQL conservó su hora de inicio. No se ejecutó seed, recompilación ni reemplazo de fuentes durante la publicación. [Resultado de publicación y preservación](../outputs/produccion-2026-12-07/catalogo-publicacion-local.json). Esto verifica instalación y conservación local; no reemplaza los recorridos funcionales aislados ni la aceptación del servidor institucional.

## CI del frontend publicado: `7eb8aab`

La versión instalada se publicó únicamente en la rama integrada. Sus tres jobs funcionales aprobaron en el **primer intento**, sin reejecuciones:

| Grupo | Resultado observado |
|---|---|
| [Alumnos REST](https://github.com/Gabino-RG/SnackUP-core/actions/runs/47925717510) | Análisis limpio, **103/103 pruebas VM** y **4/4 Web Locks en Chrome real**, compilación release y comprobación del build REST. |
| [Backend/PostgreSQL Linux](https://github.com/Gabino-RG/SnackUP-core/actions/runs/47925717492) | **629 aprobadas, 33 omitidas** exclusivas de Windows. Las 33 ya aprobaron en Windows sobre las mismas fuentes backend. Auditoría de 209 versiones sin avisos conocidos en su alcance. |
| Contenedor del mismo workflow | Tres builds, dos controles del supervisor Linux, **42 comprobaciones HTTP/Socket.IO antes y 42 después** de recuperar Redis, **12/12 accesos anónimos** en Chromium/WebKit y tamaños PC/móvil; limpieza completada. |

[Extracto de Alumnos](../outputs/produccion-2026-12-07/github-7eb8aab/students-log-extract.txt), [casos backend](../outputs/produccion-2026-12-07/github-7eb8aab/backend.xml), [navegadores](../outputs/produccion-2026-12-07/github-7eb8aab/browsers.json) y [manifiesto de artifacts](../outputs/produccion-2026-12-07/github-7eb8aab/artifact-manifest.json). No se suman las repeticiones de las mismas suites como casos nuevos. El cambio no activó los workflows específicos de carga o de Paneles por sus filtros de rutas; no se presentan como aprobaciones nuevas. La carga A/B corresponde expresamente al backend de `2ae81a9` y no ejecuta las recargas Flutter incorporadas aquí.

## Datos y operación local

El respaldo/restauración aislado comprobó **30 tablas, 586 registros y una imagen**. Se copiaron y verificaron privadamente configuración, servicios y clave VAPID, además de la integridad y conteos del buzón Mailpit. La suite PostgreSQL eliminó únicamente su base temporal y detuvo su Redis; la huella de la principal permaneció idéntica.

[Resultado del respaldo](../outputs/preproduccion-2026-12-07/respaldo-restauracion-local.json). Los respaldos y credenciales están fuera de Git. La validación local no sustituye una restauración en la infraestructura de TI.

Se conservó el entorno Python anterior y una copia privada de `config.json`; después de validar el nuevo entorno solo se cambió `python_path` a `runtime/backend-security-20261207/Scripts/python.exe`. La instalación principal volvió a iniciar con el mismo PostgreSQL, claves, correo local y medios. [Disponibilidad final y versiones](../outputs/preproduccion-2026-12-07/instalacion-principal-final.json).

**Mailpit en PowerShell 5.1: corregido y comprobado localmente.** `Start-Process` añadía un espacio ASCII al final de la línea de argumentos y la comprobación de propiedad rechazaba el proceso que acababa de iniciar. `tools/manage_local_mailbox.ps1` ahora ignora exclusivamente espacios y tabuladores ASCII finales al comparar esa línea; conserva las verificaciones del ejecutable, argumentos, tiempo de creación, puertos y propiedad. Sigue rechazando parámetros adicionales, otro PID, puertos ajenos y relleno con saltos de línea o espacios no separables.

El subconjunto previo reprodujo **siete fallos y un aprobado**; después aprobaron **33/33 controles** —20 nuevos y 13 existentes— con pruebas nativas de proceso en PowerShell 5.1 y 7. [Resultados y alcance](../outputs/produccion-2026-12-07/mailbox-ownership-resultados.json), [fallos conservados](../outputs/produccion-2026-12-07/mailbox-ownership-before.xml), [33 controles aprobados](../outputs/produccion-2026-12-07/mailbox-ownership-after.xml). Son controles del lanzador local; no se suman todos como casos nuevos a los 642 del SHA anterior.

El [reinicio real usando Windows PowerShell 5.1](../outputs/produccion-2026-12-07/reinicio-powershell51-corregido.json), el mismo ejecutable del lanzador `INICIAR_SNACKUP.cmd`, también aprobó: parada e inicio con código cero, salud y archivos de los tres portales HTTP 200, PostgreSQL sin reiniciar, y huellas de base —30 tablas y 586 filas—, configuración, medios, compilaciones y buzón —16 mensajes— conservadas. Esta corrección posterior no estaba incluida en el CI de `2ae81a9`; se publicó y validó en `7351e99` según la sección anterior. No modifica la API, Flutter ni el rendimiento bajo carga y no invalida las mediciones Linux del SHA anterior. El reinicio es una comprobación de operación y preservación local, no una prueba de pedidos ni de recepción por un proveedor SMTP institucional.

## Capacidad medida y aceptación pendiente

Se mantiene el presupuesto combinado de **2,048 MiB**, CPU compartida 0–1 y ausencia de swap adicional. La distribución candidata es app 1,152 MiB, PostgreSQL 512 MiB y TLS 384 MiB; antes el proxy tenía 128 MiB y murió por OOM. No se aumentaron los umbrales de aprobación ni se declaró optimizada la saturación de CPU solo por cambiar memoria. El generador está fuera de ese presupuesto, por lo que no equivale a una VM completa de 2 GiB con su sistema operativo.

La instrumentación registra un escenario como no medible si la infraestructura ya está caída y rechaza mediciones con OOM/reinicio. En el baseline `0d4721c` los nueve escenarios fueron válidos. El mayor escalón de lectura aprobado fue **300 cuentas durante 90 s**; no equivale a 300 alumnos usando todas las funciones durante una jornada. Ocho compras/s aisladas y 1,000 WSS aislados sí aprobaron.

En ese baseline, con 1,000 cuentas en operación mixta se rechazaron **898 de 900 compras** y **9,376 de 81,654 lecturas**, con HTTP 503. No hubo pérdida de integridad ni falta de memoria; el pico combinado fue 1,252.67 MiB. Los tokens no habían caducado. Esto acredita un límite de rendimiento del perfil medido, no capacidad para 1,000 alumnos. El [informe original de carga](../outputs/produccion-2026-12-07/resultado-carga-2cpu-2gib-2026-12-07.md) conserva parámetros, tiempos, tasas, integridad y las limitaciones del diagnóstico.

La [comparación posterior completa](../outputs/produccion-2026-12-07/github-load-2ae81a9/comparacion.md) mide uno y dos procesos de API sobre `2ae81a9`, con las mismas CPU/RAM y criterios. **Ambos terminaron con cinco escenarios aprobados y cuatro fallidos; las nueve mediciones de cada perfil son válidas.** No hubo reejecución para sustituir fallos. El código de `backend/snackup` no cambió entre ese SHA y `7eb8aab`; las recargas del frontend nuevo no están ejercitadas por el generador.

| Métrica del escenario mixto | Un proceso API | Dos procesos API |
|---|---:|---:|
| Pedidos creados y entregados, incluido el drenaje | 900/900 | 900/900 |
| Aceptación en Cocina p95; objetivo < 10 s | 97.43 s | 10.44 s |
| Lecturas generales de alumnos con HTTP 503 | 10,472/81,939 | 185/124,728 |
| Desconexiones WSS inesperadas acumuladas | 1,000/1,000 | 1,000/1,000 |
| Eventos de pedidos recibidos / esperados | 14/3,619 | 119/3,620 |
| Pico conjunto de memoria de toda la secuencia | 1,173.54 MiB | 1,417.07 MiB |

Las entregas SQL no se perdieron, pero sí faltaron avisos y se incumplieron latencias. La caída de conexiones redujo la carga efectiva posterior: las 900 entregas no prueban esa misma actividad con 1,000 WSS permanentemente activos. Las lecturas de seguimiento de alumnos y las consultas de Cocina tienen otros denominadores, conservados por separado en el informe. Ningún candidato tuvo OOM, reinicios ni discrepancias SQL. En lecturas aisladas, el mayor escalón completamente aprobado siguió siendo 300 durante 90 s; 500 incumplió el margen de CPU y 1,000 también la latencia.

Los runners usaron CPU diferentes —Intel Xeon 8573C en el baseline, AMD EPYC 9V74 y 9V45 en los candidatos—. La comparación describe resultados; no atribuye las diferencias solo a admisión o cantidad de procesos. Tampoco demuestra la causa de los cierres WSS. El [diagnóstico pendiente](../outputs/produccion-2026-12-07/diagnostico-desconexiones-carga.md) especifica la instrumentación necesaria para distinguir cola, revalidación y transporte sin relajar autorización ni umbrales. **La capacidad de 1,000 alumnos sigue sin aprobarse en este perfil limitado.**

La [verificación de publicación de evidencias](../outputs/produccion-2026-12-07/validacion-bytes-evidencias.json) contrastó 66 archivos con sus manifests, tanto en disco como en los blobs preparados para Git. Se desactivó la conversión automática de finales de línea únicamente en las carpetas de artifacts y capturas: tres JSON de Windows conservan ahora sus bytes originales también en Git. No se reescribieron las métricas ni los hashes originales para forzar coincidencias.

En esta laptop no hay Docker disponible y WSL devuelve `REGDB_E_CLASSNOTREG`; por eso los límites se verifican mediante Docker/cgroups en GitHub.

## Teléfono físico

Se conectó un Samsung SM-S908E con Android 16 y Chrome 158 mediante depuración inalámbrica. El acceso de Alumnos se mostró en la pantalla real, con opciones de acceso HTTP 200 y contexto seguro `localhost`, sin emular el tamaño. La comprobación se interrumpió al cerrar Chrome desde las aplicaciones recientes, según el motivo de salida registrado por Android. No se presenta como fallo de SnackUP ni como aprobación de las funciones aún no comprobadas. Esta captura es anterior a la corrección adicional de Web Locks; la repetición completa con el último build está pendiente. El usuario se llevó el teléfono y autorizó continuar las comprobaciones independientes en la PC: no se intentará controlar el dispositivo ausente ni se sustituirá esa aceptación por un viewport móvil. [Registro parcial](../outputs/preproduccion-2026-12-07/android-fisico/resultado-parcial.json), [captura física](../outputs/preproduccion-2026-12-07/android-fisico/capturas/01-alumnos-acceso.png).

La aceptación institucional sigue requiriendo: servidor y DNS/HTTPS reales; SMTP con recepción confirmada; padrón autorizado; Push en los dispositivos y orígenes definitivos; carga con los recursos asignados; restauración en destino aislado y recepción de alertas operativas. Ninguna contraseña ni dato institucional se inventó para dar esos puntos por aprobados.
