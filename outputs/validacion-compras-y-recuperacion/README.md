# SnackUP · Compras, continuidad y preparación para el despliegue

**Pasó el uso simultáneo de 1,000 alumnos durante diez minutos en la laptop.** La ráfaga de mil compras en el mismo instante aún supera el límite de tiempo. La auditoría detectó una dependencia pendiente y la prueba del 22 al 23 de diciembre terminó con interrupciones. Se evaluó la [optimización de compras](https://github.com/Gabino-RG/SnackUP-core/commit/07017bfee209289591170790fb58893b2670a7e4) y el [ajuste de conexión](https://github.com/Gabino-RG/SnackUP-core/commit/82eae605c6bb33d8e013d731bdecd79a0e3aa51d).

## Resultado de la carga mixta

Se mantuvieron 1,000 conexiones autenticadas, cada una con diez suscripciones, durante 600 segundos a 1.5 compras por segundo. Se concedieron otros 94.48 segundos para terminar las entregas y conciliar eventos. Se utilizaron cuatro locales, dos clientes de Cocina por local y una cuenta administrativa. Los clientes usaron la API real por HTTPS y WSS, con datos temporales y sin reconexión automática del generador. El arranque de sesión quedó fuera de la medición.

| Indicador | Resultado de [la ejecución final](alumnos-1000.json) |
| --- | --- |
| Conexiones activas | 1,000 durante toda la carga, sin desconexiones inesperadas |
| Consultas de los alumnos | 236,889 correctas, p95 de 98.37 ms |
| Creación de pedidos | 900 confirmaciones al primer intento, p95 de 53.75 ms |
| Entregas de Cocina | 900 de 900, con inventario conciliado |
| Eventos enviados a suscriptores | 1,823,680 recibidos, sin pérdidas, duplicados ni destinatarios incorrectos |
| Chat y opiniones | 20 conversaciones con respuesta y 20 calificaciones de locales visibles en Administración |
| Integridad | Sin números ni claves repetidos, sin existencias negativas ni avisos pendientes |

Las calificaciones de productos quedaron fuera de este escenario. Se midieron clientes de protocolo, no mil teléfonos físicos. La laptop estaba conectada a la corriente. Para esta ejecución se solicitó temporalmente a Windows evitar la suspensión por inactividad. Se liberó la solicitud al terminar. El resultado no permite separar cuánto aportó ese cambio de entorno y cuánto aportó el ajuste de la conexión.

## Mil compras al mismo tiempo

Cada cuenta autenticada envió una solicitud de compra de una unidad por HTTPS. Se repartieron entre cuatro locales. La medición empieza al intentar comprar y excluye el alta y el inicio de sesión. El p95 es el tiempo dentro del cual terminó el 95 % de los intentos, incluidos los que devolvieron error.

| Ejecución | Primer intento confirmado | Servidor ocupado | p95 inicial | Confirmaciones únicas tras la política de reintento |
| --- | ---: | ---: | ---: | ---: |
| [Base anterior](../etapa-1-capacidad/README.md), burst05 | 813 | 187 | 8.38 s | 1,000 |
| Consultas agrupadas, burst06 | 777 | 223 | 8.40 s | 1,000 |
| Primera escritura en bloque, burst07 | 1,000 | 0 | 6.84 s | 1,000 |
| Versión publicada, con otras pruebas locales en curso, burst08 | 957 | 43 | 8.88 s | 1,000 |
| Versión publicada, sin la otra suite local, burst09 | 1,000 | 0 | 6.13 s | 1,000 |
| Versión publicada, conectada a la corriente y con trazas del cliente, burst10 | 1,000 | 0 | 4.23 s | 1,000 |

La prueba exige menos de 10 errores iniciales, p95 inferior a 1.5 s y las 1,000 respuestas confirmadas tras un máximo de un reintento automático por compra. **Ninguna ráfaga aprobó los tres criterios.** El reintento conserva la clave y el contenido. PostgreSQL confirmó 1,000 pedidos distintos por ejecución y la cancelación posterior restituyó el inventario. La variación entre ejecuciones impide garantizar que siempre entren las mil al primer intento.

En burst10 se abrieron 992 conexiones nuevas y se reutilizaron ocho. En 686 de los mil intentos transcurrieron al menos 1.5 s antes de enviar los encabezados HTTP. El p95 entre enviar los encabezados y recibir los de respuesta fue de 2.77 s. Las [trazas del cliente](tiempos-cliente.json) incluyen la espera del generador local y el transporte. No miden de forma aislada la ejecución de SQL ni permiten sumar percentiles para obtener el total.

En una [medición adicional con el menú abierto](menu-y-compra.json), cada cuenta consultó primero los productos de su local. Las 1,000 lecturas devolvieron el producto previsto y su p95 fue 2.85 s. A continuación, el generador reutilizó las conexiones abiertas para las 1,000 compras simultáneas. Todas obtuvieron HTTP 201 al primer intento, con p95 de **2.66 s** para comprar. Esta medición separa el tiempo de abrir el menú del de confirmar y también excede la meta de 1.5 s. Para la siguiente evaluación conviene separar físicamente el generador y el servidor y medir la espera por local con las especificaciones de hosting definitivas.

La [evidencia de las ráfagas](compras-simultaneas.json) conserva las fallas originales. Los ensayos previos al commit identifican el código base y la huella de los archivos copiados. Las fuentes de ejecución en burst08, burst09 y burst10 coinciden con las publicadas. Se ensayó en Windows con un hilo lógico en cada uno de ocho núcleos físicos para servicios y otros cuatro núcleos para generar tráfico. Se usaron ocho procesos de API, dos escrituras concurrentes por proceso, ocho conexiones SQL más tres adicionales por proceso, PostgreSQL 17.11, Redis 7.4.11 y Caddy 2.11.8. La RAM de la laptop no se limitó. Hay que repetir la medición en el servidor contratado.

## Qué se cambió

- [Autorización](../../backend/snackup/auth.py) consulta la sesión, la matrícula y el recibo previo después de bloquear al comprador. El servidor vuelve a validar la sesión tras esperar los bloqueos de productos y local.
- [Reservas](../../backend/snackup/operations.py) reutiliza consultas parametrizadas, valida el texto y conserva la asignación de número y código de entrega dentro de la transacción. En SQLite solicita el bloqueo de escritura antes de leer existencias.
- [Persistencia en PostgreSQL](../../backend/snackup/checkout_pg.py) guarda líneas, existencias, recibo, transición y avisos en una sola operación dentro de la transacción. Una discrepancia en las cantidades escritas aborta la compra. El [motor SQL](../../backend/snackup/db.py) oculta los parámetros en los mensajes que genera SQLAlchemy.

## Conexiones en tiempo real

Durante la [segunda ejecución de carga mixta](espera-breve.json), Windows registró una entrada breve al modo de espera. Las conexiones activas bajaron de 1,000 a 985 y faltaron notificaciones. Los 900 pedidos se entregaron. La pérdida de avisos hizo fallar el ensayo.

Se cambió el [intervalo de la señal de conexión](../../backend/snackup/socketio_gateway.py) de 25 a 15 segundos en [82eae60](https://github.com/Gabino-RG/SnackUP-core/commit/82eae605c6bb33d8e013d731bdecd79a0e3aa51d). La espera por respuesta se mantuvo en 20 segundos. La [comparación controlada](prueba-de-pausa.json) detuvo el procesamiento de una API temporal durante siete segundos, justo antes de la primera señal. Con la versión anterior perdieron la conexión ambos clientes de Python. Con el ajuste, los dos confirmaron otra suscripción a los 65 s en los mismos sockets, sin reconexión. Esta prueba permite reproducir un mecanismo de desconexión, pero no atribuir con certeza las 15 pérdidas anteriores a una sola causa.

## Interrupciones y recuperación

En el [ensayo interrumpido por la suspensión de la laptop](interrupcion-carga.json) se desconectaron los 1,000 clientes. El generador recibió confirmación de 898 compras, PostgreSQL guardó 899 y el generador registró 895 entregas. No hubo claves repetidas ni descuadres de existencias. No se recuperó individualmente la confirmación faltante de esa ejecución. Se conservó la evidencia del fallo y se repitió la prueba completa en otro entorno temporal.

En un [caso separado de Edge Chromium](carrito-edge.json) se preparó el carrito con la API autenticada y se confirmó la compra en Flutter. Se interrumpió la respuesta después del HTTP 201 del servidor. Al recargar la página, el botón **Comprobar compra** reenvió el mismo contenido con la misma clave y recuperó el pedido original. Quedó un pedido de dos unidades por $20, un recibo y un movimiento de inventario de cinco a tres unidades. La API de Cocina mostró ese único pedido y el carrito se vació. La prueba usó una cuenta temporal y la compilación de Alumnos del 7 de diciembre.

| Tras recargar la página | Después de comprobar la compra |
| --- | --- |
| ![Intento conservado tras perder la respuesta](carrito-pendiente.png) | ![Detalle del mismo pedido recuperado](pedido-recuperado.png) |

### Controles de integridad

| Caso real en entorno temporal | Resultado observado |
| --- | --- |
| Se cortó la respuesta después de confirmar una compra | El cliente recibió cero bytes. Dos reintentos concurrentes recuperaron el mismo pedido. Cambiar el contenido con la misma clave devolvió HTTP 409. |
| Se detuvo la API durante la escritura | La compra interrumpida se revirtió. El arnés reinició la API tras 11.891 s de indisponibilidad. Ambos clientes recuperaron la suscripción 3.187 s después de que la API volvió a estar lista. |
| El alumno quedó sin conexión 65.016 s | Cocina avanzó tres estados y envió un mensaje. Al reconectarse, el alumno recuperó el estado y el chat y recibió el aviso de entrega en vivo. |
| Fallo inducido tras guardar el lote y antes de confirmar la transacción | El pedido, el recibo, la transición y la reserva de vale se revirtieron. Se conservaron carrito, existencias y número. Reenviar la misma compra funcionó una sola vez. |
| Restauración en otro clúster PostgreSQL | Coincidieron las 30 tablas, las 19 filas y los bytes de la imagen. Se rechazaron un archivo alterado y una imagen activa faltante. La restauración pequeña tardó 9.813 s. |

Los tres primeros casos usaron dos alumnos, un operador y clientes de protocolo HTTPS y WSS. El ensayo de recuperación de la API corresponde a la primera versión con escritura en bloque. La suite de GitHub probó además el reinicio automático del contenedor al detener Redis. Los registros se pueden consultar en [recuperación](recuperacion.json), [pruebas de transacciones](regresion-postgres.json) y [restauración](restauracion.json).

## Pruebas automatizadas y seguridad

En [GitHub Actions para 82eae60](https://github.com/Gabino-RG/SnackUP-core/actions/runs/51257175375) pasaron 684 pruebas del backend con PostgreSQL, incluidas las 17 de respaldos y la nueva comprobación del intervalo de conexión. Las 33 pruebas exclusivas de Windows que omitió Linux pasaron en la laptop con la misma versión. Comprueban el control del buzón local. La entrega de correo externo queda pendiente.

El contenedor aprobó 42 comprobaciones de HTTP y WebSocket antes del reinicio y las mismas 42 después. Chromium y WebKit abrieron los tres accesos en versiones de escritorio y móvil. Esas 12 pruebas cubren el acceso inicial con certificado de ensayo. Los recorridos de compra se midieron mediante clientes de la API. [Verificaciones por plataforma](verificaciones.json).

El flujo completo de GitHub falló en la auditoría. Se consultaron 209 versiones y apareció [GHSA-rr9w-vmjp-9cg9](https://github.com/advisories/GHSA-rr9w-vmjp-9cg9) en Pillow 13.0.0. Durante la revisión GitHub no indicaba una versión corregida. El backend no llama directamente a ImageMath. El control sigue activo. Hay que actualizar el archivo de dependencias cuando exista una versión corregida compatible y volver a probar la carga de imágenes y la auditoría. [Auditoría y pruebas de acceso](seguridad.json).

## Operación pendiente

El [monitor](../../backend/deploy/MONITOREO.md) registra alertas locales de demora, caída y recuperación. La [prueba breve](estabilidad-breve.json) hizo 16 comprobaciones HTTPS y dos ciclos de compra, recepción en Cocina, cancelación y reposición. Las entradas HTML corresponden a compilaciones locales del 7 de diciembre.

Windows registró una suspensión por batería el 22 de diciembre. La [primera medición de continuidad](interrupcion-monitor.json) perdió 94 rondas y 18 ciclos. Se detuvo y se confirmó la limpieza. La [segunda medición](../optimizacion-compras-2026-12-26/continuidad.json) del 22 al 23 de diciembre alcanzó 1,408 de 1,440 rondas y 285 de 288 compras. Cocina recibió las 285 y se restituyeron las existencias. Las omisiones impidieron aprobar las 24 horas. Se eliminó el entorno temporal. La [siguiente prueba](../optimizacion-compras-2026-12-26/README.md) incorpora una solicitud temporal de energía de Windows.

Antes de abrir al público hay que validar dominios, certificados, correo y notificaciones en dispositivos reales, repetir carga y recuperación en el hosting, configurar quién atiende las alertas y activar el [respaldo programado](../../backend/deploy/RESPALDOS.md) con almacenamiento cifrado independiente y retención definida. El temporizador de ejemplo no se instaló en la laptop.
