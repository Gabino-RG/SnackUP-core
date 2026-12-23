# SnackUP · Etapa 1 de capacidad

**La carga mixta de 1,000 alumnos pasó en la laptop con ocho núcleos físicos.** Durante diez minutos cada cuenta escuchó sus pedidos y su chat, además de los cambios de los cuatro locales y sus productos. Se entregaron 900 pedidos y se verificaron 1,823,680 avisos sin pérdidas, duplicados ni destinatarios incorrectos. El perfil de 2 CPU y 2 GiB quedó por debajo del objetivo de velocidad. Faltan la validación en el hosting real y el cierre de la alerta de dependencias.

## Alcance

Se midieron conexiones y pedidos de 1,000 alumnos distintos en la rama `codex/integracion-local-completa`. Se usaron cuentas temporales, cuatro locales, dos clientes de Cocina por local y una cuenta administrativa. Las solicitudes pasaron por HTTPS y WSS hacia la API, PostgreSQL, Redis y Caddy. Las cuentas se autenticaron antes de medir. Los generadores verificaron el certificado de prueba.

El escenario mixto abre las 1,000 conexiones sin reconexión automática, confirma las suscripciones y mantiene la carga durante 600 segundos. Cada alumno consulta los locales, productos y pedidos activos, con pausas de 5 a 10 segundos entre recorridos. En paralelo se lanzan 1.5 pedidos por segundo. Se dejan terminar los pedidos pendientes, se concilian los eventos y se cierran los clientes. Los 900 pedidos incluyen los que terminaron en ese último intervalo.

La comprobación distingue cada destinatario y cada evento. Para los pedidos contrasta el identificador y la versión. Para los productos usa las publicaciones de la tabla de salida de PostgreSQL. Una entrega repetida no compensa otra perdida. Cuando dos tabletas intentan cambiar el mismo pedido, una respuesta 409 por versión desactualizada forma parte del escenario de concurrencia. No se cuenta como segunda transición.

El percentil 95 (p95) es el tiempo que no superó el 95 % de las observaciones. Se mantuvieron los límites originales del [generador](../../backend/load/phase_c/pessimistic_suite.py). Para la carga mixta se requieren lecturas por debajo de 750 ms, altas por debajo de 1,500 ms, avisos por debajo de 2,000 ms y aceptación en Cocina por debajo de 10 segundos. También se exige que no se pierdan conexiones ni eventos.

## Cambios medidos

- El [servidor Socket.IO](../../backend/snackup/socketio_gateway.py) descarta las publicaciones sin suscriptores en ese proceso y envía el mismo evento a los destinatarios autorizados en lotes de hasta 250. El chat sigue comprobándose por persona. Se registran motivos de cierre, cola, retrasos y fallos de validación sin datos de las cuentas.
- La [autorización](../../backend/snackup/auth.py) consulta la sesión, la cuenta, el padrón y el local vigentes. Se redujeron las columnas leídas y se evitó cargar perfiles completos para decidir a quién avisar. Una revocación o un fallo de validación siguen interrumpiendo el acceso.
- El [catálogo](../../backend/snackup/v3_operations.py) consulta cada página y sus totales juntos. En el caso comprobado de dos locales, catálogo corto y pedidos activos vacíos, las tres peticiones pasan de 11 a 6 consultas SQL. Las páginas completas y los pedidos con productos pueden requerir más consultas.
- El [procesamiento HTTP](../../backend/snackup/main.py) envía las respuestas directamente por ASGI. Las escrituras conservan los límites de tamaño y las verificaciones de origen. Se redujeron las columnas que se leen al bloquear registros y las consultas innecesarias al [preparar avisos](../../backend/snackup/push.py).

## Carga mixta en la laptop

| Métrica | [Primera corrida](mixed01.json) | [Segunda corrida](mixed02.json) |
|---|---:|---:|
| Procesos de la API | 4 | 8 |
| Conexiones activas al inicio y al final | 1,000 | 1,000 |
| Desconexiones imprevistas | 0 | 0 |
| Pedidos entregados | 900 de 900 | 900 de 900 |
| Lecturas correctas | 226,992 | 236,598 |
| Avisos de pedido | 3,620 de 3,620 | 3,620 de 3,620 |
| Avisos de inventario | 225,000 de 225,000 | 225,000 de 225,000 |
| p95 de lectura | 361 ms | 144 ms |
| p95 de creación del pedido | 427 ms | 223 ms |
| p95 hasta la aceptación por Cocina | 3.52 s | 2.48 s |
| p95 de aviso de pedido | 320 ms | 215 ms |
| p95 de aviso de inventario | 357 ms | 270 ms |
| Cambios de estado aceptados | 3,600 | 3,600 |
| Conflictos 409 entre tabletas | 2,253 | 2,911 |

Ambas corridas pasaron los criterios de carga mixta. En cada una se verificaron 20 intercambios de chat por HTTP, 20 opiniones sobre los locales visibles en Administración y los agregados de los cuatro locales. Se verificó que el inventario coincidiera y que no hubiera duplicados de folio, código ni clave de compra. Cada alumno escuchó sus pedidos y el inventario del local asignado.

La primera corrida usó una copia de trabajo anterior al primer commit, con base `8f99404` y los cambios de distribución de eventos y consultas ya aplicados. La segunda, las cinco ráfagas y los dos ensayos ampliados midieron el mismo backend de [`921237d`](https://github.com/Gabino-RG/SnackUP-core/commit/921237da3e8ade8206bc6154647f65fd449d66de). La revisión `1d86dd9` solo cambió el flujo de pruebas de GitHub. La comparación entre las dos primeras corridas mezcla cambios de código y configuración. Los archivos JSON identifican las copias con SHA-256.

## Ensayo ampliado con los cuatro locales

Se reprodujeron las [suscripciones del cliente](../../lib/student/student_api.dart) después de descubrir los cuatro locales por HTTP. Son diez canales por cuenta, con reconexión automática desactivada. Se mantuvo la misma carga de solicitudes y los mismos umbrales de la prueba mixta. El ensayo amplía la cobertura de canales. No ejecuta la interfaz de Flutter, su caché ni las consultas adicionales que pudiera disparar cada pantalla.

| Métrica | [Ocho hilos en cuatro núcleos](topics01.json) | [Ocho hilos en ocho núcleos](topics02.json) |
|---|---:|---:|
| Resultado | Falló la latencia de lectura | Aprobado |
| Desconexiones imprevistas | 0 | 0 |
| Pedidos entregados | 900 de 900 | 900 de 900 |
| Lecturas correctas | 208,524 | 227,367 |
| p95 de lectura | 1,315 ms | 395 ms |
| p95 de alta de pedido | 414 ms | 386 ms |
| p95 hasta la aceptación por Cocina | 6.17 s | 3.35 s |
| p95 de aviso de producto | 782 ms | 654 ms |
| p95 de aviso de pedido | 607 ms | 541 ms |

En cada corrida se cotejaron 900,000 avisos de producto, 920,000 de local, 3,620 de pedido, 20 aperturas de chat y 40 mensajes con los registros de PostgreSQL. Cada destinatario se comprobó por evento y cuenta. Las 20 calificaciones de local se reflejaron en Administración. No se midieron aquí las calificaciones individuales de los productos.

Ambas ejecuciones usaron el mismo código del servidor, ocho procesos y dos escrituras simultáneas permitidas por proceso. El generador quedó en núcleos separados. El resultado depende del reparto físico y la carga del equipo. No garantiza el mismo rendimiento para ocho vCPU de un proveedor.

### Parámetros para repetir el perfil de ocho procesos

Estos valores corresponden al equipo de ocho procesadores lógicos. Se pueden usar como punto de partida en una instalación de ensayo con [Compose](../../backend/compose.unified.yaml). No se cambiaron los valores predeterminados del servidor.

```dotenv
SNACKUP_WORKERS=8
SNACKUP_POOL_SIZE=8
SNACKUP_MAX_OVERFLOW=3
SNACKUP_WRITE_CONCURRENCY=2
SNACKUP_PASSWORD_CONCURRENCY=2
```

Los ocho procesos podrían usar hasta 88 conexiones SQL en conjunto. Debe quedar capacidad adicional para las tareas programadas, la supervisión y las operaciones de mantenimiento. Se conservaron los tiempos de espera de 5 s para admisión general, 8 s para acceso y 2 s para obtener una conexión SQL.

## Ráfaga de 1,000 compras

Cada alumno envió una compra al mismo tiempo. Ante un 503 `SERVICE_BUSY` con una espera indicada de hasta cinco segundos, el generador reintentó una vez con la misma clave y el mismo contenido, como hace el [carrito](../../lib/features/user/cart_screen.dart). La aplicación requiere que el alumno mantenga su sesión y la pantalla de compra activa para ese reintento.

| Evidencia | Procesos API | Escrituras por proceso | SQL por proceso (base + extra) | Primer intento | Tras un reintento | p95 inicial | p95 con reintento |
|---|---:|---:|---:|---:|---:|---:|---:|
| [Prueba 1](burst01.json) | 4 | 1 | 10 + 5 | 533 | 1,000 | 8.06 s | 13.09 s |
| [Prueba 2](burst02.json) | 8 | 1 | 8 + 3 | 734 | 1,000 | 8.39 s | 11.03 s |
| [Prueba 3](burst03.json) | 4 | 2 | 10 + 5 | 589 | 1,000 | 8.44 s | 12.86 s |
| [Prueba 4](burst04.json) | 8 | 2 | 8 + 3 | 745 | 1,000 | 8.77 s | 10.83 s |
| [Prueba 5](burst05.json) | 8 | 2 | 8 + 3 | 813 | 1,000 | 8.38 s | 10.45 s |

**Las cinco ráfagas fallaron el criterio de rendimiento.** Se exigían menos de 10 fallos iniciales, p95 inicial menor de 1.5 segundos y ninguna compra sin confirmar tras el reintento. Las primeras cuatro usaron ocho hilos en cuatro núcleos. La quinta usó un hilo en cada uno de ocho núcleos. En esta última hubo 187 respuestas iniciales de servicio ocupado. En cada ejecución quedaron 1,000 pedidos únicos en SQL sin recuperación manual. Las 1,000 cancelaciones de limpieza se comprobaron por separado y el inventario volvió a su nivel inicial.

## Entorno y límites de la medición

En Windows se asignaron ocho procesadores lógicos a los servicios en la misma laptop, sin límite de RAM impuesto. En las primeras pruebas se asignaron los hilos 0 a 7 de cuatro núcleos físicos para los servicios y los otros dieciséis hilos para el generador. En la repetición con ocho núcleos físicos se usó un hilo por núcleo para los servicios y se reservó el último grupo de cuatro núcleos para el generador. La afinidad se verificó en los procesos. Las fuentes se copiaron a una carpeta aislada al iniciar cada ensayo. PostgreSQL 17, Redis 7 y Caddy usaron puertos locales independientes. Al terminar se detuvieron los procesos de prueba y se eliminaron los clústeres y credenciales temporales.

Las mediciones de carga representan clientes de protocolo, no dispositivos físicos. El generador usa sesiones de 60 minutos. El ensayo no mide la renovación de sesión, la radio móvil, las notificaciones externas ni el rendimiento de un servidor contratado. La revisión de interfaz en Chromium y WebKit comprueba el acceso de cada portal en dos tamaños de pantalla.

## Linux con 2 CPU y 2 GiB

En el [ensayo mixto del backend final](https://github.com/Gabino-RG/SnackUP-core/actions/runs/51228240244) la API, Redis, las tareas programadas, PostgreSQL y el proxy de pruebas compartieron dos procesadores lógicos. Los contenedores tuvieron 1,152 MiB para la aplicación, 512 MiB para la base y 384 MiB para TLS, sin intercambio adicional. El sistema operativo y el generador quedaron fuera de ese presupuesto. Las 145 muestras confirmaron los límites sin reinicios ni cierres por falta de memoria.

| Indicador | [Referencia anterior con dos procesos](../produccion-2026-12-07/github-load-2ae81a9/workers-2/mixed.json) | [Resultado actual con dos procesos](linux-mixta-final.json) |
|---|---:|---:|
| Desconexiones imprevistas acumuladas | 1,000 | 0 |
| Avisos de pedido recibidos | 119 de 3,620 | 3,620 de 3,620 |
| Avisos de stock recibidos | 16,662 de 225,000 | 225,000 de 225,000 |
| Lecturas con respuesta 503 | 185 | 0 |
| Lecturas con respuesta 200 | 124,543 | 153,678 |
| p95 de lectura | 3,594 ms | 2,105 ms |
| p95 de alta de pedido | 810 ms | 573 ms |
| p95 hasta la aceptación por Cocina | 10.44 s | 6.73 s |
| Pedidos entregados | 900 de 900 | 900 de 900 |

**La prueba mixta con recursos mínimos sigue reprobada.** Solo se incumplió el p95 de lectura de 750 ms. No hubo errores de inventario, folios repetidos, eventos pendientes ni entregas duplicadas o a otro local. Cada una de las 1,000 desconexiones al finalizar el ensayo fue un cierre voluntario del generador. El registro del servidor es rotativo y solo cubre parte del intervalo. El recuento desde los clientes abarca todo el ensayo.

La referencia se ejecutó dentro de una batería completa y la repetición final se hizo de forma aislada. La prueba antigua no registró los motivos de cierre. No se puede atribuir a una causa única la diferencia entre corridas.

### Comparación intermedia con uno y dos procesos

La [batería de nueve escenarios](https://github.com/Gabino-RG/SnackUP-core/actions/runs/51225155573) se ejecutó sobre `cd53139`, antes de la segunda optimización de HTTP, pedidos y avisos. Los límites de CPU y RAM se validaron en ambos ensayos. Los nueve escenarios son independientes y sus resultados corresponden a esa revisión.

| Indicador | [Un proceso](linux-ab-1.json) | [Dos procesos](linux-ab-2.json) |
|---|---:|---:|
| Escenarios aprobados | 6 de 9 | 5 de 9 |
| Desconexiones imprevistas en la carga mixta | 0 | 0 |
| Altas aceptadas en la carga mixta | 900 de 900 | 885 de 900 |
| p95 de lectura mixta | 4.99 s | 5.83 s |
| Ráfaga confirmada al primer intento | 314 de 1,000 | 250 de 1,000 |
| Ráfaga confirmada tras el reintento automático | 720 de 1,000 | 609 de 1,000 |

En ambos fallaron las lecturas escalonadas, la ráfaga y la carga mixta. Con dos procesos también falló la prueba de inicios de sesión. El generador registró un evento de pedido adicional frente a su lista de esperados. Una de sus 20 consultas posteriores a una calificación devolvió 503 y no pudo incorporar la versión de ese pedido a la lista. Los totales son compatibles con esa omisión, aunque con los datos agregados no se puede identificar el evento. Se conserva el fallo.

Para repetir el caso final, el flujo [pessimistic-load.yml](../../.github/workflows/pessimistic-load.yml) distingue la batería completa de la carga mixta aislada. Se seleccionan dos procesos y el escenario `mixed`. El valor predeterminado `all` conserva la batería completa. Los informes indican qué escenarios se solicitaron y si se ejecutaron con límites válidos.

## Pruebas funcionales y control de publicación

En [GitHub Actions](https://github.com/Gabino-RG/SnackUP-core/actions/runs/51226481390) pasaron 641 pruebas con PostgreSQL y se omitieron las 33 específicas de Windows. Esas 33 pasaron en la laptop junto con tres comprobaciones adicionales de integración. Estas últimas se solapan con la suite de Linux. Se cubrieron **674 pruebas distintas** entre ambos sistemas. También pasaron 12 comprobaciones de acceso en Chromium y WebKit para los tres portales. [Resultados de regresión](regresion.json).

La auditoría se mantiene obligatoria. Detectó [GHSA-rr9w-vmjp-9cg9 en Pillow 13.0.0](https://github.com/advisories/GHSA-rr9w-vmjp-9cg9) entre 209 versiones verificadas. Al consultar el aviso no había una versión corregida publicada. El flujo conserva el fallo y permite que se ejecuten también las pruebas funcionales. Antes de publicar, revisar la corrección del proveedor, actualizar la dependencia y repetir la auditoría y las pruebas de imágenes.
