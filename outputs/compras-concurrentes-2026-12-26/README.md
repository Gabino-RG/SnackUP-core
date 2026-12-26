# SnackUP · Compras simultáneas del 26 de diciembre

**Las 15,000 compras de las tres configuraciones de la [versión final](https://github.com/Gabino-RG/SnackUP-core/commit/79fc4c1bf4393aedd6d258d5fc4775d168fa340e) se confirmaron al primer intento.** Se enviaron en 15 ráfagas de 1,000 solicitudes. Ninguna de esas solicitudes devolvió HTTP 500. La comprobación de SQL encontró un pedido y un comprobante por clave y verificó la cancelación y reposición de cada compra.

La configuración con 2 escrituras simultáneas por proceso obtuvo una mediana de 1.588 s para el p95 de las cinco rondas. Su mejor ronda alcanzó 1.427 s y la más lenta tardó 1.623 s. Solo una de las cinco rondas cumplió todos los criterios. La meta de 1.5 s sigue pendiente de confirmación sostenida.

## Resultados por serie

Los tres tiempos de cada fila corresponden al mínimo, la mediana y el máximo de los p95 de sus ráfagas, expresados en milisegundos. Todas las rondas tienen el mismo peso.

| Evidencia | Cambio medido | Escrituras por proceso | Confirmadas al primer intento | Mejor p95 | Mediana p95 | Peor p95 | Rondas aprobadas |
| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: |
| [serie01](serie01.json) | Consulta conjunta de local, productos y número | 2 | 3,000/3,000 | 1,754.17 | 1,783.25 | 1,916.32 | 0/3 |
| [serie02](serie02.json) | Reintento tras reversión y escritura del carrito | 2 | 4,000/4,000 | 1,527.97 | 1,711.16 | 1,988.87 | 0/4 |
| [serie03](serie03.json) | Conexiones recientes y respuesta validada en el mismo hilo | 2 | 5,000/5,000 | 1,438.76 | 1,663.23 | 1,837.32 | 1/5 |
| [serie04](serie04.json) | Versión final | 2 | 5,000/5,000 | 1,426.86 | 1,587.51 | 1,623.50 | 1/5 |
| [serie05](serie05.json) | Versión final | 1 | 5,000/5,000 | 1,936.24 | 1,958.56 | 2,896.72 | 0/5 |
| [serie06](serie06.json) | Versión final | 3 | 5,000/5,000 | 1,738.12 | 1,812.79 | 1,908.47 | 0/5 |

También se conservó la [primera ráfaga independiente](primera-rafaga.json) de esta sesión, con 1,000 confirmaciones y p95 de 2,088.17 ms, previa a las series. Como referencia, en las [pruebas anteriores](../optimizacion-compras-2026-12-26/README.md) con dos escrituras por proceso la mediana de los p95 fue de 3,014.38 ms. Las condiciones de la laptop variaron durante las pruebas.

## Configuración para repetir la medición

Las tres últimas series utilizaron los mismos archivos del backend, con huella verificada contra la versión publicada. Se propone este punto de partida para el siguiente ensayo de la API con ocho núcleos. Los valores describen la medición local. La instalación habitual y el proceso de 24 horas conservaron sus configuraciones.

```dotenv
SNACKUP_WORKERS=8
SNACKUP_WRITE_CONCURRENCY=2
SNACKUP_POOL_SIZE=8
SNACKUP_MAX_OVERFLOW=3
SNACKUP_PASSWORD_CONCURRENCY=2
```

En [GitHub Actions](https://github.com/Gabino-RG/SnackUP-core/actions/runs/52019967867) pasaron 695 pruebas del backend y se omitieron 33. El contenedor y los accesos en Chromium y WebKit pasaron. La auditoría de dependencias registró un hallazgo pendiente y mantuvo el flujo de trabajo en rojo.

## Criterio de aceptación

Cada ráfaga envió 1,000 compras por HTTPS desde 1,000 cuentas distintas, repartidas entre cuatro locales. El p95 mide cuánto tardó en responder el 95 % de los primeros intentos. Para aprobar una ráfaga se requieren menos de 10 fallos iniciales, p95 inferior a 1,500 ms y 1,000 confirmaciones distintas tras un máximo de un reintento automático por compra. Se comprueban también los códigos de respuesta, los pedidos en SQL, la cancelación de todos los pedidos y la restitución del inventario.

Las cuentas se autenticaron y consultaron el menú antes de comprar. Cada solicitud lanzó una compra de una unidad en efectivo y con su propia clave de idempotencia. La latencia de la compra excluye el inicio de sesión y la consulta del menú. Se enviaron solicitudes de un solo producto sin filas de carrito. Las compras con carrito se verificaron por separado en las pruebas funcionales. Cada serie conservó sus pedidos anteriores y reutilizó las sesiones para las siguientes rondas. Para contar solo las compras nuevas se restó el total previo y se cruzaron las claves y los identificadores con PostgreSQL. El tiempo del menú se conserva por separado en los archivos de resultados. En la serie 04, el p95 de las consultas del menú estuvo entre 3.58 y 4.05 segundos.

El ensayo se ejecutó en la laptop Windows con batería mientras continuaba una prueba independiente de 24 horas. El seguimiento de 24 horas arrancó sobre la revisión anterior `1dbabae` y conserva su propia copia del backend. Ocho hilos lógicos de ocho núcleos físicos atendieron los servicios y cuatro núcleos distintos generaron las peticiones. Se usaron ocho procesos de API, ocho conexiones SQL más tres adicionales por proceso, PostgreSQL 17.11, Redis 7.4.11 y Caddy 2.11.8 con certificado local verificado. La RAM estaba sin límite artificial. La prueba cubre la API local. Queda por medir el servidor contratado, la red externa y el flujo completo desde dispositivos físicos.

## Corrección de la reserva

El [fallo intermitente anterior](../optimizacion-compras-2026-12-26/README.md) dejó un HTTP 500 sin traza de servidor. Se reprodujo un caso concreto de 500 al provocar que la versión del producto en PostgreSQL dejara de coincidir con la versión leída antes de guardar la reserva. Fue una prueba de fallo controlado, separada de las mediciones de carga. La causa del incidente anterior sigue sin confirmar.

| Caso | Resultado después de la corrección |
| --- | --- |
| Una escritura incompleta | Se revierte la transacción y se intenta una sola vez más con la misma clave, sesión SQL nueva y nueva comprobación del acceso, precio e inventario. Se confirma una compra y se consume una unidad. |
| Dos conflictos seguidos | HTTP 503 con indicación de reintento. El carrito, la numeración y las existencias quedan intactos. Repetir la misma petición recupera una compra única. |
| Reintento interno | Una petición consume una sola unidad de la cuota del alumno. |
| Token vencido o sesión revocada mientras se esperaba por el producto | HTTP 401, sin pedido, movimiento de inventario, comprobante ni notificación. |

La [prueba de escritura incompleta](../../backend/tests/test_v3_operations.py) falló dos veces antes del cambio con HTTP 500. La [regresión de PostgreSQL](regresion.json) incluye esas dos pruebas fallidas y los resultados posteriores. Pasaron los 21 casos seleccionados, incluidas las [pruebas de bloqueo y caducidad](../../backend/tests/test_v3_operations_concurrency.py).

## Cambios y alcance

- La [ruta de creación](../../backend/snackup/v3_operations.py) abre y cierra la sesión en un mismo hilo. Mantiene el modelo de respuesta y la exclusión de campos opcionales.
- La [autorización](../../backend/snackup/auth.py) valida el token firmado en cada intento de la transacción, vuelve a verificar su vigencia tras las esperas y consulta la sesión y el padrón actualizados. Los datos verificados se conservan solo durante el intento.
- La [reserva](../../backend/snackup/operations.py) prepara los identificadores antes de bloquear existencias. PostgreSQL obtiene el local, los productos ordenados y el contador en una sola consulta. La lectura de la clave de idempotencia permanece separada del bloqueo del alumno para observar transacciones recién confirmadas.
- La [escritura de PostgreSQL](../../backend/snackup/checkout_pg.py) comprueba los conteos de inventario, artículos, avisos, comprobantes, historial y filas del carrito. Ante una inconsistencia registra solo los conteos. El reintento se limita a discrepancias comprobadas antes de confirmar la transacción.
- El [grupo de conexiones](../../backend/snackup/db.py) reutiliza primero las conexiones más recientes y comprueba que sigan disponibles.
