# Respaldo de SnackUP y ensayo de recuperación

Ejecutar desde la carpeta `backend/` del servidor Linux, con el proyecto Compose de
producción activo. La cuenta del servicio necesita acceso a Docker y a la
configuración del despliegue. Usar una cuenta de confianza distinta de root,
porque `initdb` rechaza la ejecución como root. Reservar espacio para el respaldo,
una segunda base descomprimida y las imágenes restauradas en el área temporal.

## Primer ensayo manual

1. Coordinar una ventana sin escrituras, incluidas las altas y bajas de imágenes.
   El script mantiene los servicios activos. La base y los archivos se copian
   sucesivamente, sin una instantánea conjunta del sistema de archivos.
2. Preparar una carpeta privada fuera del repositorio en un disco con espacio
   suficiente. Usar Python 3.11 o posterior, Docker Compose, las herramientas
   GNU indicadas en [despliegue](../DESPLIEGUE_CONTENEDOR_UNICO.md), `flock` y
   los binarios locales **de servidor y cliente** de PostgreSQL 17.
   Basta tener los binarios, el script crea su propio clúster temporal.
3. Ajustar las rutas y ejecutar con la misma cuenta que hará el respaldo diario.

```sh
sh deploy/backup.sh --unified --verify /usr/lib/postgresql/17/bin /var/backups/snackup
```

Para Compose con servicios separados, omitir `--unified`. El comando sin
`--verify` sigue disponible para generar archivos con la validación básica.

El modo verificado calcula SHA-256 y restaura el dump en una sola transacción
dentro de un PostgreSQL efímero limitado a `127.0.0.1`, con contraseña aleatoria.
Comprueba la presencia de la revisión de Alembic y cuenta tablas, usuarios,
locales, productos, pedidos y líneas. Extrae los archivos WebP de SnackUP
en una carpeta privada, coteja su contenido con el archivo comprimido y exige
que cada imagen activa en `media_files` esté presente con su tamaño registrado.
`extraFiles` indica archivos adicionales que conviene investigar. Se excluyen
las referencias dadas de baja. El resultado incluye el tiempo del ensayo.

Solo se publica una carpeta nueva después de completar todas las comprobaciones
solicitadas. Ante un error, el comando devuelve un estado distinto de cero y
conserva las copias anteriores. Revisar espacio, disponibilidad de los
contenedores, permisos y compatibilidad de versiones. Repetir dentro de
la ventana acordada y confirmar la existencia de una copia válida.

## Automatización optativa con systemd

Las unidades de ejemplo usan la cuenta `snackup-backup`, el directorio
`/opt/snackup/backend` y las 03:00 de Ciudad de México. Adaptar el usuario,
las rutas y la ventana a la instalación. El temporizador no detiene las
escrituras y omite ejecuciones perdidas al reiniciar para evitar un respaldo
fuera de horario. Configurar una alerta de fallo y otra de antigüedad de la
última copia válida según la pérdida máxima de datos que acepte TI.

Después del ensayo manual, TI puede instalar y activar las unidades en Linux.

```sh
sudo install -m 0644 deploy/snackup-backup.service deploy/snackup-backup.timer /etc/systemd/system/
sudo systemctl daemon-reload
sudo systemctl enable --now snackup-backup.timer
systemctl list-timers snackup-backup.timer
journalctl -u snackup-backup.service -n 30
```

Controlar el crecimiento de las copias. El servicio no borra respaldos antiguos
ni envía archivos fuera del host. Acordar retención, cifrado, destino externo,
responsable y recuperación de claves. Custodiar por separado la configuración de
producción, las credenciales SMTP, la clave de sesiones y VAPID.

## Repetir el ensayo con una copia externa

Usar únicamente un respaldo de origen confiable. Verificar la procedencia del
paquete antes de descifrarlo. Las sumas incluidas detectan corrupción accidental.
En otro equipo, desde `backend/`, apuntar a la carpeta que contiene
`database.dump`, `media.tar.gz` y `SHA256SUMS`.

```sh
python3 -I deploy/verify_backup.py --pg-bin /usr/lib/postgresql/17/bin /ruta/privada/al/paquete
```

El ensayo elimina el clúster y los archivos recuperados al terminar. Para
recuperar el servicio, seguir el [procedimiento de reversión](../API_V3_FASTAPI.md#8-migración-y-actualización-de-una-instalación-existente)
en una base vacía y un volumen nuevo, con la versión de la aplicación del
respaldo. Mantener el origen intacto y sin escrituras hasta verificar el inicio
de sesión, los pedidos, los totales y las imágenes en los tres portales.
Reconciliar las operaciones posteriores al corte antes de cambiar el tráfico.
