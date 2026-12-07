# Calificaciones, registro administrativo y recorrido integrado

Fecha: 7 de diciembre de 2026. Rama: `codex/integracion-local-completa`, sobre `5215dfe71132c4853ab48ed399c96543ad68ef47` con cambios locales. No se publicó ni fusionó la rama durante este ensayo. La publicación posterior del candidato y sus validaciones completas se registran en el [informe de preproducción](qa-preproduccion-2026-12-07.md); los resultados siguientes conservan el alcance y las compilaciones originales de este recorrido.

## Entorno y conservación

Se utilizó una copia temporal verificada de PostgreSQL 17.11, con API y compilaciones reales. Los pedidos, mensajes, valoraciones y solicitudes se enviaron desde las pantallas; no se sustituyeron respuestas del backend. El pago se registró como efectivo sin cobro ni preparación física. Las pruebas automatizadas usan fixtures separados.

- Respaldo previo: `backup-d1a922f4df99404a836efdf38a3af86b`, conservado en la ubicación privada de la instalación.
- Base principal: 30 tablas y 586 registros. Comparación final: `originalUnchanged: true`.
- El clon se eliminó al finalizar; las cuentas y contraseñas originales no se cambiaron.
- Los correos se capturaron mediante SMTP local en Mailpit. Push permaneció deshabilitado en el clon para no contactar dispositivos copiados.
- Rama de respaldo conservada en `006ef99e461d1ced33116ef338bcf3e9d7b2ec4d`.

La instalación principal quedó nuevamente iniciada con las tres compilaciones del lote `44468228583f4be98ebc3d29b2ccdc75`. Huella de fuentes: `14ef90e8204a5b9f32b507eb893265a4ec1deb6b0bc563db0703865f3a7357ad`.

## Cambios realizados

1. Los textos identifican explícitamente la valoración de **cafetería**, sus aspectos y su diferencia respecto a las reseñas de platillos.
2. Cada platillo conserva su propio borrador. Cambiar de producto ya no arrastra su puntuación o comentario al siguiente; cambiar de cuenta descarta los borradores.
3. El detalle privado del pedido incorpora `reviewedProductIds`: al reabrirlo, la UI reconoce los productos ya reseñados. El campo solo se entrega al propietario; no añade consultas a listados ni cambia `isRated`, que corresponde a la cafetería.
4. Los filtros académicos administrativos con catálogo comparan identificadores exactos. Un registro sin identificador no se incluye por compartir un nombre; el modo legado conserva su búsqueda por nombre explícita.

No se reprodujo una mezcla de reseñas de productos con valoraciones de cafetería en la UI actual. El alias V3.2 `{stars, comment}` se conserva deliberadamente para clientes anteriores; no lo utiliza el flujo actual de reseñas de platillos. No se corrigieron retrospectivamente datos históricos ni se asignó una causa no demostrada al incidente anterior.

## Casos desde las pantallas

Edge automatizado con Playwright, tamaños de 390 × 844 y 1440 × 1000. Se comprobaron los formularios reales y se inspeccionaron capturas. El permiso maestro también se contrastó con dos consultas de lectura autenticadas desde el navegador.

| Caso | Esperado y observado |
|---|---|
| Pedido y recepción en Cocina | Pedido 15: una torta de pollo ($35.50) y un agua de jamaica ($18), total $53.50. Creación HTTP 201 y mismo pedido, productos y total en Cocina. |
| Chat en ambos sentidos | Mensaje de Cocina visible al alumno y respuesta del alumno visible en Cocina; ambos envíos HTTP 201. |
| Preparación y entrega | Aceptación, preparación, listo y entrega HTTP 200. El alumno recibió los estados; se confirmó la entrega con su código copiado desde la UI. |
| Borradores de dos platillos | Torta: 1 estrella/comentario A; agua: 5 estrellas/comentario B. El producto nuevo empezó vacío y volver al anterior restauró su borrador. Ambos cuerpos enviados coincidieron con su producto. |
| Reabrir reseñas | Después de enviar ambas, no se ofreció repetirlas. El servidor conservó los identificadores reseñados. |
| Separación de agregados | Las dos reseñas de platillos dejaron las opiniones administrativas en 6, sin sumar valoraciones de cafetería. |
| Reseña pública de producto | La torta mostró el comentario nuevo y 3/5 entre 2 reseñas: una anterior de 5 y la nueva de 1. |
| Cafetería y aspectos | General 4, alimentos 5, servicio 3: HTTP 201; Administración recibió los mismos valores, carrera y grupo. |
| Gráficas del primer caso | General 4.0; alimentos 5.0; servicio 3.0, una respuesta por aspecto. |
| Cero y aspectos omitidos | Otro pedido entregado recibió 0 general, sin enviar alimentos/servicio. Con ambas opiniones: promedio 2.0; 50% de cero y 50% de cuatro estrellas. Alimentos permaneció en 5.0/1 respuesta y servicio en 3.0/1 respuesta. |
| Filtros académicos | La carrera y grupo correspondientes conservaron las 2 opiniones; otra carrera mostró 0. |
| Registro administrativo | Solicitud desde UI HTTP 202, confirmación por enlace SMTP local HTTP 204. Antes de aprobar, el acceso devolvió HTTP 403. |
| Aprobación y permisos | La cuenta maestra aprobó HTTP 200; el administrador nuevo accedió HTTP 200. Consulta de opiniones: 200. Consulta maestra de solicitudes: 403; sus controles no aparecen en su UI. |
| Pérdida y recuperación de conexión | Desconexión real del contexto del navegador: aviso visible y conservación de la lectura anterior. Al restaurar la conexión y reintentar, HTTP 200, aviso retirado y filtros conservados. |

Resultado final del recorrido: **17 comprobaciones registradas, cero errores JavaScript de página y cero respuestas HTTP 5xx**. Los rechazos esperados por falta de aprobación/permisos forman parte de los casos aprobados.

## Pruebas automatizadas y revisión

- **38** pruebas Flutter de Alumnos: navegación, separación de solicitudes de valoración y reseña, borradores y reapertura.
- **31** pruebas Flutter de Administración: filtros, catálogo académico y compatibilidad con fuentes legadas.
- **35** pruebas con PostgreSQL 17.11: privacidad del detalle, reseñas, concurrencia, contrato OpenAPI y regresiones V3.2. Cero fallos y cero omitidas. La base vacía temporal también se eliminó.
- Análisis estático de los archivos Dart afectados sin incidencias; tres compilaciones release correctas.
- Revisión estática independiente de los cambios de este ensayo sin hallazgos nuevos.

Total dirigido de esta intervención: **104 pruebas automatizadas aprobadas**, aparte del recorrido visual. Las 212 del ensayo anterior de instalación/identidad se documentan por separado; no se presentan como una ejecución nueva.

## Evidencias

- [Resultados del recorrido](../outputs/calificaciones-registro-2026-12-07/ui-calificaciones-resultados.json) y [peticiones sin cuerpos, tokens ni parámetros](../outputs/calificaciones-registro-2026-12-07/requests.jsonl).
- [Resultados PostgreSQL](../outputs/calificaciones-registro-2026-12-07/postgres-3d7751cdea8d45f3be6283d164352430/resultados.json) y [log](../outputs/calificaciones-registro-2026-12-07/postgres-3d7751cdea8d45f3be6283d164352430/pytest.log).
- [Conservación y eliminación del clon](../outputs/calificaciones-registro-2026-12-07/conservacion-datos.json).
- [Instalación principal nuevamente disponible](../outputs/calificaciones-registro-2026-12-07/instalacion-principal-final.json): tres portales y dos rutas de salud con HTTP 200. Es una comprobación de disponibilidad posterior, separada de los casos funcionales del clon.
- [Cocina recibe el pedido](../outputs/calificaciones-registro-2026-12-07/capturas/04-cocina-recibe-pedido-15.png).
- [Gráficas en móvil](../outputs/calificaciones-registro-2026-12-07/capturas/21-graficas-movil.png) y [lectura de resultados en PC](../outputs/calificaciones-registro-2026-12-07/capturas/22-graficas-pc.png).
- [Reseña del producto en móvil](../outputs/calificaciones-registro-2026-12-07/capturas/23-resena-producto-publicada-movil.png).
- [Administrador pendiente bloqueado](../outputs/calificaciones-registro-2026-12-07/capturas/26-administrador-pendiente-bloqueado.png), [autorizado en móvil](../outputs/calificaciones-registro-2026-12-07/capturas/27-administrador-autorizado-movil.png) y [en PC](../outputs/calificaciones-registro-2026-12-07/capturas/28-administrador-autorizado-pc.png).
- [Desconexión](../outputs/calificaciones-registro-2026-12-07/capturas/29-administracion-sin-conexion.png) y [recuperación](../outputs/calificaciones-registro-2026-12-07/capturas/30-administracion-conexion-recuperada.png).

## Límites y trabajo posterior

Este ensayo no acredita todas las funciones de la aplicación, una nueva prueba física Android/cámara/Push ni capacidad de 1,000 alumnos con 2 GB y 2 núcleos. La gráfica temporal tuvo un solo día de datos del ensayo: se verificó su promedio, no una tendencia de varios días. No se certificó paginación analítica bajo inserciones concurrentes masivas.

Siguen pendientes los recursos institucionales de TI: servidor y HTTPS, padrón autorizado, remitente SMTP externo y su entrega real. Mailpit permite el flujo local, pero no envía al buzón universitario. La carrera depende del padrón, no se deduce solamente del correo.
