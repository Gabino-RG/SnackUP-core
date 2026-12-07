# Validación completa del backend · 7 de diciembre de 2026

## Resultado final de Windows

**562 pruebas aprobadas, cero fallos y dos omitidas** en 254.485 segundos. Se ejecutó `pytest tests` completo con PostgreSQL 17.11, Redis 7.4.11 y Caddy 2.11.8 reales. El entorno Python privado `backend-security-20261207` coincide con los 85 paquetes de `backend/requirements.lock`; no se usó el entorno antiguo para esta aprobación.

Las fuentes examinadas y el lock no cambiaron durante la pasada final. Hash del lock: `3f6aaf33aeb9e6534af5ac9855a25c49e7fdf0414e73f606ebf35cded3a4f2ee`.

- [Resultados por caso, versiones y huellas](backend-postgres-07a7b49839674435b767340530875c7f/resultados.json).
- [Log de pytest sin credenciales](backend-postgres-07a7b49839674435b767340530875c7f/pytest.log).
- [Validación de respuestas del contrato](backend-postgres-07a7b49839674435b767340530875c7f/contract-responses.json): 43/43 operaciones de paneles observadas, 1,182 respuestas comprobadas y 12/12 operaciones de extensiones observadas. Esta métrica no representa la cobertura de todas las rutas V3.
- `python -m ruff check snackup tests deploy load`: aprobado con el entorno corregido.

## Omisiones de Windows

1. `tests.test_unified_deploy::test_failed_child_is_detected_and_remaining_processes_are_stopped`: requiere grupos de procesos POSIX; Windows no permite demostrar ese comportamiento del supervisor Linux.
2. `tests.test_backup_bundle::test_backup_publishes_valid_pair_and_relative_checksums`: el shell de Git disponible no incluye GNU `sha256sum`. Los tres casos de fallo del empaquetado sí se ejecutaron; esa pasada de Windows no acredita el éxito Linux.

Las pruebas de Redis y de proxy Caddy no se omitieron. Al terminar el ensayo local quedaron pendientes esas dos comprobaciones de Linux; ambas se ejecutaron posteriormente con éxito, como se detalla a continuación. Se conserva el resultado original de Windows con sus omisiones.

## Complemento Linux del candidato publicado

El candidato `0d4721c8c6126037d28bc1184b873e597d8a37a3`, de la rama `codex/integracion-local-completa`, completó el [workflow de PostgreSQL y contenedor](https://github.com/Gabino-RG/SnackUP-core/actions/runs/47898409884). El [job del backend](https://github.com/Gabino-RG/SnackUP-core/actions/runs/47898409884/job/146907091628) obtuvo **551 aprobadas, cero fallos y 13 omitidas**, en **272.517 segundos** según su JUnit. Las 13 omisiones pertenecen exclusivamente a `test_local_mailbox_control`, que ejecuta controles de PowerShell/Windows.

Se compararon los identificadores de todos los casos de [JUnit Linux](../produccion-2026-12-07/github-0d4721c/backend.xml) con los resultados de Windows: ambos enumeran los mismos **564 casos**. Los 13 omitidos en Linux aprobaron en Windows y los dos omitidos en Windows aprobaron en Linux. Por tanto, la unión tiene **564 casos distintos aprobados al menos en su plataforma aplicable**, no 1,113 pruebas distintas. Esto complementa las plataformas; no afirma que todos los casos se ejecutaran en un único sistema operativo.

Los 81 archivos de código, pruebas y contratos registrados en la pasada de Windows corresponden al contenido del candidato publicado, normalizando únicamente CRLF/LF. El lock de Linux tiene SHA-256 `57b33068dfa5a12145886049fa352b14aed7b17ca88989cf56c32d797f2a2787`; la diferencia respecto al hash local indicado arriba también se debe solo a esos finales de línea, no a versiones distintas.

El [job del contenedor](https://github.com/Gabino-RG/SnackUP-core/actions/runs/47898409884/job/146907090674) también terminó correctamente:

- Tres compilaciones de portales y dos comprobaciones del supervisor dentro de la imagen Linux.
- [42 comprobaciones HTTP/Socket.IO iniciales](../produccion-2026-12-07/github-0d4721c/smoke.json) y [42 posteriores a la parada de Redis y recuperación del contenedor](../produccion-2026-12-07/github-0d4721c/smoke-after-restart.json), todas correctas.
- [12/12 comprobaciones de acceso](../produccion-2026-12-07/github-0d4721c/browsers.json): Alumnos, Cocina y Administración, Chromium 151.0.7922.34 y WebKit 26.5, en 1440 × 1000 y 390 × 844. Son pantallas anónimas y capacidades de acceso; no un recorrido autenticado completo. Los navegadores aceptaron el certificado autofirmado de CI, por lo que no acreditan HTTPS institucional.
- [Auditoría de dependencias](../produccion-2026-12-07/github-0d4721c/dependency-audit.json): 209 versiones exactas consultadas, cero avisos devueltos. Su alcance excluye sistema operativo, SDK, contenedores y vulnerabilidades desconocidas.

El [estado de CI y la procedencia de artifacts](../produccion-2026-12-07/github-0d4721c/estado-ci.json) registra los jobs y el SHA del candidato. Se comprobaron las huellas de los ZIP descargados: `backend-postgres.zip` coincide con `cba564135c4f7455750083081c140242671ad21d650cf21a203604ca8eba857e`; `unified-container.zip` coincide con `c841e6d28224f2368f4ff7bab81257c0b6a7037106b03de1edecd99a5cfd6d91`. Se enlazan las evidencias extraídas, sin requerir publicar esos ZIP.

La aceptación de capacidad de 1,000 alumnos con 2 CPU/2 GiB es otro ensayo: no se deduce de estas suites. Consultar el [informe general de preproducción](../../docs/qa-preproduccion-2026-12-07.md) para su estado y las dependencias institucionales pendientes.

## Aislamiento y conservación

La suite usó una base PostgreSQL nueva y vacía, con nombre aleatorio y prefijo exclusivo, dentro del cluster local verificado. Redis se inició en un puerto efímero de loopback, con contraseña temporal y sin persistencia. El proceso de pruebas terminó antes de eliminar exclusivamente esa base y detener ese Redis. Las huellas de la principal fueron idénticas antes y después: 30 tablas y 586 registros.

La suite usa fixtures aislados y clientes de prueba; no acredita por sí sola recorridos de navegador, notificaciones físicas, entrega externa de correo ni capacidad con 1,000 alumnos.

## Respaldo y restauración local

Durante una ventana con API y buzón detenidos se verificó una restauración aislada de las 30 tablas/586 registros y una imagen. También se copiaron y comprobaron los tres archivos privados necesarios para la configuración actual, incluida la clave WebPush; permanecen fuera del repositorio. El buzón Mailpit se restauró a un archivo nuevo mediante la API de backup SQLite, con integridad y conteos coincidentes.

[Resultado de respaldo/restauración](respaldo-restauracion-local.json). No se sustituyó la base original ni se sobrescribieron sus archivos. Este ensayo verifica la instalación local; no es una restauración en el servidor institucional pendiente.

## Intentos conservados

- `backend-postgres-bf4051db47d048ca98d7c1904337e4d5`: preparación fallida antes de ejecutar tests porque Redis/Cygwin no aceptaba una ruta Windows con barras inversas. Se corrigió el runner para usar una ruta relativa dentro de su directorio privado; base y proceso temporales retirados.
- `backend-postgres-ea382743384b47f09dfeb6dadfdb4815`: pasada inicial, 548 aprobadas y dos omitidas. Durante ella se modificaron dependencias y validadores para corregir hallazgos; se conserva como antecedente y no se suma al resultado final ni acredita la revisión final.

El runner reproducible es [run_backend_suite.py](run_backend_suite.py). Requiere la configuración privada verificada y permite `--python` únicamente para un entorno existente bajo el runtime privado; no cambia la configuración de la aplicación principal.
