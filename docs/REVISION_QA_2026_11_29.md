# Cierre QA verificado - entrega APK 1.0.4+14

## Corte vigente de esta entrega

- APK entregado: **1.0.4+14**, código `d5d537403d6bb3d027da48f8b6763a03dc372d7b`, SHA256 `876c38883dbbcb9cbf1985f85036d2709c38aa2a2d8e514c1786ffaecd7683fd`.
- CI 14 aprobada: 66 Flutter,135 comprobaciones Rules; análisis 0 errores/advertencias y 182 infos. Android físico Samsung SM-S908E/Android 16 verificado.
- Reglas publicadas y cotejadas; índices requeridos habilitados y sonda posterior 9/9 aprobada.
- Negocio beta aislado: CRUD completo, dos pedidos, reserva/cancelación con restitución y entrega por QR óptico real. La cámara fue denegada/reintentada, autorizada durante uso y cerrada al terminar.
- Inventario3r0→2r1→3r0→2r1→2r0. Informe 97/97 de comparación local de snapshots; no confundir con135 pruebas de Rules.
- Estadísticas $12/1 completado de prueba; histórico $12, recompra actual $15 sin tercer pedido. Producto QA eliminado, negocio cerrado y pedidos históricos conservados.
- Credenciales, Auth UID y archivos privados excluidos de la documentación pública. No se afirma correo recibido, push con app cerrada ni cobro real.

## Avance posterior conservado

La rama `1505ffde134610347ef0557c78e9e8d0995ea591` usa1.0.5+15 e incorpora el desmontaje preventivo de PageView/listeners antes de cerrar sesión. Su CI está aprobada: https://github.com/Gabino-RG/SnackUP-core/actions/runs/46345694450 . No se ha atribuido al15 la validación física del14. La reproducción exacta del APK entregado requiere checkout del commit d5 indicado arriba. Se preserva la mejora del compañero.

## Histórico previo al cierre de nube y teléfono

El texto siguiente conserva la revisión anterior. Sus pendientes de nube, inventario, imágenes faltantes y aceptación física quedaron sustituidos por el cierre acreditado arriba; la recepción de correo y demás límites indicados continúan sin afirmarse. No describe el estado actual de entrega14.

<details><summary>Revisión anterior conservada íntegramente</summary>

# Revisión QA y correcciones del Sprint 10

La revisión externa del 29 de noviembre probó el código `70a55c3` mediante un APK `1.0.2+12` en Samsung SM-S908E, Android 16/API 36. Reportó instalación y recorrido estudiantil correctos dentro de su alcance, sin enviar pedidos ni realizar cobros. El archivo de revisión se conserva en el paquete de evidencias de la documentación.

## Correcciones preparadas en 1.0.5+15

- Recogida pasada: se rechaza una hora anterior o igual al momento actual al seleccionar y al confirmar. La selección conserva su fecha, por lo que también se rechaza si vence al cambiar de día. El pedido inmediato limpia ambas variables de programación.
- Selector de hora: ayuda, botones, campos de hora/minuto y error de formato en español.
- Recompra: consulta de catálogo en servidor; precio, nombre y foto actuales. No reutiliza el precio del pedido histórico; omite artículos sin disponibilidad o stock suficiente y comunica las omisiones.
- Cierre de sesión: desmonta el PageView y sus listeners antes de revocar la sesión. Es una mejora preventiva; la desaparición de PERMISSION_DENIED debe comprobarse en el teléfono mediante logcat.
- Pubspec y CI usan la misma versión 1.0.5+15 para evitar entregar otra compilación con código 12.

## Validación

66 pruebas Flutter aprobadas en la integración final. Flutter 3.32.4/Dart 3.8.1. Análisis con código 0, sin errores ni advertencias y 182 avisos informativos. Los resultados corresponden a ejecución local, no al nuevo recorrido físico. La advertencia de Firestore no se presenta como resuelta sin una nueva muestra del dispositivo.

## Pendientes del backend

Se confirmó que el inventario se valida pero no se descuenta. El usuario limitó previamente las modificaciones de base de datos a la función de fotos. No se desplegaron reglas ni se modificaron datos durante esta revisión. Se propone una transacción autorizada que revalide existencias, descuente una vez y defina devolución al cancelar; requiere revisión de reglas y concurrencia. La recogida también necesita validación del servidor para rechazar solicitudes directas fuera de la UI.

## Capturas para aceptación

1. Versión 1.0.5+15 instalada, modelo y Android.
2. Selector en español, rechazo de hora pasada y aceptación de hora futura/pedido inmediato.
3. Precio histórico, precio actual y carrito de la recompra.
4. Grabar carrito, cierre de sesión y nuevo acceso; adjuntar logcat.
5. Pedido con más de dos artículos distintos, desplegado y contraído.
6. Negocio: foto elegida, guardado y actualización inmediata de Mi Menú.
7. Pedido entre ambos roles hasta entregado, cámara permitida/denegada y alternativa manual.
8. Recuperación de contraseña y fallo/recuperación de clima.

El reporte enumera capturas existentes en una carpeta `android/`, pero esas imágenes no se adjuntaron al TXT. Deben incorporarse como evidencia externa de la versión anterior, sin atribuirles las correcciones posteriores. La acción de confirmar inicialmente fuera del área visible fue descartada como defecto por QA porque se mostró al desplazar la pantalla.

## Integración con las actualizaciones remotas

Se integraron 8a55733 y d5d5374 conservando las implementaciones de pickup_schedule, reorder_plan y OrderFulfillmentService. El inventario ahora dispone de transacción local de reserva al preparar, devolución al cancelar y control de repetición. Las tres suites de Firestore pasaron 135 comprobaciones en emulador, incluidas 47 de inventario y concurrencia. Esto actualiza el pendiente de código descrito arriba: queda por verificar el backend publicado y la aceptación física. No se desplegaron reglas ni se escribieron datos reales. Los helpers alternativos iniciales se retiraron para evitar dos implementaciones del mismo flujo.

</details>
