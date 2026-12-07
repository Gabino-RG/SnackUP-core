# Preparación y validación de entrega · 7 de diciembre de 2026

Código del candidato: `0d4721c8c6126037d28bc1184b873e597d8a37a3`, rama `codex/integracion-local-completa`. La rama de respaldo permanece en `006ef99e461d1ced33116ef338bcf3e9d7b2ec4d`. No hubo fusión en otras ramas ni despliegue institucional.

**Estado:** candidato funcional validado en Windows y Linux; la aceptación de capacidad y del entorno institucional se registra por separado. Este informe no declara una aplicación libre de todo defecto ni sustituye pruebas en el servidor definitivo.

## Correcciones de esta entrega

- Dependencias: Pillow 13.0.0, dnspython 2.9.2, opentelemetry-api 1.45.2 y pyasn1 0.6.5. La auditoría inicial tenía 68 filas que correspondían a 49 avisos distintos, con 19 duplicados. Tras los parches, OSV no devolvió avisos para las 209 versiones exactas de paquetes PyPI/Pub consultadas. Se excluyen sistema operativo, SDK, contenedores y vulnerabilidades desconocidas. [Triaje y fuentes](../outputs/preproduccion-2026-12-07/dependencias-triaje.md), [auditoría corregida](../outputs/preproduccion-2026-12-07/dependencias-osv-corregidas.json).
- Medios: las dos rutas de carga solo habilitan decodificadores JPEG, PNG y WebP antes de interpretar el archivo. Conservan validación, límites de imagen, permisos y recodificación.
- Orígenes: Alumnos, Cocina y Administración reciben la misma validación estricta; se detectan equivalencias IDNA/IPv6 y se rechazan autoridades ambiguas o roles sobre el mismo hostname.
- Parada Linux: el supervisor espera el cierre del proxy y API antes de detener Redis.
- Respaldo Linux: un bundle se publica solo después de validar dump, medios y checksums; un fallo conserva respaldos anteriores y retira el temporal incompleto.
- Preflight: `backend/deploy/unified/preflight.py` comprueba configuración sin exponer secretos. Detecta dominios de ejemplo, secretos débiles/reutilizados, parámetros SMTP y VAPID opcional; no certifica entrega, DNS ni capacidad.
- CI: se añadieron análisis, pruebas y compilaciones de los paneles, consulta de avisos conocidos y 12 comprobaciones de acceso en dos motores y dos tamaños.
- Se incorporan las correcciones de instalación/recuperación y calificaciones documentadas en sus ensayos específicos del mismo día.

## Pruebas locales definitivas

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

## GitHub Actions del candidato

| Ejecución | Resultado observado |
|---|---|
| [Alumnos](https://github.com/Gabino-RG/SnackUP-core/actions/runs/47898410582) | 79 pruebas, análisis y compilación aprobados. |
| [Cocina y Administración](https://github.com/Gabino-RG/SnackUP-core/actions/runs/47898410908) | 203 pruebas, análisis y dos compilaciones aprobados. |
| [PostgreSQL y contenedor Linux](https://github.com/Gabino-RG/SnackUP-core/actions/runs/47898409884) | Backend: 551 aprobadas, 13 omitidas exclusivamente por ser controles Windows del buzón. Auditoría OSV: 209 versiones, 0 avisos. |
| Contenedor del mismo workflow | Tres builds, supervisor, 42 comprobaciones HTTP/Socket.IO antes y otras 42 tras detener Redis y recuperar el contenedor. 12/12 accesos Chromium/WebKit en PC y tamaño móvil. |
| [Carga de 2 CPU/2 GiB](https://github.com/Gabino-RG/SnackUP-core/actions/runs/47898410764) | En curso al preparar este informe; no aprobada todavía. |

Las omisiones se complementan: Windows ejecutó los 13 controles de buzón y Linux ejecutó los dos de supervisor/backup GNU. La unión corresponde a **564 casos distintos**, no a 1,113 pruebas distintas. [Estado y artifacts](../outputs/produccion-2026-12-07/github-0d4721c/estado-ci.json).

Los navegadores CI aceptan el certificado autofirmado de pruebas; no acreditan HTTPS público. En el ensayo de carga, el cliente HTTP valida la CA temporal y el hostname por separado. Los formularios de CI no habilitan registro/recuperación cuando no hay SMTP, mientras el ensayo local usa captura SMTP real.

## Datos y operación local

El respaldo/restauración aislado comprobó **30 tablas, 586 registros y una imagen**. Se copiaron y verificaron privadamente configuración, servicios y clave VAPID, además de la integridad y conteos del buzón Mailpit. La suite PostgreSQL eliminó únicamente su base temporal y detuvo su Redis; la huella de la principal permaneció idéntica.

[Resultado del respaldo](../outputs/preproduccion-2026-12-07/respaldo-restauracion-local.json). Los respaldos y credenciales están fuera de Git. La validación local no sustituye una restauración en la infraestructura de TI.

Se conservó el entorno Python anterior y una copia privada de `config.json`; después de validar el nuevo entorno solo se cambió `python_path` a `runtime/backend-security-20261207/Scripts/python.exe`. La instalación principal volvió a iniciar con el mismo PostgreSQL, claves, correo local y medios. [Disponibilidad final y versiones](../outputs/preproduccion-2026-12-07/instalacion-principal-final.json).

## Capacidad y aceptación pendiente

Se mantiene el presupuesto combinado de **2,048 MiB**, CPU compartida 0–1 y ausencia de swap adicional. La distribución candidata es app 1,152 MiB, PostgreSQL 512 MiB y TLS 384 MiB; antes el proxy tenía 128 MiB y murió por OOM. No se aumentaron los umbrales de aprobación ni se declaró optimizada la saturación de CPU solo por cambiar memoria. El generador está fuera de ese presupuesto, por lo que no equivale a una VM completa de 2 GiB con su sistema operativo.

La instrumentación ahora registra un escenario como no medible si la infraestructura ya está caída y rechaza mediciones con OOM/reinicio. Corregir la instrumentación no demuestra capacidad: debe consultarse el resultado completo de la ejecución indicada.

En esta laptop no hay Docker disponible y WSL devuelve `REGDB_E_CLASSNOTREG`; por eso los límites se verifican mediante Docker/cgroups en GitHub. El teléfono físico se está conectando mediante depuración inalámbrica por solicitud del usuario; aún no se acredita como probado en este informe.

La aceptación institucional sigue requiriendo: servidor y DNS/HTTPS reales; SMTP con recepción confirmada; padrón autorizado; Push en los dispositivos y orígenes definitivos; carga con los recursos asignados; restauración en destino aislado y recepción de alertas operativas. Ninguna contraseña ni dato institucional se inventó para dar esos puntos por aprobados.
