# Preparación y validación de entrega · 7 de diciembre de 2026

Rama de trabajo: `codex/integracion-local-completa`. La última revisión publicada con sus jobs funcionales aprobados es `0cfe499de050721459659a250eeb0706cbbea0c8`. El candidato actual añade cambios locales de admisión, paginación e instrumentación todavía **EN VALIDACIÓN**. El ensayo completo de carga conservado corresponde a `0d4721c8c6126037d28bc1184b873e597d8a37a3`. La rama de respaldo permanece en `006ef99e461d1ced33116ef338bcf3e9d7b2ec4d`. No hubo fusión en otras ramas ni despliegue institucional.

**Estado actual: EN VALIDACIÓN.** Las revisiones anteriores tienen la evidencia funcional de Windows y Linux detallada abajo; los cambios actuales aprobaron la regresión conjunta de Windows y todavía necesitan completar Linux y la carga real. **No aprobado para 1,000 alumnos con actividad mixta en el perfil de 2 CPU/2 GiB.** La aceptación del entorno institucional sigue pendiente. Este informe no declara una aplicación libre de todo defecto ni sustituye pruebas en el servidor definitivo.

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

Los jobs funcionales ejecutados sobre `0cfe499de050721459659a250eeb0706cbbea0c8` aprobaron en su primer intento. Corresponden a la corrección de Web Locks y sus diagnósticos; **no incluyen la validación de los cambios locales de rendimiento descritos en la sección siguiente**.

| Ejecución | Resultado observado en ese SHA |
|---|---|
| [Alumnos](https://github.com/Gabino-RG/SnackUP-core/actions/runs/47908956811) | Análisis, 79 pruebas habituales, cuatro pruebas reales de Web Locks en Google Chrome 158.0.8127.88 y compilación release aprobados. |
| [Backend/PostgreSQL](https://github.com/Gabino-RG/SnackUP-core/actions/runs/47908956986/job/146940917475) | 551 aprobadas, 13 omisiones de controles exclusivos de Windows. OSV: 209 versiones exactas consultadas, cero avisos dentro de ese alcance. |
| [Contenedor Linux](https://github.com/Gabino-RG/SnackUP-core/actions/runs/47908956986/job/146940916886) | Tres portales compilados, dos pruebas de supervisor/backup Linux, 42 comprobaciones HTTP/Socket.IO antes y 42 después del reinicio, 12/12 formularios anónimos Chromium/WebKit en PC y tamaño móvil; limpieza aprobada. |
| [Carga pesimista](https://github.com/Gabino-RG/SnackUP-core/actions/runs/47908956313) | Omitida por no llevar el marcador de carga. **No es una prueba de carga aprobada**; permanece el resultado fallido de `0d4721c`. |

[Estado de CI y límites de interpretación](../outputs/produccion-2026-12-07/github-0cfe499/estado-ci.json), [manifiesto de artifacts con hashes comprobados](../outputs/produccion-2026-12-07/github-0cfe499/artifact-manifest.json). Los casos repetidos no se suman como pruebas distintas. Los formularios anónimos no prueban inicio de sesión ni pedidos; el certificado de prueba no acredita HTTPS institucional. El timeout del primer intento documental `c5c103a` conserva su resultado y su causa no demostrada.

## Candidato actual de rendimiento — EN VALIDACIÓN

Se preparan cuatro cambios sobre `0cfe499`, todavía sin un resultado de carga que permita reemplazar el ensayo fallido anterior:

- **Reserva de admisión para mutaciones:** con once plazas generales y una mutación simultánea, lecturas y accesos de login utilizan hasta diez plazas; queda capacidad para mutar cuando hay presión de lecturas. Se mantiene el semáforo general, la serialización de mutaciones, el plazo total de espera y la liberación al terminar la operación y su limpieza. `capacity=1` continúa funcionando. No se concede prioridad por roles declarados en cabeceras ni se omite autorización. La plaza reservada no se presta a lecturas cuando está ociosa; su costo de rendimiento necesita medición. Las consultas operativas de Cocina todavía comparten la clase de lecturas.
- **Paginación con menos consultas:** `_page_rows` evita `COUNT` únicamente cuando la primera página contiene menos elementos que el límite, incluida una primera página vacía. Conserva `COUNT` para páginas completas o posteriores, además de filtros, orden y formato de respuesta. La autorización continúa consultando el estado vigente; no se añadió una caché de permisos.
- **Diagnóstico de HTTP 503:** cada operación del generador registra un contador por código de error permitido o `UNKNOWN`. No guarda cuerpos, mensajes, tokens ni valores arbitrarios. Los tiempos, estados HTTP, políticas de reintento y criterios de aprobación se mantienen; registrar el origen de un rechazo no lo convierte en éxito.
- **Comparación A/B de uno y dos workers:** el marcador explícito `[load-2gib-ab]` prepara ambos perfiles del mismo SHA, con `fail-fast: false`, recursos y artifacts separados por perfil, y concurrencia separada por SHA/worker. El perfil predeterminado sigue usando uno. Ambos conservan app/PostgreSQL/TLS de 1,152/512/384 MiB, CPU 0–1, duraciones y SLO. Dos workers son procesos API: permiten hasta 30 conexiones de sus pools, dos mutaciones y cuatro verificadores Argon2 agregados, dentro del mismo presupuesto; no significan dos hilos. Debe compararse el hardware asignado a cada runner antes de atribuir diferencias únicamente a los workers.

Validación dirigida ya terminada:

| Grupo | Evidencia observada | Límite |
|---|---|---|
| Admisión e identidad/operaciones | 119 aprobadas, siete omitidas: seis requieren PostgreSQL y una Redis. Incluye 16 casos nuevos de admisión. Los tres casos de presión GET/login agotaban el plazo de la mutación antes y permiten ejecutarla después. | Pruebas locales con fixtures aislados; pendiente completar los servicios reales en la suite conjunta. |
| Paginación | 12/12 casos SQLite, incluyendo privacidad y revocación. Microperfil PostgreSQL 17.11: 3,240 GET secuenciales entre las variantes evaluadas; el ciclo locales/productos/pedidos vacíos pasa de 14 a 11 SELECT en la variante elegida. | ASGI dentro del proceso, sin red/TLS, concurrencia ni límite de dos CPU. No acredita capacidad para 1,000 usuarios. |
| Instrumentación y A/B | 119 casos distintos aprobados tanto con entorno predeterminado como con `WORKERS=2`; validación Compose real para selección omitida/uno/dos, mismo presupuesto, y rechazo de cuatro. | Comprueba el instrumento y su configuración; no ejecutó la carga de ninguno de los dos perfiles. |

Evidencia mínima: [admisión y skips exactos](../outputs/produccion-2026-12-07/admision-reserva-resultados.json), [microperfil de lecturas y decisión](../outputs/preproduccion-2026-12-07/perfil-lecturas-0fb63f4a353245cba881d066603f0d13/comparacion.json), [12 casos de paginación](../outputs/preproduccion-2026-12-07/lecturas-12-casos-sqlite.xml), [pruebas del instrumento A/B](../outputs/preproduccion-2026-12-07/worker-ab-tests.json), [configuración A/B](../outputs/preproduccion-2026-12-07/worker-ab-config-validation.json). Las dos selecciones de 119 casos cubren grupos diferentes y contienen regresiones reutilizadas; no se presenta su suma como cobertura distinta de toda la aplicación.

La nueva suite completa con PostgreSQL 17.11, Redis 7.4.11 y Caddy 2.11.8 terminó con **640 aprobadas, cero fallos y dos omisiones de controles exclusivos de Linux**, en 244.88 s de pytest. Las fuentes y las 85 versiones fijadas permanecieron estables; también se verificaron los 19 archivos adicionales de carga y workflows. La base temporal se eliminó, Redis dedicado se detuvo y la huella de la principal continuó idéntica: 30 tablas y 586 filas. [Resultado y casos](../outputs/preproduccion-2026-12-07/backend-postgres-8d31570a83f8437087509cdd7c0f75f2/resultados.json), [log](../outputs/preproduccion-2026-12-07/backend-postgres-8d31570a83f8437087509cdd7c0f75f2/pytest.log), [fuentes adicionales estables](../outputs/preproduccion-2026-12-07/fullsuite-extra-sources-result.json). Estos 640 incluyen las regresiones dirigidas; no se suman otra vez. Sigue pendiente ejecutar Linux y la matriz real de carga con fuentes identificadas, sin modificar umbrales ni borrar el resultado fallido anterior. Las mejoras de código, los microperfiles y la preparación de CI **no autorizan declarar resuelto el objetivo de 1,000 alumnos**. La instalación y los datos principales no se utilizaron como base de carga; la aceptación física y los recursos de TI siguen pendientes según las secciones finales.

## Datos y operación local

El respaldo/restauración aislado comprobó **30 tablas, 586 registros y una imagen**. Se copiaron y verificaron privadamente configuración, servicios y clave VAPID, además de la integridad y conteos del buzón Mailpit. La suite PostgreSQL eliminó únicamente su base temporal y detuvo su Redis; la huella de la principal permaneció idéntica.

[Resultado del respaldo](../outputs/preproduccion-2026-12-07/respaldo-restauracion-local.json). Los respaldos y credenciales están fuera de Git. La validación local no sustituye una restauración en la infraestructura de TI.

Se conservó el entorno Python anterior y una copia privada de `config.json`; después de validar el nuevo entorno solo se cambió `python_path` a `runtime/backend-security-20261207/Scripts/python.exe`. La instalación principal volvió a iniciar con el mismo PostgreSQL, claves, correo local y medios. [Disponibilidad final y versiones](../outputs/preproduccion-2026-12-07/instalacion-principal-final.json).

## Capacidad medida y aceptación pendiente

Se mantiene el presupuesto combinado de **2,048 MiB**, CPU compartida 0–1 y ausencia de swap adicional. La distribución candidata es app 1,152 MiB, PostgreSQL 512 MiB y TLS 384 MiB; antes el proxy tenía 128 MiB y murió por OOM. No se aumentaron los umbrales de aprobación ni se declaró optimizada la saturación de CPU solo por cambiar memoria. El generador está fuera de ese presupuesto, por lo que no equivale a una VM completa de 2 GiB con su sistema operativo.

La instrumentación registra un escenario como no medible si la infraestructura ya está caída y rechaza mediciones con OOM/reinicio. En esta ejecución los nueve escenarios fueron válidos. El mayor escalón de lectura aprobado fue **300 cuentas durante 90 s**; no equivale a 300 alumnos usando todas las funciones durante una jornada. Ocho compras/s aisladas y 1,000 WSS aislados sí aprobaron.

Con 1,000 cuentas en operación mixta se rechazaron **898 de 900 compras** y **9,376 de 81,654 lecturas**, con HTTP 503. No hubo pérdida de integridad ni falta de memoria; el pico combinado fue 1,252.67 MiB. Los tokens no habían caducado. Esto acredita un límite de rendimiento del perfil medido, no capacidad para 1,000 alumnos. El [informe completo de carga](../outputs/produccion-2026-12-07/resultado-carga-2cpu-2gib-2026-12-07.md) conserva parámetros, tiempos, tasas, integridad y las limitaciones del diagnóstico.

En esta laptop no hay Docker disponible y WSL devuelve `REGDB_E_CLASSNOTREG`; por eso los límites se verifican mediante Docker/cgroups en GitHub.

## Teléfono físico

Se conectó un Samsung SM-S908E con Android 16 y Chrome 158 mediante depuración inalámbrica. El acceso de Alumnos se mostró en la pantalla real, con opciones de acceso HTTP 200 y contexto seguro `localhost`, sin emular el tamaño. La comprobación se interrumpió al cerrar Chrome desde las aplicaciones recientes, según el motivo de salida registrado por Android. No se presenta como fallo de SnackUP ni como aprobación de las funciones aún no comprobadas. Esta captura es anterior a la corrección adicional de Web Locks; la repetición completa con el último build está pendiente. [Registro parcial](../outputs/preproduccion-2026-12-07/android-fisico/resultado-parcial.json), [captura física](../outputs/preproduccion-2026-12-07/android-fisico/capturas/01-alumnos-acceso.png).

La aceptación institucional sigue requiriendo: servidor y DNS/HTTPS reales; SMTP con recepción confirmada; padrón autorizado; Push en los dispositivos y orígenes definitivos; carga con los recursos asignados; restauración en destino aislado y recepción de alertas operativas. Ninguna contraseña ni dato institucional se inventó para dar esos puntos por aprobados.
