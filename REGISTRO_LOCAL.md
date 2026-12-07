# Registro y recuperación en SnackUP local

Guía vigente desde el **7 de diciembre de 2026**. El punto de entrada es la instalación integrada descrita en [INTEGRACION_LOCAL.md](INTEGRACION_LOCAL.md), con PostgreSQL existente y correo capturado en Mailpit. Los procedimientos anteriores de Alumnos en 8000/8001 quedan como antecedentes y no son el arranque habitual.

## Abrir la instalación

1. Desde la raíz del repositorio, abrir `INICIAR_SNACKUP.cmd`.
2. Abrir Alumnos en `http://localhost:18080/`.
3. Abrir el buzón local en `http://localhost:8025/` cuando corresponda leer un mensaje de verificación o recuperación.

Mailpit captura mensajes emitidos por el backend real. No los entrega a Internet ni a la cuenta universitaria. No reenviar ni publicar sus enlaces: contienen tokens de confirmación o recuperación.

## Requisitos de una cuenta

El formulario de Alumnos acepta `@utsjr.edu.mx`. El backend exige además una coincidencia activa entre correo y matrícula en el padrón de la instalación y la confirmación del correo. La carrera y el grupo proceden de ese registro; no se deducen del dominio.

El mensaje genérico de solicitud recibida no confirma que se haya creado una cuenta. Si el correo o la matrícula no están autorizados, no debe aparecer una cuenta nueva ni iniciarse una sesión. No se inventan registros académicos ni se deshabilita su comprobación para que un ensayo pase.

Las credenciales y los datos personales de cuentas existentes no forman parte de esta guía. Las cuentas del antiguo entorno Docker no se transfieren automáticamente a la instalación integrada.

## Ensayo de registro sin cambiar la base principal

Para comprobar alta y recuperación se utiliza un **clon temporal identificado de la base** y un registro QA preparado exclusivamente en ese clon. Antes de empezar, verificar que la ejecución usa el clon y no la configuración principal. La preparación técnica y su respaldo se registran aparte; estas instrucciones no autorizan crear cuentas de prueba en la base principal.

Con el entorno de ensayo activo:

1. En Alumnos, pulsar **Crear cuenta de alumno**.
2. Introducir el correo y la matrícula del registro QA autorizado para ese clon y elegir la contraseña del ensayo.
3. Leer los documentos del formulario, marcar su aceptación y pulsar **Crear cuenta**.
4. Abrir Mailpit y localizar el mensaje de esa cuenta.
5. Abrir su enlace, completar **Confirmar correo** y volver al portal de Alumnos.
6. Iniciar sesión y comprobar que el perfil contiene la identidad, carrera y grupo esperados.
7. Comprobar por separado el rechazo de un enlace ya utilizado y la imposibilidad de registrar una identidad fuera del padrón.

El resultado debe distinguir solicitud recibida, mensaje capturado, correo confirmado y acceso correcto. Ninguno de esos pasos acredita por sí solo los demás.

## Recuperación de contraseña

Usar únicamente las cuentas autorizadas del clon para evitar cambiar contraseñas o revocar sesiones de la base principal.

1. Abrir el acceso del rol que se quiere probar: Alumnos, Cocina o Administración.
2. Pulsar **Olvidé mi contraseña**, escribir el correo correspondiente y solicitar el enlace.
3. Localizar el mensaje en Mailpit y abrir su enlace en la misma laptop.
4. Comprobar que conduce al portal correcto del rol.
5. Guardar una contraseña nueva desde la pantalla y volver a iniciar sesión con ella.
6. Verificar que la contraseña anterior y el segundo uso del mismo enlace son rechazados.
7. Registrar el comportamiento de las sesiones anteriores y de los enlaces inválidos o vencidos según el caso probado.

La contraseña cambia mediante el flujo de la aplicación. No se sustituyen hashes ni se marcan cuentas como verificadas por SQL para completar la prueba.

## Reinicio y conservación

`DETENER_SNACKUP.cmd` detiene los servicios propios y conserva la base, los medios y el buzón persistente. `INICIAR_SNACKUP.cmd` los vuelve a abrir sin semillas. Tras un cambio de fuentes, detener, ejecutar `COMPILAR_SNACKUP.cmd` e iniciar otra vez.

La configuración integrada utiliza el `config.json` privado y su `services_file`; **no utiliza `backend/.env`**. El archivo [tools/integration-services.local.example.json](tools/integration-services.local.example.json) ilustra SMTP de captura local. Al adaptar una configuración existente, conservar su bloque push y sus claves.

Esta guía describe el procedimiento vigente. La aprobación del ensayo actual debe quedar en su informe de evidencia; la existencia de los formularios o del buzón no se presenta como una prueba funcional aprobada.
