# Registro institucional UTSJR

Guía actualizada el **7 de diciembre de 2026**. El desarrollo local de Alumnos, Cocina, Administración y backend se coordina en la instalación descrita en [INTEGRACION_LOCAL.md](INTEGRACION_LOCAL.md).

## Reglas que se mantienen

El dominio confirmado por el equipo es `utsjr.edu.mx`. El frontend de Alumnos lo valida en `lib/student/email_policy.dart` y el backend vuelve a validar la identidad. El dominio, los subdominios parecidos o el texto del correo no permiten inferir por sí solos que una persona es alumno ni cuál es su carrera.

El registro exige:

1. Correo y matrícula con coincidencia activa en `academic_records`.
2. Carrera y grupo procedentes del padrón autorizado.
3. Confirmación del correo antes del acceso correspondiente.

El acuse genérico evita revelar si una cuenta existe. No significa que el alta haya concluido ni concede una sesión. El formulario explica los requisitos y mantiene la aceptación de sus documentos. No se crean autorizaciones académicas desde el frontend ni se omite el padrón para las pruebas.

## Entorno local vigente

Los tres portales se sirven en el puerto 18080 con hosts independientes:

- Alumnos: `http://localhost:18080/`.
- Cocina: `http://cocina.localhost:18080/`.
- Administración: `http://administracion.localhost:18080/`.

La API integrada toma su configuración del `config.json` externo y su `services_file`. **Ignora `backend/.env` y variables `SNACKUP_*` heredadas.** El dominio de Alumnos de este lanzador es `utsjr.edu.mx`.

En desarrollo, Mailpit captura los mensajes en `http://localhost:8025/` mediante SMTP en `127.0.0.1:1025`. Es correo generado realmente por la aplicación, recibido en un buzón de la laptop; no llega al buzón universitario ni se transmite a Internet. Su configuración no acredita entrega institucional.

La comprobación actual de registro y recuperación se realiza en un clon temporal de la base con un registro QA exclusivo de ese clon. La base principal, sus cuentas, contraseñas, padrón y sesiones no se alteran para preparar el ensayo. La guía de pasos está en [REGISTRO_LOCAL.md](REGISTRO_LOCAL.md); los resultados se documentan por separado después de observarlos.

## Antecedentes de la instalación separada

La preparación anterior de registro utilizaba un backend configurado con `.env` y un frontend/proxy en 8000/8001. Allí se documentaron dos identidades ficticias desactivadas y un alumno añadido con datos autorizados por el usuario. Ese historial describe aquella base y aquella configuración.

La instalación integrada conserva su propio cluster PostgreSQL en el puerto 55432. **No existe un traslado automático de cuentas o datos entre ambos entornos**, ni debe asumirse que una operación de la base anterior ocurrió también en la integrada. Las cuentas antiguas de Firebase tampoco se importan automáticamente. Cualquier migración posterior requiere inventario, respaldo y correspondencia explícita de los registros.

Los wrappers `tools/iniciar_backend.ps1` y `tools/abrir_alumnos.ps1` ya llaman al arranque integrado; no deben usarse como instrucción para reactivar el perfil antiguo.

## Integración institucional pendiente

Para operar con personas reales se necesita:

- Padrón autorizado completo y vigente. Las columnas y el importador se describen en `backend/API_ALUMNOS.md`; revisar primero con `import-roster --dry-run` en el entorno expresamente identificado. No inventar matrículas, carreras o grupos.
- Proveedor y remitente SMTP autorizados. En la configuración integrada se utiliza `services_file`, con modo `provider`, TLS/STARTTLS y credenciales en archivos privados exteriores al repositorio. Mantener el bloque push existente.
- Prueba de recepción en un buzón institucional autorizado y confirmación desde la interfaz, seguida de acceso y recuperación.

El padrón oficial y la entrega al correo universitario no quedan comprobados por usar Mailpit. Mientras llegan esos recursos se puede desarrollar y verificar el flujo completo de software local sin cambiar sus reglas de identidad.

## Compilación y acceso

Usar `COMPILAR_SNACKUP.cmd` con los servicios detenidos para producir el conjunto de los tres portales y sus manifiestos. Después usar `INICIAR_SNACKUP.cmd`. El arranque rechaza compilaciones obsoletas; no compilar Alumnos por separado y asumir que Cocina y Administración corresponden a la misma revisión.

No guardar datos personales, contraseñas, tokens de correo ni claves de proveedor en estas guías o en Git.
