# Revisión y corrección de dependencias — 7 de diciembre de 2026

Se consultaron los detalles de los 68 registros OSV devueltos para las versiones exactas bloqueadas. Son **49 avisos diferentes**: 19 filas PYSEC duplican avisos GHSA de Pillow. Ninguno está retirado (`withdrawn`) y los rangos publicados incluyen las versiones del lock anterior. Son cuatro paquetes PyPI; no se identificaron avisos Pub en la consulta. Esto no equivale a ausencia de vulnerabilidades desconocidas ni cubre SDK, sistema operativo o contenedores.

## Prioridad y exposición observada

| Paquete anterior | Corrección aplicada | Aplicabilidad en SnackUP |
|---|---|---|
| Pillow 12.3.0 | 13.0.0 | Prioridad alta. La app recibe imágenes no confiables y ejecuta `Image.open`, `load` y, en V3, `ImageOps.exif_transpose`. El aviso de EXIF PNG puede llegar al flujo V3; los límites de archivo/píxeles no impiden por sí solos consumo de CPU en metadatos. |
| dnspython 2.9.0 | 2.9.2 | El aviso afecta al parser textual de registros WKS. No se encontró entrada de ficheros de zona DNS en la app; la validación explícita de correo usa `check_deliverability=False`. Se corrige la dependencia sin presentar una explotación de ese parser como demostrada en SnackUP. |
| opentelemetry-api 1.45.1 | 1.45.2 | FastAPI/Starlette incluyen integración con telemetría. El aviso requiere un carrier que conserve saltos de línea dentro de `traceparent`; no se encontró un extractor sobre metadatos JSON en SnackUP. Se aplica el parche sin afirmar que todas las cabeceras HTTP disparen el problema. |
| pyasn1 0.6.4 | 0.6.5 | Cuatro avisos de consumo cuadrático en decodificación ASN.1. No hay parser ASN.1 de entrada expuesto directamente por la app; aparece como dependencia de bibliotecas de autenticación. Se actualiza sin afirmar exposición remota demostrada. |

Los avisos críticos de Pillow no representan automáticamente ejecución de código en SnackUP. Varios exigen guardar TIFF, procesar FPX, usar Ghostscript o buscar fotogramas; esos recorridos no se observaron en los uploads. El desbordamiento JPEG por `draft()` tampoco se reprodujo: el flujo actual llama `load()` antes de reducir la imagen. Se evita usar estas diferencias como razón para conservar una versión vulnerable.

Además del parche de Pillow, ambas rutas de medios restringen los decoders de `Image.open` a JPEG, PNG y WebP. Antes se comprobaba el formato después de abrirlo; una cabecera MIME falsa podía llegar al parser de un formato que posteriormente sería rechazado. La comprobación de autorización, tamaño, dimensiones y recodificación permanece activa.

Fuentes primarias: [notas de Pillow 13.0.0](https://pillow.readthedocs.io/en/stable/releasenotes/13.0.0.html), [aviso EXIF PNG](https://github.com/python-pillow/Pillow/security/advisories/GHSA-g4qv-2jxx-769h), [condiciones del desbordamiento JPEG](https://github.com/python-pillow/Pillow/security/advisories/GHSA-8g5g-8vmr-9782), [aviso dnspython](https://github.com/rthalley/dnspython/security/advisories/GHSA-vvf4-9x63-8xvv), [aviso OpenTelemetry](https://github.com/open-telemetry/opentelemetry-python/security/advisories/GHSA-mf5v-w3w3-f6cg), [aviso pyasn1](https://github.com/pyasn1/pyasn1/security/advisories/GHSA-2qm8-x737-gmw5).

## Compatibilidad y validación

Pillow 13 requiere Python 3.11 o posterior; el entorno usa 3.12. Se verificaron en PyPI las cuatro versiones, su disponibilidad sin retirada y los requisitos. Pillow ofrece ruedas para Windows CPython 3.12 y Linux; los otros tres paquetes ofrecen ruedas Python universales. Las restricciones de dependencias inversas existentes permiten los parches. Solo fue necesario ampliar la restricción directa de Pillow de `<13` a `>=13,<14`.

Se creó un entorno Python nuevo y privado, instalado desde el lock corregido completo. `pip check` no encontró incompatibilidades. No se alteró el entorno que servía la instalación principal ni los lockfiles Flutter/Firebase.

La selección de medios aprobó **7 pruebas**, con 18 casos ajenos deseleccionados: rechazo de GIF disfrazado antes de ejecutar su parser en V3 y legacy; admisión de JPEG/PNG/WebP; orientación EXIF correcta; metadatos privados eliminados; recodificación válida. Duración: 8.75 s. La advertencia de deprecación Starlette/httpx permanece. La suite completa PostgreSQL se delegó al agente de regresión y sus resultados deben consultarse por separado.

La nueva consulta OSV de **209 versiones bloqueadas terminó completa con cero avisos**. Es evidencia de esa consulta y fecha, no una certificación de invulnerabilidad ni prueba de que el entorno principal ya haya cambiado de Python.

Evidencias: [triaje estructurado](dependencias-triaje.json), [metadatos de las versiones corregidas](dependencias-candidatas-pypi.json), [resolución previa sin instalación](resolucion-parches-dry-run.json), [instalación del nuevo entorno](instalacion-lock-resumen.json) y [OSV posterior](dependencias-osv-corregidas.json). El resumen de instalación conserva versiones, requisitos y hashes de descarga; omite las descripciones extensas de los paquetes y sus ejemplos de credenciales. Incluye la huella del reporte original de pip, conservado localmente.
