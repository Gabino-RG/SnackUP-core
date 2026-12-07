# Criterios de aceptación de capacidad — candidato 0d4721c

Revisión de solo lectura del commit `0d4721c8c6126037d28bc1184b873e597d8a37a3`, realizada el 7 de diciembre de 2026. Los valores siguientes son **objetivos del instrumento**, no resultados medidos. El seguimiento de la ejecución `47898410764` corresponde al agente de despliegue; esta revisión no duplica sondeos ni afirma un resultado mientras está ejecutándose.

## Qué representa «1,000 alumnos simultáneos»

- **Lecturas:** 1,000 cuentas autenticadas repiten tres GET consecutivos —locales, productos del local y pedidos activos propios— y descansan entre 5 y 10 segundos después de cada ciclo. El tráfico se adapta a lo que tardan las respuestas; no es una tasa fija de 1,000 solicitudes por segundo.
- **WSS:** 1,000 conexiones autenticadas y suscripciones confirmadas, sostenidas durante cinco minutos; cuatro operadores cambian disponibilidad. No equivale a 1,000 compras ni a 1,000 navegadores Flutter renderizando.
- **Mixto:** las mismas 1,000 cuentas generan lecturas y mantienen sus 1,000 WSS. No son 2,000 alumnos. Se programan 1.5 compras por segundo durante 600 segundos: 900 intenciones, con preparación de 20–60 s, recogida de 5–30 s y hasta cinco minutos de drenaje. Participan cuatro cocinas con dos clientes cada una y consultas administrativas.
- **Ráfaga:** 1,000 cuentas intentan comprar a la vez; sus primeros intentos, único reintento automático y recuperación posterior se informan por separado.

## Objetivos exactos del candidato

| Escenario | Condiciones necesarias para aprobar |
|---|---|
| Integridad inicial | Crear, repetir la misma clave y cancelar sin diferencias de respuesta ni inventario. |
| Stock finito | 200 compradores, stock 50: exactamente 50 respuestas 201 y 150 rechazos 422; sin sobreventa, y cancelaciones restauran stock. |
| Idempotencia | 50 claves × 10 envíos: 50 pedidos únicos y respuestas exitosas idénticas. Se permiten 503 de admisión, pero cada intención debe poder confirmarse y la verificación SQL debe coincidir. |
| Acceso | Tres olas de 200: al menos 198 éxitos en cada ola; p95 agregado menor de 3 s y RSS de cada worker menor de 400 MiB. |
| Lecturas | Escalones 50/100/300/500/1,000; cada uno con 15 s de rampa y 90 s estables. Todas las lecturas deben responder 200; p95 estable <750 ms, p99 <2,000 ms y CPU media estable <75% del conjunto de dos CPU. |
| Escrituras | 1/2/4/8 compras por segundo durante 90 s por escalón, con cancelación posterior. Creaciones 201, cancelaciones 200, p95 de creación <1.5 s e integridad conservada. |
| Ráfaga | Menos de 10 errores entre los 1,000 primeros intentos —es decir, más de 99% de éxito inicial—; p95 inicial <1.5 s; ninguna intención pendiente tras un único reintento automático permitido de `SERVICE_BUSY`. Resolver después con recuperación manual no borra esos fallos. |
| Tiempo real | 1,000 conexiones/suscripciones durante cinco minutos; conjunto exacto de destinatarios/eventos, cero pérdidas, duplicados o desconexiones inesperadas; p95 de entrega <2 s. |
| Mixto | Lecturas 200 y p95 <750 ms; creación 201 y p95 <1.5 s; aceptación p95 <10 s; al menos 99% de pedidos creados entregados tras drenaje. Entrega exacta de eventos de pedidos/productos, cero duplicados o desconexiones, p95 <2 s. Hasta 20 pedidos muestreados deben completar chat y calificación reflejada en Administración. |

Los conflictos 409 entre dos clientes de Cocina pueden ser esperados; no se confunden con errores internos. La cola de publicaciones debe quedar vacía, sin stock negativo, diferencias de inventario, claves/números/códigos duplicados ni deadlocks. Los 503 permitidos expresamente en idempotencia no se consideran exitosos en escenarios que exigen 200/201.

## Recursos, validez y aceptación final

App/PostgreSQL/TLS comparten las CPU lógicas 0–1 y tienen límites duros de 1,152/512/384 MiB, respectivamente: 2,048 MiB combinados, sin swap adicional. Un worker API, una mutación simultánea, dos verificaciones Argon2 simultáneas y pool SQL 10 + 5. Esto **no significa que solo existan dos hilos**. El generador usa las CPU 2–3. Sistema operativo, Docker, compilación y generador quedan fuera del presupuesto de memoria: no se certifica una VM completa de 2 GiB.

Para aprobar se necesitan `success=true`, matriz completa ejecutada y mediciones válidas, verificaciones de límites antes/después, identidad estable de contenedores y cero OOM/reinicios. Una etapa bloqueada por infraestructura debe permanecer fallida; sus errores rápidos no son evidencia de buena latencia. Los percentiles contienen intentos medidos y deben leerse junto con las tasas de error. La limpieza final también debe concluir correctamente.

Las comprobaciones de navegador exigen los tres portales en Chromium/WebKit antes y después; acreditan carga y acceso básico, no todas las funciones bajo carga. Las pruebas funcionales y la restauración de respaldos tienen evidencia propia.

## Límites documentales verificados

El protocolo y README no prometen capacidad de 1,000 alumnos: señalan la repetición como pendiente y preservan el ensayo fallido anterior. `INTEGRACION_LOCAL.md` distingue captura local Mailpit de entrega externa; el README exige servidor/DNS, SMTP, padrón autorizado y pruebas físicas. La carga no acredita correo real, Push del sistema operativo, Android físico, red universitaria, catálogo histórico grande ni resistencia durante horas/días. Pasar este perfil solo respalda el entorno y los escenarios medidos; el servidor institucional requiere su propia aceptación.
