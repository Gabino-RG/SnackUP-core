# SnackUP: instalación local integrada

Guía vigente desde el **7 de diciembre de 2026** para la rama de trabajo local `codex/integracion-local-completa`. Alumnos, Cocina y Administración usan una misma API y la misma base PostgreSQL, con accesos y sesiones separados. La rama de respaldo se conserva sin cambios.

## Inicio y parada habituales

Desde la raíz de esta copia del repositorio:

1. Abrir **`INICIAR_SNACKUP.cmd`** para iniciar los servicios y comprobar su disponibilidad.
2. Abrir el portal correspondiente de la tabla siguiente.
3. Al terminar, usar **`DETENER_SNACKUP.cmd`**. Detiene únicamente los procesos identificados de esta instalación: API, buzón local y PostgreSQL. Conserva sus datos.

| Componente | Dirección o puerto local |
|---|---|
| Alumnos | `http://localhost:18080/` |
| Cocina | `http://cocina.localhost:18080/` |
| Administración | `http://administracion.localhost:18080/` |
| Buzón de correo de prueba | `http://localhost:8025/` |
| SMTP de captura local | `127.0.0.1:1025` |
| PostgreSQL integrado | `127.0.0.1:55432`, base `snackup_integration` |

Las tres webs comparten el puerto 18080; el hostname selecciona su compilación y su audiencia. Usar las direcciones exactas, sin sustituirlas por una IP de red. La ruta antigua `/paneles/` no es un acceso vigente. Cada portal comprueba el rol en el backend; cambiar la dirección no concede permisos.

El inicio habitual no ejecuta semillas, no crea cuentas ni restablece contraseñas, productos o existencias. Tampoco descarga dependencias ni fabrica una base vacía si falta la instalación existente. Si un puerto pertenece a un proceso ajeno, se detiene el procedimiento con una explicación y se conserva ese proceso.

Los accesos antiguos `tools/iniciar_backend.ps1` y `tools/abrir_alumnos.ps1` llaman ahora al mismo inicio integrado. No levantan otro frontend en 8000 ni otra API en 8001. `-SinCompilar` se conserva por compatibilidad; la compilación siempre es explícita. `-DemoLocal`, `-ApiUrl` y `-Puerto` ya no seleccionan aquel perfil separado.

## Compilar una versión coherente de los tres portales

Después de cambiar código o dependencias:

1. Detener SnackUP con `DETENER_SNACKUP.cmd`.
2. Abrir **`COMPILAR_SNACKUP.cmd`** y esperar a que terminen los tres builds.
3. Iniciar nuevamente con `INICIAR_SNACKUP.cmd`.

El compilador comprueba las dependencias, genera los tres portales en una carpeta de preparación y registra un manifiesto con las huellas de fuentes, el lote y la versión de Flutter. Solo publica los builds después de validar el conjunto. Las compilaciones anteriores se conservan en `build/local-integrated/<lote>/previous/`; un fallo no debe sustituir una versión completa por una mezcla de portales.

El arranque rechaza builds ausentes, obsoletos o que no corresponden al conjunto verificado. La comprobación de archivos HTML por sí sola no acredita que la pantalla esté actualizada. Tampoco se reemplazan compilaciones mientras la API integrada las está sirviendo.

| Portal | Fuentes / entrada | Compilación servida |
|---|---|---|
| Alumnos | raíz, `lib/main.dart` | `build/web/` |
| Cocina | `app/`, `lib/main_portal_api.dart`, audiencia `cocina` | `app/build/kitchen/web/` |
| Administración | `app/`, `lib/main_portal_api.dart`, audiencia `administracion` | `app/build/administration/web/` |

Las tres compilaciones usan base `/`. Alumnos utiliza `/api/v1`; los paneles utilizan `/api/legacy/v1/`. No es necesario configurar Firebase para estos recorridos REST.

Requisitos de compilación: Flutter compatible con los `pubspec.yaml` de ambos proyectos y sus paquetes instalados con los lockfiles. Si faltan dependencias, ejecutar `flutter pub get --enforce-lockfile` en la raíz y en `app/`. La compilación integrada usa `--no-pub` y no modifica la base de datos.

## Entorno privado y conservación de datos

La instalación de esta laptop está en:

`C:/Users/video/Documents/JC/SnackUP-Integracion-Local/`

| Archivo o carpeta exterior al repositorio | Uso |
|---|---|
| `config.json` | Base, clave de sesiones, medios y rutas explícitas de la instalación |
| `postgres-data/` | Cluster PostgreSQL existente; no regenerarlo |
| `media/` | Imágenes y otros medios subidos |
| `runtime/pgsql/bin/` | Ejecutables PostgreSQL de esta instalación |
| `runtime/backend-security-20261207/Scripts/python.exe` | Entorno Python vigente con el lock corregido del 7 de diciembre; seleccionado en `python_path` |
| `runtime/mailpit-1.34.1/mailpit.exe` | Buzón portable de desarrollo |
| `services.json` | Configuración privada de SMTP y push |
| `mailbox/mailpit.db` | Mensajes capturados, persistidos entre reinicios |
| `logs/` y registros de propiedad | Diagnóstico y control de los procesos propios |

`config.json` utiliza `database_url`, `secret_key`, `media_dir`, `python_path`, `mailpit_path` y `services_file`. Puede indicar las rutas de los builds mediante `students_web`, `kitchen_web` y `administration_web`; deben coincidir con esta copia para la compilación integrada. Las rutas privadas deben ser absolutas. No imprimir ni compartir el JSON, las claves, los tokens, los mensajes de recuperación o los respaldos de datos.

**El integrado ignora `backend/.env` y las variables `SNACKUP_*` heredadas.** Cambiar ese `.env` no configura la instancia del puerto 18080. La instalación anterior de Docker/8000/8001 es un entorno diferente: no se mezclan automáticamente sus cuentas, contraseñas, padrón, medios ni base de datos.

Los scripts no requieren Docker para el integrado existente. Si Windows bloquea un ejecutable, el procedimiento se detiene; no cambia políticas de Windows ni sustituye los datos por una base nueva. El antecedente de Device Guard del 13 de noviembre permanece documentado como resultado histórico, no como diagnóstico automático de cada nuevo arranque.

Para una ubicación privada diferente, usar el mismo `ConfigPath` en todos los comandos:

```powershell
./tools/start_integrated_local.ps1 -ConfigPath 'C:/ruta/privada/config.json'
./tools/stop_integrated_local.ps1 -ConfigPath 'C:/ruta/privada/config.json' -StopPostgres
```

También puede indicarse `-PythonPath` explícitamente. El valor normal de esta instalación queda guardado en `python_path`, evitando depender del entorno Python de otra copia del repositorio.

La actualización de seguridad del 7 de diciembre conserva el entorno anterior `runtime/backend-venv/` y una copia privada de la configuración. Solo se cambió `python_path` después de verificar el nuevo entorno; base, claves, SMTP y VAPID permanecieron iguales. No volver al entorno anterior para operación habitual: contiene las versiones de dependencias que se corrigieron.

## Registro y recuperación con correo local

El correo del entorno de desarrollo se captura en Mailpit. **No se envía a Internet ni al buzón universitario.** El enlace que llega a Mailpit sí procede del backend real y puede abrirse en esta laptop para completar la verificación o la recuperación.

La configuración explícita del modo local está en [tools/integration-services.local.example.json](tools/integration-services.local.example.json). Para una configuración privada existente, incorporar únicamente el bloque `smtp` necesario; **no sobrescribir el archivo completo ni sustituir el bloque `push` o sus claves**.

El modo `smtp.mode="local_capture"` admite únicamente captura en loopback sin credenciales de proveedor. El buzón administrado utiliza `127.0.0.1:1025`, con `starttls=false`. El lanzador autoriza ese modo exclusivamente en desarrollo. El modo de proveedor normal conserva TLS/STARTTLS obligatorio y la configuración de producción rechaza SMTP sin cifrar.

Mailpit se inicia oculto, enlazado a loopback, sin relay, reenvío ni webhook. Se retiran las variables `MP_*` heredadas al crear el proceso y se restauran después en el lanzador. La base de mensajes es persistente y `--max 0` desactiva la eliminación automática por cantidad; no se configura eliminación por antigüedad. El diagnóstico de configuración nunca equivale a una entrega comprobada.

El registro de Alumnos exige correo `@utsjr.edu.mx`, coincidencia activa de correo y matrícula en el padrón y confirmación del correo. El dominio por sí solo no prueba la identidad ni permite deducir una carrera. El acuse genérico de registro tampoco acredita que una cuenta haya sido creada. Véanse [REGISTRO_LOCAL.md](REGISTRO_LOCAL.md) y [REGISTRO_INSTITUCIONAL.md](REGISTRO_INSTITUCIONAL.md).

La recuperación debe abrir el origen del rol correspondiente: Alumnos en `localhost`, Cocina en `cocina.localhost` y Administración en `administracion.localhost`, todos con puerto 18080. No se recuperan contraseñas cambiando directamente filas de la base ni se omite la confirmación del correo.

Para el ensayo de registro y recuperación se usa **un clon temporal separado** y un registro QA exclusivo de ese clon. Las solicitudes de alta, lectura del correo, confirmación, recuperación e inicio de sesión se ejecutan desde las pantallas. No se cambian las contraseñas ni los registros de la base principal para preparar el ensayo. Las cuentas de una instalación distinta tampoco se trasladan sin revisar y autorizar una migración de datos.

## Notificaciones y sesiones existentes

Conservar el bloque `push`, la clave VAPID y sus archivos privados. Regenerarlos al configurar el correo puede invalidar las suscripciones existentes. Mailpit y SMTP no sustituyen al proveedor de notificaciones del navegador.

Los tres roles tienen cookies y almacenamiento separados por hostname. Dos cuentas que usan el mismo rol y hostname necesitan perfiles distintos del navegador para mantener sesiones independientes. El permiso push pertenece al origen concreto y su activación se solicita desde la interfaz.

La recepción visible de notificaciones, los enlaces de recuperación y las comprobaciones de permisos deben registrarse por separado. Un HTTP 200 de salud, una clave pública disponible o una aceptación del proveedor no demuestran por sí solos esos recorridos.

## Respaldo y parada segura

Antes de intervenciones que afecten a datos, conservar una copia de PostgreSQL, medios y configuración privada. `tools/verify_local_restore.py` crea un respaldo y comprueba una restauración aislada; no sustituye la base principal. Los archivos de copia y sus credenciales permanecen fuera de Git.

En la preparación del 7 de diciembre se verificó un respaldo de **30 tablas, 612 filas y 1 imagen**. Esos números describen la instantánea comprobada, no un número fijo que deba tener la aplicación después de nuevas operaciones.

`DETENER_SNACKUP.cmd` llama a la parada con `-StopPostgres`: cierra la API propia, el buzón propio y el cluster identificado. `tools/stop_integrated_local.ps1` sin ese parámetro conserva PostgreSQL encendido. Los controles validan PID, fecha de creación, ejecutable, comando y configuración; no detienen un programa solo por ocupar un puerto.

La terminación de los procesos de Windows no constituye drenado de solicitudes. Esperar a que terminen las operaciones de la interfaz antes de apagar. Se conservan PostgreSQL, medios, mensajes y compilaciones. No usar semillas ni borrar carpetas para solucionar un fallo de arranque.

## Validación y límites

La intervención terminó con **212 pruebas automatizadas aprobadas**. Los cuatro casos inicialmente omitidos se ejecutaron después con PostgreSQL real y aprobaron. Además se verificaron desde las pantallas el registro del alumno, la solicitud y aprobación de Cocina y la recuperación de contraseña de los tres portales, usando un clon temporal y SMTP de captura local. El [informe de resultados y capturas](docs/qa-instalacion-registro-2026-12-07.md) distingue esos recorridos, sus límites y la comprobación de conservación de datos.

La instancia integrada es de desarrollo local: HTTP en loopback, un proceso API y PostgreSQL. No acredita capacidad de 1,000 alumnos, alta disponibilidad ni acceso seguro desde teléfonos por LAN. El resultado anterior de 2 CPU/2 GiB se mantiene separado.

Para operación institucional siguen haciendo falta padrón autorizado, remitente SMTP real y entorno definitivo. El desarrollo local puede continuar con la captura de correo y los ensayos aislados, conservando las reglas de identidad y los datos existentes.

## Evidencia histórica conservada

Estos informes describen sus respectivas revisiones; sus instrucciones de arranque antiguas no sustituyen esta guía:

- [Integración funcional, Android y QR, 6 de noviembre](docs/qa-integracion-2026-11-06.md).
- [Correo y recuperación en un ensayo anterior](docs/qa-correo-2026-11-06.json).
- [Pruebas de salida, 6 de noviembre](docs/qa-salida-integrada-2026-11-06.md) y [continuación del 10 de noviembre](docs/qa-salida-integrada-2026-11-10.md).
- [WSS y Linux, 13 de noviembre](docs/qa-salida-integrada-2026-11-13.md).
- [Separación de portales](docs/ACCESOS_SEPARADOS.md).
- [Rediseño de Cocina y Administración](docs/qa-redisenio-paneles-2026-11-14.md).
- [Ensayo limitado a 2 CPU y 2 GiB](docs/qa-pesimista-2cpu-2gib-2026-11-13.md).

El inventario inicial de botones y algunos documentos antiguos conservan estados pendientes que se resolvieron en ensayos posteriores. Consultar la evidencia fechada de cada recorrido; no convertir automáticamente esos pendientes históricos en funciones inexistentes o pruebas aprobadas.
