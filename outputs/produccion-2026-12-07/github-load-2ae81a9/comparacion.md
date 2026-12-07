# Resultado final: carga con 2 CPU lógicas y 2 GiB

**7 de diciembre de 2026. Ninguno de los tres perfiles acredita 1,000 alumnos simultáneos con los criterios definidos.** Los dos perfiles nuevos finalizaron: cada uno aprobó 5 de 9 escenarios y falló los otros 4. Las nueve mediciones de cada perfil son válidas. Es un fallo de aceptación de capacidad, no una medición cancelada ni un timeout de preparación. No se repitió el workflow para sustituir estos resultados.

El candidato medido es `2ae81a9e342d35546ec5f165d0348a3aef485207`. Los cambios posteriores del frontend y su CI funcional quedan fuera de esta medición. Se conserva el baseline fallido `0d4721c8c6126037d28bc1184b873e597d8a37a3` y los artifacts de ambos perfiles.

## Ejecuciones y recursos

| Perfil | Ejecución real | CPU del runner | Procesos API | Pico conjunto de memoria |
|---|---|---|---:|---:|
| Baseline | [47898410764 / job146907103063](https://github.com/Gabino-RG/SnackUP-core/actions/runs/47898410764/job/146907103063) | Intel Xeon Platinum 8573C | 1 | 1,252.67 MiB |
| Candidato, 1 proceso | [47914014773 / job146958856385](https://github.com/Gabino-RG/SnackUP-core/actions/runs/47914014773/job/146958856385) | AMD EPYC 9V74 80-Core | 1 | 1,173.54 MiB |
| Candidato, 2 procesos | [47914014773 / job146958856929](https://github.com/Gabino-RG/SnackUP-core/actions/runs/47914014773/job/146958856929) | AMD EPYC 9V45 96-Core | 2 | 1,417.07 MiB |

Los tres servicios comparten las CPU lógicas **0–1**; el generador usa **2–3**. No son dos CPU por contenedor. Los límites efectivos de cgroup, sin swap adicional, son app **1,152 MiB**, PostgreSQL **512 MiB** y TLS **384 MiB**: **2,048 MiB** en conjunto. Redis está dentro del contenedor app. El sistema operativo del host, Docker, el generador y la compilación quedan fuera del presupuesto; esto no prueba que una máquina virtual completa de 2 GiB tenga memoria suficiente.

En los candidatos permanecieron estables los PID de la API: **14** con un proceso y **14/15** con dos. El pool API máximo es de 15 conexiones por proceso: **15/30** agregadas; la concurrencia de mutaciones es **1/2** agregada y la de verificadores Argon2 es **2/4**. Los límites por proceso no se redujeron para la muestra de dos procesos. El presupuesto total de CPU/RAM permaneció idéntico. Los procesos y los hilos no son equivalentes: Docker `PIDs` cuenta tareas del contenedor, no un número fijo de hilos de la aplicación.

Los límites se verificaron durante toda la carga: **sin OOM, reinicios ni incumplimiento de recursos**, con servicios sanos al finalizar. Se eliminaron contenedores, volúmenes y el directorio privado temporal de ambos candidatos. No se usó ni alteró la base principal. En un proceso se observó el tramo de escenarios desde las 21:15:32 hasta las 21:53:42 UTC, y el job completo a las 21:54:24 UTC. La preparación larga no invalidó la ejecución.

**La comparación es descriptiva, no un A/B de hardware idéntico.** Cambian los modelos de CPU entre los dos runners y también el código respecto al baseline. No puede atribuirse una diferencia cuantitativa exclusivamente al número de procesos ni a la reserva de admisión. Los tests de la reserva respaldan su mecanismo; no demuestran por sí solos la magnitud del efecto observado en carga.

## Escenarios y criterios de aceptación

| Escenario | Carga y criterio | Resultado en los tres perfiles |
|---|---|---|
| smoke | 45 pedidos a 1/s, repetición idempotente y cancelación; respuestas e integridad correctas | Aprobado |
| finite | 200 intentos sobre 50 existencias: exactamente 50 ventas y 150 rechazos de inventario, sin sobreventa | Aprobado |
| idempotency | 50 intenciones × 10 envíos; misma respuesta/ID y exactamente 50 pedidos SQL tras verificar | Aprobado |
| logins | 3 oleadas de 200 accesos, con 30 s entre ellas; al menos 198 éxitos por oleada y p95 < 3,000 ms | Falló latencia |
| reads | 50/100/300/500/1,000 usuarios; rampa 15 s + tramo estable 90 s; todo HTTP200, p95 < 750 ms, p99 < 2,000 ms y CPU media conjunta < 75% de dos CPU | Fallaron 500 y 1,000 |
| writes | 1/2/4/8 pedidos/s, cada tramo 90 s; creación/cancelación correctas y p95 de creación < 1,500 ms | Aprobado |
| burst | 1,000 compras simultáneas; error inicial < 1%, p95 inicial < 1,500 ms y todas confirmadas con como máximo un reintento automático | Falló |
| realtime | 1,000 WSS durante 5 min; 236 cambios, 59,000 entregas exactas, sin pérdidas/duplicados/desconexiones y p95 < 2,000 ms | Aprobado aisladamente |
| mixed | 1,000 lectores y WSS iniciales + 1.5 pedidos/s durante 600 s + Cocina/Administración/chat/reseñas; creación p95 < 1,500 ms, aceptación p95 < 10,000 ms, entrega ≥ 99% de lo creado; lecturas sin fallos y p95 < 750 ms; eventos exactos, p95 < 2,000 ms y cero desconexiones | Falló |

`finite` e `idempotency` verifican integridad; no tienen un SLO de latencia de compra. En `idempotency`, un proceso recibió **103 HTTP503 de 500 envíos iniciales** y resolvió las 50 intenciones en la verificación. Aprobar integridad no significa ausencia de rechazos ni respuesta rápida. La recuperación manual de `burst` tampoco transforma el fallo inicial en aprobado.

Un lector repite tres GET autenticados —locales, productos de su local y pedidos activos— y después espera entre 5 y 10 s. **1,000 cuentas, 1,000 conexiones WSS, 1,000 intentos instantáneos y una tasa de 1.5 pedidos/s son cargas distintas.** El mixto añade sondeos de alumnos con pedido activo, dos operadores simulados por local, consultas administrativas y muestras de chat/reseñas. Las reglas y los umbrales se conservaron entre los dos perfiles candidatos.

## Comparación de escenarios aislados

| Indicador | Baseline, 1 proceso | Candidato, 1 proceso | Candidato, 2 procesos |
|---|---:|---:|---:|
| Accesos HTTP200 / intentos | 600/600 | 600/600 | 600/600 |
| Accesos p95, ms | 4,921.36 | 3,961.36 | 4,028.35 |
| Mayor escalón de lectura que cumple todos los criterios | 300 | 300 | 300 |
| Creación a 8 pedidos/s p95, ms | 48.05 | 95.17 | 26.39 |
| Ráfaga: confirmados en primer intento | 186/1000 | 262/1000 | 345/1000 |
| Ráfaga: confirmados tras política automática | 435/1000 | 551/1000 | 836/1000 |
| Ráfaga: pendientes antes de recuperación manual | 565 | 449 | 164 |
| WSS aislado: entregas / esperadas | 59000/59000 | 59000/59000 | 59000/59000 |
| WSS aislado: eventos p95, ms | 496.06 | 573.52 | 290.09 |

La recuperación manual de la ráfaga, a 5 intenciones/s, terminó con 1,000 pedidos únicos en los tres perfiles, sin discrepancias SQL. Eso no acredita una ráfaga exitosa bajo la política automática.

Lecturas aisladas: cada celda indica **p95 / p99 en ms; CPU media conjunta** durante el tramo estable. Aquí el 100% equivale a las dos CPU disponibles.

| Lectores | Baseline | Candidato, 1 proceso | Candidato, 2 procesos |
|---:|---|---|---|
| 50 | 17.77 / 25.85; 19.55% — pasa | 13.05 / 17.51; 14.19% — pasa | 11.96 / 22.21; 14.26% — pasa |
| 100 | 24.44 / 37.25; 24.50% — pasa | 16.33 / 21.55; 24.09% — pasa | 13.52 / 20.94; 21.80% — pasa |
| 300 | 109.96 / 140.94; 60.95% — pasa | 54.37 / 82.18; 52.31% — pasa | 28.36 / 57.58; 49.23% — pasa |
| 500 | 1446.01 / 1837.09; 76.42% — falla | 623.96 / 693.84; 76.48% — falla | 79.47 / 123.65; 84.44% — falla |
| 1000 | 5077.06 / 5111.54; 75.41% — falla | 4615.89 / 4778.61; 77.22% — falla | 2047.84 / 2448.74; 98.70% — falla |

En los dos candidatos todas las lecturas aisladas respondieron HTTP200, pero **500 no aprueba por CPU** y **1,000 falla también latencia**. Los 300 lectores aprobados son el mayor escalón observado en este patrón aislado de 90 s; no equivalen a capacidad productiva para 300 usuarios con todas las pantallas, pedidos y eventos a la vez.

## Carga mixta: compras, consultas y eventos separados

| Métrica | Baseline | Candidato, 1 proceso | Candidato, 2 procesos |
|---|---:|---:|---:|
| Pedidos creados / intenciones | 2/900 | 900/900 | 900/900 |
| Pedidos entregados / creados | 2/2 | 900/900 | 900/900 |
| Creación p95, ms | 5,219.40 | 1,426.48 | 809.91 |
| Aceptación por Cocina p95, ms | 609,231.19 | 97,433.02 | 10,438.41 |
| Lecturas generales de alumnos: HTTP503 / consultas | 9376/81654 | 10472/81939 | 185/124728 |
| Lecturas generales: p95, ms | 5,118.17 | 5,121.21 | 3,594.30 |
| Seguimiento de pedidos activos de alumnos: HTTP503 / consultas | 16/152 | 12387/19555 | 0/10017 |
| Lecturas de pedidos activos de Cocina: HTTP503 / consultas | 82/913 | 16/532 | 1/1035 |
| Chat: intercambios completos / muestra | 0/1 | 15/20 | 20/20 |
| Calificaciones visibles en Administración / muestra | 1/1 | 19/20 | 20/20 |
| Eventos de pedidos recibidos / esperados | 9/9 | 14/3619 | 119/3620 |
| Eventos de productos recibidos / esperados | 500/500 | 5500/225000 | 16662/225000 |
| Desconexiones inesperadas / conexiones iniciales | 0/1000 | 1000/1000 | 1000/1000 |

La creación/entrega observada pasó de 2/900 intenciones a 900/900, con hardware y código distintos. No se atribuye toda esa diferencia a un único cambio. Las 900 entregas incluyen el drenaje: el tiempo de actividad mixta fue **739.35 s** con un proceso y **702.12 s** con dos; no se afirma que todas terminaran dentro de los 600 s de llegadas.

**Los dos candidatos perdieron las 1,000 conexiones WSS inicialmente confirmadas.** El contador acumula desconexiones; no demuestra que ocurrieran al mismo instante. Como las conexiones activas disminuyeron después de los cierres, las 900 entregas HTTP no equivalen a 900 entregas manteniendo 1,000 WSS activos. La prueba aislada aprobada no compensa el fallo mixto.

Con un proceso faltaron **3,605 de 3,619** entregas de eventos de pedidos y **219,500 de 225,000** de productos; con dos faltaron **3,501 de 3,620** y **208,338 de 225,000**, respectivamente. Se conserva el denominador del oráculo de cada ejecución. No hubo entregas a otro local ni duplicados observados. Faltar avisos WSS **no significa perder pedidos SQL**: los nueve controles de integridad de cada perfil terminaron sin stock negativo, duplicados, diferencias de inventario, outbox pendiente o deadlocks.

Las **12,387/19,555** respuestas503 corresponden al seguimiento de los alumnos, no a Cocina. Las clases de consulta se mantienen separadas para no confundir personas, pedidos y peticiones repetidas. En toda la ejecución candidata se registraron **24,187 HTTP503** con un proceso y **1,005** con dos; todos llevan `SERVICE_BUSY`. Incluyen consultas, envíos iniciales y reintentos: no son cuentas ni intenciones únicas. No hubo HTTP401/403/429/500 ni errores de transporte con estado0. El baseline no instrumentaba códigos de error internos, por lo que no se le atribuye retrospectivamente ese código a cada503.

La instrumentación actual no prueba la causa exacta de las desconexiones. El [diagnóstico y plan de instrumentación](../diagnostico-desconexiones-carga.md) identifica la necesidad de medir motivos y tiempos de cierre, conexiones activas, profundidad de cola, revalidación y retraso del bucle. No se propone relajar autorización, colas, timeouts o criterios para conseguir un aprobado. El baseline generó solo dos pedidos, con una presión efectiva de eventos muy distinta: sus pocas entregas correctas no hacen de esta comparación una demostración causal de regresión WSS.

## CPU del tramo mixto

Media aritmética de las muestras Docker del escenario completo, incluido el drenaje. En esta tabla **100% equivale a una CPU lógica**; las tres columnas comparten un máximo de dos CPU. No es la CPU del tramo estable de lecturas de la tabla anterior.

| Perfil | App, incluida Redis | PostgreSQL | TLS | Muestras |
|---|---:|---:|---:|---:|
| Baseline | 97.34% | 20.43% | 24.55% | 95 |
| Candidato, 1 proceso | 98.29% | 27.56% | 16.62% | 100 |
| Candidato, 2 procesos | 124.96% | 35.46% | 15.06% | 95 |

No se suman máximos independientes de memoria ni CPU como si ocurrieran simultáneamente. El pico de memoria de la primera tabla sí corresponde a la suma en una misma muestra cgroup. No sufrir OOM no significa cumplir latencia o disponer de margen de CPU.

## Alcance pendiente para producción

- Los casos de navegador aprobaron **12 antes + 12 después** en cada candidato, pero son formularios anónimos, opciones de acceso y validación vacía. No prueban una compra completa ni 1,000 navegadores Flutter.
- La carga HTTP/WSS no reproduce todos los refrescos REST que dispara el frontend al recibir eventos de catálogo, su renderizado, reconexión o uso en teléfonos. La corrección posterior del frontend queda fuera del SHA medido y no convierte estas ejecuciones en aprobadas.
- Solo se ejecutó una muestra de cada perfil, con hardware distinto y datos temporales. Faltan diagnóstico causal del fallo mixto, medición con el cliente final y validación en la infraestructura que proporcione TI. No se ha acreditado capacidad para 1,000 alumnos bajo 2 CPU/2 GiB.
- Esta comparación no acredita SMTP externo, dominio/certificado público, recursos de TI ni operación prolongada de producción. El generador verificó la CA y el hostname temporales; Playwright aceptó el certificado autofirmado de la prueba.

## Evidencia conservada

- [Comparación completa en JSON](comparacion.json) y [estado final de CI](estado-ci.json).
- [Resumen de un proceso](workers-1/summary.json), [análisis](workers-1/analysis.json), [mixto](workers-1/mixed.json), [recursos](workers-1/resources-validation.json) y [manifest](workers-1/artifact-manifest.json).
- [Resumen de dos procesos](workers-2/summary.json), [análisis conservado como snapshot anterior](workers-2/analysis.json), [mixto](workers-2/mixed.json), [recursos](workers-2/resources-validation.json) y [manifest](workers-2/artifact-manifest.json).
- [Informe baseline preservado](../resultado-carga-2cpu-2gib-2026-12-07.md) y [sus JSON originales](../github-load-0d4721c/summary.json).

Los manifests conservan SHA256 de cada archivo y verifican los ZIP contra el digest de GitHub. Artifact de un proceso: `16106998474`, SHA256 `d4e9ff9cb61c1a67adb2064299538862b9a33dac245290e778a1888c365780dd`. Artifact de dos procesos: `16104823305`, SHA256 `2b48f4fe72346e06dca0555bee851348bf04440c742340d107cba04f7f0ac68b`. No se publican URL firmadas ni ZIP privados.
