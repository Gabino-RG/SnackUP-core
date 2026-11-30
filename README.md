# SnackUP - Sprint 10

Aplicación móvil Flutter para pedidos de cafetería universitaria con estudiante y negocio, Firebase Auth/Firestore, catálogo, carrito y entrega por QR.

## Corte de entrega

| Dato | Registro |
|---|---|
| Versión preparada | 1.0.4+14 |
| Estado de liberación | APK 14, CI e instalación Android verificados; nube parcial y negocio/QR pendientes |
| Commit del código | d5d537403d6bb3d027da48f8b6763a03dc372d7b |
| Archivo APK | SnackUP-1.0.4+14.apk |
| Tamaño APK (bytes) | 82738380 |
| SHA256 APK | 876c38883dbbcb9cbf1985f85036d2709c38aa2a2d8e514c1786ffaecd7683fd |
| Firma | Académica Android Debug; firma v1 y v2 verificadas en CI |
| Ejecución CI | https://github.com/Gabino-RG/SnackUP-core/actions/runs/46343037399 |
| Pruebas del corte | CI 14 aprobada: 66 pruebas Flutter y 135 comprobaciones Firestore; análisis con 0 errores, 0 advertencias y 182 avisos informativos. Los logs locales conservados con sufijo 13 corresponden a ese corte anterior. |
| Dispositivo / recorrido | Samsung SM-S908E, Android 16/API 36, usuario 0: instalación Success y versionCode 14 comprobado; arranque frío 335 ms. Login/logout, catálogo, clima, promoción a detalle, favorito y carrito verificados; selector en español rechaza pasado y acepta futuro. Sin pedidos enviados. |
| Reglas y despliegue | Prueba remota de solo lectura: 8/9 controles; catálogo sin sesión respondió 200 frente al 403 esperado por las reglas locales. Nuevas reglas e índices pendientes de publicación y comprobación; acceso administrativo bloqueado por MFA. |

La evidencia física anterior corresponde a **1.0.2+12**, instalada en Samsung SM-S908E, Android 16 / API 36. Registro/login, lectura de catálogo, búsqueda, favoritos y carrito fueron observados allí; no se atribuyen automáticamente al APK nuevo.

## Documentación y antecedentes

- [Informe Sprint 10](docs/SnackUP_Documentacion_Sprint10.pdf) y [HTML](docs/Sprint10.html).
- [Fuente única JSON](docs/sprint10.json), [pruebas y cierre](docs/PRUEBAS_Y_CIERRE.txt) y [guía de entrega](docs/LEEME_ENTREGA.txt).
- [Índice de originales de Sprints 1 a 9](docs/ANEXOS_SPRINTS_1_9.json). Las copias PDF se entregan en `antecedentes/`, fuera de Git por tamaño. Planeaciones y resultados históricos conservan su alcance.
- Regenerar con `python tools/generate_sprint10_docs.py` y ReportLab instalado. Renderizar el PDF con Poppler y verificar las páginas antes de entregar. No modificar HTML/PDF a mano.

## Entorno y comandos

CI Android: Flutter 3.32.4 / Dart 3.8.x, Java 17, Android SDK 36 y NDK 27.0.12077973. El emulador Firestore usa Node 24, Java 21 y Firebase CLI 15.37.0.

```powershell
flutter pub get
flutter analyze --no-fatal-infos
flutter test --reporter expanded
firebase emulators:exec --only firestore --project demo-snackup-sprint9 "node tools/run_firestore_tests.mjs"
flutter build apk --release --build-name=1.0.4 --build-number=14
```

El runner de reglas rechaza un host que no sea el emulador local seleccionado. Los tests usan datos ficticios; no ejecutarlos contra la base real.

La salida Android es `build/app/outputs/flutter-apk/app-release.apk`. El workflow `.github/workflows/android-apk.yml` conserva el APK académico, firma y SHA256 como artefactos por 30 días. Debe adjuntarse el APK descargable a la asignación, además de instalar y probar ese mismo archivo. El build académico usa firma debug; no equivale a una firma propia de producción. Una actualización Android requiere firma compatible.

## Arquitectura y roles

La selección del curso es **Arquitectura modular en capas sobre Firebase BaaS**, documentada en la planeación original, páginas 36 y 39. Flutter se organiza por funcionalidades; los servicios separan clima, fotografías y transiciones de entrega. Varias pantallas aún consultan Firebase directamente: la separación por repositorios es progresiva y no se declara MVVM completo ni Provider como estado realmente utilizado.

El registro crea una cuenta de estudiante. El acceso de negocio depende del rol autorizado y de `businesses.ownerId`; elegir su pantalla no concede permisos. El equipo documentado es Francisco Arturo Munguía López (Scrum Master), Juan Carlos Jaimes Meneses (PO/QA), Sabina Pérez Olvera (frontend) y Miriam Edith García Miguel (backend). Identificador de curso DSM2SV-25 (según portada original).

## Inventario, reglas y compatibilidad

`OrderFulfillmentService` reserva stock al pasar de pendiente a preparación; cancelar libera esa reserva y completar la consume. La transacción y las reglas deben corresponder al mismo corte. Usar APK 1.0.3+13 o posterior en los dispositivos de negocio antes de operar con las reglas nuevas; 1.0.2+12 no envía la operación de reserva de inventario.

Prueba remota de solo lectura: 8/9 controles; catálogo sin sesión respondió 200 frente al 403 esperado por las reglas locales. Nuevas reglas e índices pendientes de publicación y comprobación; acceso administrativo bloqueado por MFA. Compilar o pasar emulador no publica reglas ni índices. Preparar acceso autorizado a los servicios para la evaluación y comprobar el flujo completo de ambos roles.

La configuración cliente corresponde a Firebase `snackup-8fe96` y paquete `com.example.snackup`. No incluir credenciales administrativas, contraseñas de cuentas, keystores ni archivos privados. Google Services cliente no sustituye Auth y Rules como autorización.

## Límites de la demostración

Open-Meteo usa coordenadas fijas del campus, timeout y caché sin enviar GPS o identidad personal. Los avisos del negocio funcionan dentro de la app activa mediante Firestore y sonido; no se acredita push con la app cerrada. Los métodos de pago son una selección del pedido, sin pasarela. El cifrado administrado de Firebase no equivale a cifrado propio de campos ni extremo a extremo. Las cuentas ficticias beta autorizadas no prueban identidad institucional.

## Integración y evaluación

Prohibido hacer push directo a `main` o `develop`; los cambios se revisan mediante PR con al menos una aprobación del equipo. Los commits de documentación y este generador no crean otro APK en el workflow.

Fecha asignada por confirmar: martes 1 o jueves 3 de diciembre de 2026. Asistencia presencial y puntual de todos los integrantes. Solo Scrum Master sube APK y documentación; los demás marcan entregada. Todos los integrantes deben asistir y demostrar la versión móvil, junto con cualquier interfaz complementaria necesaria.
