# Resultado de carga real — 2 CPU / 2 GiB

**Resultado: NO APROBADO para 1,000 alumnos con actividad mixta.** Se ejecutaron los nueve escenarios del candidato `0d4721c8c6126037d28bc1184b873e597d8a37a3`: cinco aprobaron y cuatro fallaron. Las nueve mediciones fueron válidas según las verificaciones del instrumento; no hubo bloqueo de infraestructura, OOM ni reinicio. Este informe conserva los fallos y no modifica los umbrales ni el código probado.

Fecha: 7 de diciembre de 2026. Ventana de inspección de contenedores: aproximadamente 13:14–13:54, Ciudad de México (19:14–19:54 UTC). [Ejecución de GitHub Actions](https://github.com/Gabino-RG/SnackUP-core/actions/runs/47898410764), [trabajo y pasos](https://github.com/Gabino-RG/SnackUP-core/actions/runs/47898410764/job/146907103063).

## Evidencia y trazabilidad

- Artifact de GitHub: `16099295154`; [ZIP original local](github-load-0d4721c/pessimistic-original.zip), SHA256 `e653c8fc70742a09cf0022fdb960b2066b987830d1ccd70e58eaf95244132f9f`, verificado al redactar.
- [Resumen de escenarios](github-load-0d4721c/summary.json), [validación de CI](github-load-0d4721c/ci-validation.json), [validación de recursos](github-load-0d4721c/resources-validation.json), [limpieza](github-load-0d4721c/cleanup.json).
- Base temporal aislada: 1,000 alumnos ficticios autorizados para carga, cuatro locales con un producto cada uno, cuatro operadores y un administrador. Peticiones, SQL, HTTPS y WSS reales contra el backend; respuestas sin simular. Los datos de uso de la laptop no se utilizaron ni se alteraron.
- CI falló porque el resumen de capacidad falló. Sí aprobaron matriz completa, mediciones válidas, recursos antes/después, identidad estable de contenedores, comprobaciones de frontend y navegadores. La limpieza eliminó contenedores, volúmenes y directorio privado de las cuentas temporales.

## Entorno y límites aplicados

| Componente | Memoria máxima | CPU lógicas compartidas |
|---|---:|---|
| App completa, API y Redis | 1,152 MiB | 0–1 |
| PostgreSQL | 512 MiB | 0–1 |
| Proxy TLS | 384 MiB | 0–1 |
| **Total de servicios** | **2,048 MiB (2 GiB)** | **Dos CPU lógicas** |

Sin swap adicional en los contenedores. Generador restringido a CPU 2–3. Host Linux de cuatro CPU lógicas, Intel Xeon Platinum 8573C, 16,365,616 KiB de RAM. El presupuesto excluye sistema operativo, Docker, compilación y generador: **no acredita una máquina virtual completa con solo 2 GiB**.

Un worker API; una mutación simultánea; dos verificaciones Argon2 simultáneas; pool SQL de 10 conexiones más cinco adicionales. El proxy usa `GOMEMLIMIT=256MiB` y `GOMAXPROCS=2`. Dos CPU no significa dos hilos: no se impuso un límite global de dos hilos. PostgreSQL 17.12, Redis 7.0.15 y Caddy 2.11.7.

En 475 muestras de recursos, el pico combinado observado por cgroups fue **1,252.67 MiB** (1,313,521,664 bytes), dentro del presupuesto. Picos individuales: app 839.63 MiB, PostgreSQL 191.79 MiB, TLS 262.11 MiB; no son necesariamente simultáneos y no deben sumarse como pico conjunto. No se reprodujo el OOM del ensayo anterior. Esto no elimina los rechazos y demoras encontrados bajo carga.

## Casos de prueba

Los percentiles incluyen los intentos medidos, también los fallidos. Un p95 de 5 s acompañado de errores no significa que 95% de las compras se hayan completado.

| Caso | Carga y resultado observado | Criterio / veredicto |
|---|---|---|
| Integridad inicial | 45 compras; repetición con la misma clave; 45 cancelaciones. p95 de creación 34.23 ms. | Respuesta idempotente e inventario correctos. **Aprobado**. |
| Stock finito | 200 compradores contra stock 50: 50 respuestas 201 y 150 rechazos 422; 50 cancelaciones restauran stock. | Sin sobreventa, exactamente 50 ventas. **Aprobado de integridad**. p95 3,678.10 ms; este caso no exige el SLO de latencia de compras. |
| Idempotencia | 50 intenciones × 10 envíos = 500 respuestas 201; 50 pedidos únicos confirmados en SQL y después cancelados. | Mismas respuestas por clave, sin pedidos duplicados. **Aprobado de integridad**. p95 inicial 5,475.22 ms; no es aprobación de rendimiento. |
| Inicios de sesión | Tres olas de 200: 600/600 respuestas 200; p95 4,921.36 ms; RSS API máximo 184.36 MiB. | Exige al menos 198 éxitos por ola, p95 <3,000 ms y RSS <400 MiB. **Falló latencia**. |
| Lecturas | Escalones de 50, 100 y 300 cumplen todos los criterios; 500 y 1,000 no. | Respuestas 200, p95 <750 ms, p99 <2,000 ms y CPU media <75% del conjunto de dos CPU. **Falló**; detalle debajo. |
| Escrituras aisladas | 1/2/4/8 compras por segundo, 90 s por escalón: 90/180/360/720 compras, todas 201; 1,350 cancelaciones 200. p95: 36.53/35.81/40.34/48.05 ms. | p95 creación <1,500 ms e integridad. **Aprobado hasta 8 compras/s sin 1,000 lectores concurrentes**. |
| Ráfaga de compra | 1,000 intenciones: primer intento 186 éxitos y 814 rechazos 503; p95 6,863.97 ms. Tras un único reintento automático: 435 confirmadas y 565 pendientes. | Exige menos de 10 errores iniciales, p95 <1,500 ms y ninguna intención pendiente tras ese reintento. **Falló**. |
| Tiempo real aislado | 1,000 WSS durante cinco minutos; 236 cambios de disponibilidad; 59,000/59,000 entregas, p95 496.06 ms. | Cero eventos perdidos, duplicados, inesperados o desconexiones; p95 <2 s. **Aprobado**. |
| Actividad mixta | 1,000 lectores y 1,000 WSS de las mismas cuentas; 900 intenciones a 1.5/s durante diez minutos; solo dos compras creadas. | Compras, lecturas, aceptación y chat incumplen. **Falló**; detalle debajo. |

En escrituras, la limpieza adicional recibió 1,350 respuestas 409 por pedidos ya cancelados y comprobó mediante GET el estado real; son conflictos esperados, no pérdidas de pedidos.

## Escalones de lectura

Cada alumno consulta locales, productos y sus pedidos activos mediante tres GET consecutivos; luego descansa 5–10 s. Es un ciclo que espera las respuestas, no una tasa fija de 1,000 solicitudes/s. Cada escalón tiene 15 s de rampa y 90 s de medición estable. La tabla muestra la fase estable.

| Alumnos concurrentes | Respuestas 200 | Respuestas 503 | p95 (ms) | p99 (ms) | CPU media de dos CPU | Resultado |
|---:|---:|---:|---:|---:|---:|---|
| 50 | 1,806 | 0 | 17.77 | 25.85 | 19.56% | Aprobado |
| 100 | 3,546 | 0 | 24.44 | 37.25 | 24.50% | Aprobado |
| 300 | 10,627 | 0 | 109.96 | 140.94 | 60.95% | Aprobado |
| 500 | 12,587 | 0 | 1,446.01 | 1,837.09 | 76.42% | Falló p95 y CPU |
| 1,000 | 12,646 | 531 | 5,077.06 | 5,111.54 | 75.41% | Falló errores, p95, p99 y CPU |

Con 1,000 lectores, 531/13,177 solicitudes estables fallaron: **4.03%**. La rampa añade 172 rechazos 503: **703 en total** para ese escalón. [Datos de lectura](github-load-0d4721c/reads.json).

**El mayor escalón aprobado fue 300 lectores durante 90 segundos.** No demuestra 300 usuarios haciendo todas las funciones, ni 300 usuarios sostenidos durante una jornada: no hubo un escenario mixto de 300 alumnos en esta ejecución.

## Escenario mixto: impacto real para alumnos y Cocina

Las mismas 1,000 cuentas mantienen WSS y realizan consultas. Se agregan 900 intenciones de compra, cuatro cocinas con dos clientes cada una y consultas administrativas. No son 2,000 alumnos ni 1,000 pedidos por segundo.

- **Compras:** dos respuestas 201 y 898 respuestas 503; **99.78% de rechazo**, p95 5,219.40 ms. Las dos compras creadas llegaron a entregarse, pero decir únicamente «100% entregado» ocultaría las 898 intenciones rechazadas.
- **Aceptación en Cocina:** dos muestras; p95 **609.23 s**, frente al objetivo <10 s. La aceptación se recuperó al terminar la presión de lecturas.
- **Lecturas de alumnos:** 72,278 respuestas 200 y 9,376 respuestas 503 de 81,654 solicitudes; **11.48% de rechazo**, p95 5,118.17 ms y p99 5,300.90 ms. Objetivo: todas 200 y p95 <750 ms.
- **Cocina:** 82 rechazos 503 entre 913 consultas; 186 rechazos 503 entre 200 transiciones. Ocho transiciones sí terminaron en 200; seis conflictos 409 son esperados entre clientes que compiten por una versión.
- **Administración:** 14 ciclos completados; locales, usuarios y opiniones registraron dos rechazos 503 cada uno. Estadísticas por local: seis rechazos entre 56 consultas. Los ciclos se retrasaron por la latencia de las peticiones; no hubo 60 ciclos completos.
- **Chat y calificación:** se seleccionó un pedido para comprobación. Crear chat y enviar el mensaje de alumno funcionó; leerlo desde Cocina recibió 503, por lo que **no se completó el recorrido de chat**. Sí se creó una calificación, apareció en Administración y coincidió con el agregado del local. Es una muestra, no una aprobación de todo el flujo bajo carga.
- **Eventos:** las nueve entregas esperadas de pedidos y 500 de productos llegaron sin pérdida ni duplicados; p95 257.69 ms y 1,920.64 ms, respectivamente. Cero desconexiones inesperadas. La estabilidad de WSS no compensa los pedidos HTTP rechazados.

[Datos completos del escenario mixto](github-load-0d4721c/mixed.json).

## Ráfaga y recuperación

El primer intento confirmó 186 de 1,000 compras. El único reintento automático permitido confirmó otras 249 y dejó 565 pendientes. El p95 de tiempo completo de la política automática fue 14,082.85 ms. Después, una recuperación explícita a cinco intentos/s confirmó las 565 pendientes en aproximadamente 112.83 s, usando las mismas claves. SQL mostró 1,000 pedidos únicos y las 1,000 cancelaciones restituyeron el inventario.

Esto acredita recuperación e idempotencia en ese caso, **no aprobación de capacidad inicial**. El fallo original permanece. [Datos de ráfaga](github-load-0d4721c/burst.json).

## Comprobación de la hipótesis de sesión vencida

La configuración de carga fija la duración del acceso en **60 minutos**. Antes de cada solicitud autenticada, el generador comprueba `accessTokenExpiresAt` y renueva si queda menos de un minuto. Antes de cada WSS del escenario mixto exige al menos 1,200 segundos de vigencia. Ningún escenario necesitó registrar una renovación.

La cobertura HTTP agregada de los nueve archivos **no contiene 401, 403, 429, 500 ni estado 0 de error de transporte**. Las 703 solicitudes fallidas del escalón de 1,000 lectores, las 898 creaciones fallidas y las 9,376 lecturas fallidas del escenario mixto son **503**. Por tanto, los fallos observados no se explican por credenciales expiradas.

Los tiempos cercanos a cinco segundos son compatibles con la espera de admisión de cinco segundos del backend. La admisión comparte once plazas para peticiones y serializa mutaciones; hay otros productores posibles de 503, como indisponibilidad SQL. Los archivos conservan estado y tiempo, pero no el código JSON de cada error ni una traza SQL por solicitud: **la causa interna exacta de todos los 503 no está demostrada por este artifact**. Se debe instrumentar ese dato antes de atribuirlos exclusivamente a la cola de admisión o a la base de datos. La limitación de diagnóstico no vuelve exitosas las operaciones rechazadas.

## Hallazgo de diseño y diagnóstico siguiente

En [admission.py, líneas 25–33 del candidato](https://github.com/Gabino-RG/SnackUP-core/blob/0d4721c8c6126037d28bc1184b873e597d8a37a3/backend/snackup/admission.py#L25-L33), una mutación toma primero la única plaza de escritura y después espera la misma cola general que los GET. Las dos esperas comparten un plazo de cinco segundos. [main.py, líneas 78–80](https://github.com/Gabino-RG/SnackUP-core/blob/0d4721c8c6126037d28bc1184b873e597d8a37a3/backend/snackup/main.py#L78-L80) establece once plazas generales para el pool 10+5. No existe una reserva para mutaciones ni prioridad para las consultas operativas de Cocina. Una mutación puede agotar su plazo detrás de lecturas mientras retiene la plaza de escritura sin ejecutar su operación; las demás mutaciones esperan también por esa plaza. Esto es susceptible a rechazo por espera bajo presión de lectura; no se afirma una espera infinita porque existe timeout.

Una [reproducción aislada en memoria](admision-reproduccion-solo-memoria.json), sin SQL, servidor ni datos de la aplicación, confirmó ese mecanismo con tiempos reducidos: cien lecturas en cola y veinte mutaciones; ninguna mutación alcanzó el manejador durante la congestión y las veinte recibieron 503. Al vaciarse la cola, una mutación respondió 200. **Es evidencia del comportamiento de planificación del código, no una nueva prueba de capacidad ni demostración de la causa de cada rechazo de CI.**

La CPU muestreada ayuda a elegir el siguiente experimento:

| Ventana medida | Muestras | App (% de un núcleo) | PostgreSQL (% de un núcleo) | TLS (% de un núcleo) |
|---|---:|---:|---:|---:|
| Lecturas de 1,000 alumnos, fase estable | 11 | 111.51% | 22.16% | 17.14% |
| Mixto, segundos 60–600 desde inicio del escenario | 71 | 110.40% | 22.87% | 26.42% |

Son medias de muestras Docker por contenedor; app incluye API, Redis y procesos auxiliares, no solamente el worker Python. El conjunto de la primera fila equivale a 75.41% de dos CPU. La segunda ventana está dentro de la actividad mixta y equivale a 79.85%; no se confunde con la media del escenario completo que incluye preparación y drenaje. SQL mostró como máximo dos conexiones activas en ambas ventanas —el contador incluye la consulta del monitor— y hasta diez/once conexiones `idle in transaction`. Las esperas activas muestreadas fueron `ClientRead`/`ClientWrite`, sin esperas de bloqueo SQL observadas; el muestreo no descarta bloqueos breves entre muestras. Estos datos no prueban que PostgreSQL o la RAM sean el cuello de botella principal.

Antes de cambiar la planificación: contar de forma agregada el `error.code` de los 503, distinguir espera por plaza de escritura de espera general, medir duración después de admisión y ocupación/espera del pool, sin guardar tokens ni cuerpos privados. Después comparar en una base temporal el candidato de una reserva acotada o turnos justos para mutaciones y lecturas operativas, manteniendo autorización fresca, límite global de conexiones, cancelación segura y los SLO actuales. No se debe priorizar un rol por una cabecera sin verificar ni omitir los controles de acceso.

**Dos workers es una hipótesis razonable para un ensayo A/B, no una solución acreditada.** Podrían distribuir trabajo Python entre las dos CPU, pero también duplicar pools, plazas de escritura y verificadores Argon2, aumentar memoria y contención de filas y competir con PostgreSQL/TLS. Comparar uno contra dos workers con la misma carga, los mismos 2 GiB y CPU 0–1, revisando además memoria, reparto por worker, sobreventa, idempotencia, autorizaciones y eventos. No elevar los umbrales ni cambiar a la vez varias políticas sin separar sus efectos. **En esta revisión no se cambió la admisión, el número de workers ni la configuración principal; no hay resultados posteriores que acrediten esas propuestas.**

## Integridad, navegadores y alcance

Los nueve escenarios terminaron sin stock negativo, diferencias de inventario, números/códigos/claves duplicados, publicaciones pendientes ni deadlocks detectados por sus verificaciones SQL. Los servicios conservaron identidad, estuvieron en ejecución y no reiniciaron. [Resumen e integridad por caso](github-load-0d4721c/summary.json).

Antes y después aprobaron **12 verificaciones de navegador por fase, 24 en total**: Chromium y WebKit × Alumnos/Cocina/Administración × PC 1440×1000 y móvil 390×844. Verifican formularios anónimos compilados, opciones de acceso reales y validación de formulario vacío. **No introducen credenciales ni prueban un pedido desde las pantallas.** Los navegadores aceptan el certificado temporal autofirmado; el generador de carga y las consultas HTTPS sí validan la CA y el hostname. [Antes](github-load-0d4721c/browsers-before.json), [después](github-load-0d4721c/browsers-after.json).

Este ensayo usa un catálogo mínimo y datos temporales; no reproduce una base histórica grande, la red universitaria, mil navegadores Flutter renderizando ni una jornada continua. No prueba entrega SMTP externa, Push del sistema operativo ni un teléfono físico. Esas comprobaciones necesitan su evidencia separada. Los tiempos tampoco se comparan de forma controlada con ensayos hechos en otra CPU.

## Decisión y repetición necesaria

No aprobar el objetivo de 1,000 alumnos con este perfil. Conservar como capacidades observadas: 300 lectores por 90 s, ocho compras/s aisladas y 1,000 WSS con entrega exacta durante cinco minutos. Ninguna de esas tres cifras aisladas acredita el escenario mixto.

Para repetir: registrar códigos de error 503 sin cuerpos privados, tiempos de admisión y uso del pool; revisar la espera de mutaciones bajo presión de lectura y el costo de consultas/autenticación; reproducir primero los fallos con datos temporales y después ejecutar de nuevo la matriz completa con los mismos SLO y límites. No aumentar los tiempos permitidos ni convertir la recuperación manual en éxito del primer intento. La aceptación del servidor de TI deberá repetirse cuando exista su configuración real.
