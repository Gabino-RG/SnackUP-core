# SnackUP · Pruebas del 26 de diciembre de 2026

**La ráfaga de 1,000 compras sigue pendiente de aprobación.** En las tres repeticiones con la misma versión y dos escrituras concurrentes por proceso se confirmaron 2,999 de 3,000 compras al primer intento. Una devolución HTTP 500 requirió recuperación manual con la misma clave. Las tres terminaron con 1,000 pedidos distintos, sin diferencias de inventario. Ninguna alcanzó la meta de latencia.

Se evaluó el [cambio de compra e imágenes](https://github.com/Gabino-RG/SnackUP-core/commit/1dbabaed0608584f84913a435ecb8e80622071ac) en la rama de integración. PostgreSQL bloquea los productos en orden antes de asignar el número del local. El alta del pedido condiciona la escritura de existencias, renglones, comprobante, historial y avisos. Si el código de entrega coincide con otro, se vuelve a intentar sin descontar dos veces. Los vales conservan el alta previa del pedido en la misma transacción. La autorización vuelve a comprobarse después de la espera por existencias.

## Compras simultáneas

Se usaron 1,000 cuentas temporales distintas. Cada una abrió el menú y envió una compra de una unidad por HTTPS. Se repartieron entre cuatro locales. La medición empieza al lanzar las compras con conexiones abiertas y excluye el acceso y la consulta del menú. El p95 indica cuánto tardó en responder el 95 % de los intentos, incluidos los errores. La aceptación exige menos de 10 fallos iniciales, p95 inferior a 1.50 s y 1,000 confirmaciones únicas con un máximo de un reintento automático por intento elegible.

| Ejecución | Variante | Primer intento | p50 | p95 | p99 |
| --- | --- | ---: | ---: | ---: | ---: |
| menu02 | Referencia anterior | 1,000 | 1.74 s | 2.95 s | 3.12 s |
| menu03 | Escritura conjunta, con pruebas paralelas | 1,000 | 1.90 s | 3.40 s | 3.60 s |
| menu04 | Bloqueo de existencias y numeración en una consulta | 1,000 | 1.65 s | 2.75 s | 2.93 s |
| menu05 | Versión final, dos escrituras por proceso | 1,000 | 1.48 s | 2.26 s | 2.35 s |
| menu06 | Versión final, una escritura por proceso | 1,000 | 1.68 s | 2.74 s | 2.89 s |
| menu07 | Versión final, dos escrituras por proceso | 999 | 2.28 s | 3.64 s | 3.81 s |
| menu08 | Versión publicada, dos escrituras por proceso | 1,000 | 1.73 s | 3.01 s | 3.23 s |

El p95 mediano de las tres ejecuciones comparables fue de 3.01 s. La variación observada impide atribuir una mejora sostenida al cambio. En menu07 la política automática excluyó el error 500. El reenvío posterior recuperó el pedido sin duplicarlo. La siguiente ejecución incorporó un registro de clases de excepción y ubicaciones del código. El error no reapareció y queda por determinar la causa. Debe repetirse la medición con alimentación continua y en el servidor de destino.

En las siete ejecuciones se verificaron en SQL los pedidos, se cancelaron las compras y se comprobó el inventario. No se detectaron claves, códigos ni números duplicados, inventario negativo, interbloqueos ni eventos pendientes. Cada entorno temporal se eliminó al terminar. Los [resultados por ejecución](compras.json) incluyen las trazas de tiempo, los resultados fallidos y las huellas de las fuentes. Las huellas de menu05 a menu08 coinciden. Las pruebas anteriores al commit identifican el último commit disponible al copiar los archivos de trabajo.

**Entorno.** Laptop Windows con batería, ocho hilos lógicos de ocho núcleos físicos para servicios y otros cuatro núcleos para el generador. Ocho procesos de API con ocho conexiones SQL y tres adicionales por proceso. PostgreSQL 17.11, Redis 7.4.11 y Caddy 2.11.8 con validación TLS local. RAM sin límite artificial. Estas mediciones cubren la API y excluyen sesiones WebSocket, navegación en teléfonos y el perfil de 2 GB.

## Seguridad y regresiones

- Pasaron [18 comprobaciones con PostgreSQL](postgresql.json). Incluyen sesión revocada durante el bloqueo del producto, colisiones de códigos, reversión de la compra, vales y conservación del inventario.
- Las dos rutas de imágenes aceptan JPEG, PNG y WebP de una sola imagen. Comprueban el tipo declarado, el límite de 20 millones de píxeles y el máximo de 8,192 píxeles por lado. Pasaron [34 pruebas y cuatro cargas desde el cliente Flutter](seguridad.json) contra una API local. Se comprobó también la lectura de los archivos WebP.
- La auditoría de 209 versiones encontró [GHSA-rr9w-vmjp-9cg9 en Pillow 13.0.0](https://github.com/advisories/GHSA-rr9w-vmjp-9cg9). Al cierre de la revisión no había una versión estable corregida. Una prueba detecta importaciones directas de ImageMath. El aviso permanece abierto.
- En [GitHub Actions](https://github.com/Gabino-RG/SnackUP-core/actions/runs/52016134935) pasaron 692 pruebas de backend y se omitieron 33. El control de dependencias falló. El contenedor pasó las pantallas de acceso en Chromium y WebKit, además de 42 comprobaciones HTTP y WebSocket antes de reiniciar y otras 42 después.
- En Windows pasaron las [33 pruebas del control del buzón local](buzon-windows.json) que requieren esta plataforma. El envío de correo institucional queda fuera de su alcance.

## Continuidad

El [ensayo del 22 al 23 de diciembre](continuidad.json) omitió 32 rondas y tres compras. El nuevo control pasó una prueba de 45 segundos con 20 comprobaciones HTTPS y tres compras. Windows confirmó la solicitud temporal de energía y su liberación.

La repetición de 24 horas comenzó el **26 de diciembre a las 16:13:58**, hora de Ciudad de México. El cierre previsto es el **27 de diciembre a las 16:13:58**. Su resultado queda pendiente. Se comprueba cada minuto la disponibilidad de la API y las entradas de Alumnos, Cocina y Administración. Cada cinco minutos se renuevan las sesiones, se crea un pedido, se verifica en Cocina, se cancela y se comprueba la reposición. Se esperan 1,440 rondas y 288 compras. El ensayo usa un proceso de API, la misma huella del backend que menu08 y las compilaciones locales de los portales del 7 de diciembre. Mide continuidad con tráfico ligero.

La solicitud temporal de Windows mantiene el sistema activo frente a la inactividad. El equipo debe permanecer conectado a la corriente con la tapa abierta. Se conservan las protecciones de batería crítica. Una suspensión registrada, una ronda perdida o una compra fallida impiden aprobar el ensayo.

El [verificador de cierre](verificar_24h.py) lee los cuatro archivos de una ejecución finalizada, comprueba la secuencia, las respuestas, los recuentos SQL y la limpieza. El proceso local deja su dictamen en `verification.json` al salir. Para repetir la verificación en la laptop desde la raíz del repositorio se usa el siguiente comando.

```powershell
python outputs/optimizacion-compras-2026-12-26/verificar_24h.py tmp/snackup-step3/stability/continuidad24
```
