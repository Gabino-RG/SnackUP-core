# Validación del rediseño de Cocina y Administración

Fecha local: 14 de noviembre de 2026, Ciudad de México. Rama: `codex/integracion-local-completa`. Las carpetas de evidencias llevan fecha y hora UTC.

## Alcance y datos

Se comprobaron los cinco cambios de presentación solicitados para los paneles del personal:

1. Administración: sustituir el indicador de progreso de opinión por carrera por promedio y cantidades explícitas.
2. Administración: presentar las calificaciones, distribución de estrellas y respuestas por aspecto de cada local, sin una estrella global que mezcle locales.
3. Administración: explicar qué mide la lectura de resultados, qué filtros están aplicados y cuántas opiniones/respuestas intervienen; permitir revisar las opiniones de 0–2 estrellas.
4. Administración: redistribuir los indicadores con icono grande a la izquierda y nombre, valor y descripción a la derecha.
5. Cocina: recuperar encabezados de etapas, iconos, colores, importes destacados y estados vacíos de las pantallas originales, conservando las acciones del flujo REST.

La referencia de Cocina se consultó en modo de solo lectura: `origin/respaldo/2026-10-13-antes-restablecimiento:app/lib/features/business/view_orders_screen.dart` y `app/lib/features/business/order_list_tab.dart`. La adaptación está en `app/lib/features/operations/business_portal.dart`.

Las pruebas de navegador usaron las cuentas locales existentes, acceso por las pantallas y respuestas del servidor local con PostgreSQL. No se agregaron cuentas, pedidos, opiniones ni semillas; no se interceptó la API para devolver datos inventados y no se ejecutó SQL de modificación. Los únicos cambios de sesión fueron autenticación/cierre de sesión y preferencias locales de apariencia.

Datos observados: tres locales registrados y seis opiniones en el período consultado. Un local tenía las seis valoraciones generales: una de cero estrellas, tres de cuatro y dos de cinco; promedio redondeado 3.7/5. Los otros locales se presentan sin valoraciones generales. Los informes automatizados guardan agregados, no cuerpos de respuestas ni credenciales.

## Casos ejecutados

| Caso | Comprobación | Criterio de aceptación |
|---|---|---|
| ADM-01 | Indicadores del resumen en claro y oscuro | Nombre, valor, icono y descripción legibles en PC y móvil. |
| ADM-02 | Tarjetas de calificación por local | Promedio, cantidades y las seis frecuencias de 0–5 estrellas coinciden con los registros reales filtrados; ausencia de datos explícita. |
| ADM-03 | Opinión por carrera y lectura de resultados | Encabezados y contenido visibles, alcance y cantidades comprensibles, sin barra de progreso por carrera. |
| ADM-04 | Acción para revisar opiniones de 0–2 estrellas | Abre Opiniones y aplica el filtro; si no hay opiniones negativas el control no se ofrece. |
| ADM-05 | Búsqueda sin coincidencias y limpieza de filtros | Muestra estado vacío y permite recuperar los resultados existentes. |
| ADM-06 | Secuencia de filtros tras cambiar de ancho | Abrir, buscar, limpiar y cerrar a 390 px; pasar a 360 px, revisar opiniones negativas, volver al resumen y volver a abrir/buscar. No debe aparecer un ErrorWidget. |
| COC-01 | Tablero de pedidos | Encabezados, etapas, importes y acciones legibles; tres columnas en PC y selector de etapas en móvil. |
| COC-02 | Búsqueda y selector de etapas | Una búsqueda sin coincidencias produce listas vacías; se puede recorrer Nuevos, Preparando y Listos y limpiar la búsqueda. |
| COC-03 | Navegación de Cocina | Productos, Historial, Resumen, Mi local y regreso a Cocina cargan sus pantallas correspondientes. |
| COC-04 | Etiquetas del menú móvil | Una sola línea sin letras sueltas ni superposición; nombres completos a 360 px y elipsis controlada a 320 px cuando hace falta, conservando el nombre accesible y tooltip. |
| COM-01 | Inicio/cierre de sesión por perfil | El servidor reconoce el perfil correcto y cada navegador termina con su sesión cerrada. |
| COM-02 | Integridad del alcance | Sin escrituras de negocio, cambios de fuentes/compilado de Alumnos ni cambios en la referencia de respaldo. |

Las acciones de negocio sobre pedidos no se vuelven a ejecutar en este recorrido visual de solo lectura. Su cobertura de regresión está en la suite Flutter. La prueba de `Analizar local` comprueba el filtro, la tarjeta única, el título de evolución y el alcance de lectura; también incluye un local no registrado.

## Hallazgo y corrección

La secuencia ADM-06 descubrió un defecto real en Edge después de cambiar de 390 a 360 px: al volver a abrir y desplazar los filtros, el buscador se sustituía por un rectángulo gris. No era únicamente un problema de localización del control en Playwright. La consola de Dart registró `TypeError: false: type 'bool' is not a subtype of type 'double?'`.

La reproducción se conserva localmente en `backend/reports/staff-visual-refresh/2026-11-14T23-54-54-610Z/report.json`. La investigación detectó una colisión de almacenamiento de estado entre el `ExpansionTile` y el desplazamiento del campo de texto. Se corrigió asignando al buscador la clave propia `PageStorageKey('admin-comment-search')`, para separar el desplazamiento numérico del estado booleano de expansión. La regresión de widget de esta secuencia pasó en claro y oscuro.

**Corrección verificada:** la matriz final pasó sobre las compilaciones corregidas, incluida la secuencia Edge de 390 a 360 px que provocaba el fallo. No aparecieron excepciones de Flutter en `console.log`, `console.error` o `console.warn`, ni errores JavaScript de página.

Durante la preparación del checker también se corrigieron selectores de accesibilidad propios de Flutter: nombres que incorporan contadores/índices, clic sobre el área real del menú y desplazamiento hasta contenido visible. Esos intentos fallidos siguen conservados y no se cuentan como pruebas aprobadas.

## Resultados de navegador y revisión final

| Motor/navegador | Portales y tamaños | Controles automatizados | Capturas | Resultado |
|---|---|---:|---:|---|
| Chromium mediante Microsoft Edge 157.0.4341.46 | Administración y Cocina; 1440, 390 y 360 px | 24 | 45 | Aprobado, proceso con salida 0 |
| WebKit 26.5 | Administración y Cocina; 1440, 390 y 360 px | 24 | 45 | Aprobado, proceso con salida 0 |

La matriz completa produjo **48 controles aprobados y 90 capturas**, con ambos temas. Son controles agrupados de recorrido; no equivalen a 48 funciones independientes ni sustituyen la suite de pruebas del código. La revisión visual incluyó indicadores, calificaciones, carrera, lectura, estados vacíos y tablero de Cocina. No se detectó desbordamiento horizontal del documento.

Evidencias finales locales, excluidas de Git:

- Edge: `backend/reports/staff-visual-refresh/2026-11-15T00-01-27-828Z/report.json` y sus 45 imágenes PNG.
- WebKit: `backend/reports/staff-visual-refresh/2026-11-15T00-01-27-824Z/report.json` y sus 45 imágenes PNG.

En ambos pases se observaron cero peticiones de escritura de negocio y cero excepciones Dart/JavaScript. El 401 de la comprobación inicial de sesión antes de iniciar sesión es esperado y queda registrado separadamente en los mensajes de consola; no se acepta como excepción de Flutter ni se omiten otros errores del navegador.

La inspección visual posterior detectó etiquetas inferiores de Cocina partidas en pantallas estrechas. Se corrigieron con una tipografía de etiqueta de 11 px, espaciado cero y una sola línea, manteniendo las seis opciones y sus áreas de toque. La comprobación adicional usó la compilación final de Cocina:

| Navegador | Tamaños de Cocina | Controles | Capturas | Resultado |
|---|---|---:|---:|---|
| Edge 157.0.4341.46 | 1440×1000, 390×844, 360×800 y 320×800 | 20 | 28 | Aprobado, salida 0 |
| WebKit 26.5 | 1440×1000, 390×844, 360×800 y 320×800 | 20 | 28 | Aprobado, salida 0 |

Este pase adicional suma **40 controles aprobados y 56 capturas**, con cero excepciones Dart/JavaScript, cero escrituras de negocio e invariantes intactas. Incluye nuevas comprobaciones a 320 px y repite los recorridos de Cocina tras el ajuste; no son 40 funciones nuevas.

La revisión de Cocina y de Productos seleccionado confirmó nombres completos a 360 px y ausencia de palabras partidas a 320 px. A 320 px, Operación puede mostrarse con elipsis controlada; su nombre accesible y tooltip permanecen completos. La etapa Preparando y su contador pueden ocupar dos líneas sin cortar la palabra. Administración no cambió después de su matriz aprobada.

Evidencias definitivas de Cocina:

- Edge: `backend/reports/staff-visual-refresh/2026-11-15T00-12-08-879Z/report.json`.
- WebKit: `backend/reports/staff-visual-refresh/2026-11-15T00-12-08-880Z/report.json`.
- Inspección de selección: `chromium-kitchen-320-nav-Productos.png` y `chromium-kitchen-360-nav-Productos.png`, dentro de la carpeta de Edge.

## Verificaciones de código y compilación

- Suite completa final de `app/test`: **195 pruebas aprobadas**, incluidas las dos regresiones de ADM-06, en 34 segundos.
- Análisis de los ocho archivos de la intervención: **sin incidencias**, en 18.3 segundos. Verificación de formato de los tres archivos finales sin cambios.
- Compilación release tras la corrección funcional: **aprobada**, Cocina en 48.9 segundos y Administración en 48.2 segundos. Tras el último ajuste del menú móvil, Cocina volvió a compilar correctamente en 49.0 segundos; sus ocho pruebas pasaron y el análisis del archivo terminó sin incidencias en 14.6 segundos.
- `deploy/check_web_build.py` con `--base / --mode rest --portal kitchen` y con `--portal administration`: **ambos aprobados después de la corrección**.
- Control de alcance: las fuentes de Alumnos y los 47 archivos del compilado raíz `build/web` coinciden con la línea base inicial. La referencia de respaldo conserva `006ef99e461d1ced33116ef338bcf3e9d7b2ec4d`.

## Entorno y reproducción

Servidor local: puerto 18080, accesos `http://administracion.localhost:18080/` y `http://cocina.localhost:18080/`. Navegadores utilizados: Microsoft Edge 157.0.4341.46 mediante el motor Chromium de Playwright y WebKit 26.5. Los contextos son nuevos y no usan el perfil personal del navegador.

Tamaños de la matriz completa: 1440×1000, 390×844 y 360×800. Cocina también se comprobó a 320×800 en el pase final. Ambos temas se capturan en cada portal y tamaño. En WebKit para Windows se recarga al cambiar el viewport; en Edge se mantiene la navegación al cambiar de tamaño para cubrir ADM-06.

Con el servidor local disponible y los builds de Cocina/Administración actualizados, ejecutar desde la raíz del repositorio:

```powershell
$env:ALLOW_LOCAL_STAFF_VISUAL_CHECK = 'YES'
$env:SNACKUP_PLAYWRIGHT = 'C:/Users/video/.cache/codex-runtimes/codex-primary-runtime/dependencies/node/node_modules/playwright'
$env:PLAYWRIGHT_BROWSERS_PATH = 'C:/Users/video/Documents/JC/SnackUP-Integracion-Local/runtime/playwright'
$env:STAFF_CHROMIUM_CHANNEL = 'msedge'
$env:STAFF_VISUAL_ENGINES = 'chromium,webkit'
$env:STAFF_VISUAL_PORTALS = 'administration,kitchen'
$env:STAFF_VISUAL_WIDTHS = '1440,390,360'
& 'C:/Users/video/.cache/codex-runtimes/codex-primary-runtime/dependencies/node/bin/node.exe' tools/check_staff_visual_refresh.cjs
```

Las rutas de Node, Playwright y navegadores son las de esta laptop; en otro equipo deben apuntar a su instalación. El script requiere navegadores ya instalados. Si el servidor está detenido, el procedimiento existente es `tools/start_integrated_local.ps1`; no es necesario generar semillas para este checker.

De manera predeterminada se recorren ambos motores, portales y los tres tamaños. Para un diagnóstico focal se pueden definir `STAFF_VISUAL_ENGINES`, `STAFF_VISUAL_PORTALS` y `STAFF_VISUAL_WIDTHS`, con listas separadas por comas. El pase adicional de Cocina utiliza `STAFF_VISUAL_PORTALS='kitchen'` y `STAFF_VISUAL_WIDTHS='1440,390,360,320'`; se ejecuta el mismo comando Node. El informe JSON registra explícitamente el alcance elegido; un pase focal no sustituye una matriz completa de ambos portales.

`tools/check_staff_visual_refresh.cjs` guarda resultados y capturas en una carpeta con fecha bajo `backend/reports/staff-visual-refresh/`, excluida de Git. Si no existe `baseline.json`, antes de abrir el navegador verifica que las fuentes de Alumnos estén limpias y captura la rama, referencia de respaldo, árboles Git y huellas SHA-256 del compilado de Alumnos existente. No compila ni modifica esa aplicación. Si ya existe la línea base, la conserva y la verifica antes y después de las pruebas.

## Límites

Este informe acredita el rediseño y los recorridos indicados, no una certificación de toda SnackUP ni una nueva medición de capacidad para mil alumnos. Las resoluciones móviles se probaron en navegadores de escritorio; no se repitió una prueba física de Android/iPhone en esta intervención. No se probó Safari real en un dispositivo Apple. No se cambió ni se navegó la aplicación de Alumnos, y no se publicó ni modificó la rama de respaldo.
