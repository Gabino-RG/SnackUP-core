# Monitoreo externo opcional de SnackUP

El monitor comprueba desde otra computadora si responden la API y los tres portales. Usa Python 3.12 con la biblioteca estándar. Se ejecuta en primer plano durante el período indicado, escribe eventos JSON en la salida estándar y termina. No instala servicios, envía alertas a terceros ni requiere cuentas de SnackUP.

## Ejecución

Ejecuta el comando desde la raíz del repositorio. Sustituye los tres dominios de ejemplo por los nombres reales y usa un archivo diferente por ejecución. El equipo que mide debe permanecer encendido y conectado.

```sh
python backend/deploy/monitor.py --students https://snackup.example.edu --kitchen https://cocina.example.edu --administration https://administracion.example.edu --duration 24h --interval 60s --timeout 5s --slow-ms 1500 > monitor-24h.jsonl
```

Para probar el despliegue unificado en la misma computadora, con el puerto publicado como 18080, puedes usar una ejecución breve.

```sh
python backend/deploy/monitor.py --students http://localhost:18080 --kitchen http://cocina.localhost:18080 --administration http://administracion.localhost:18080 --duration 30s --interval 5s
```

Proporciona tres nombres de host diferentes. Sin esquema se usa HTTPS, con comprobación del certificado y del nombre del servidor. HTTP solo funciona con direcciones de bucle local, `localhost` o subdominios de `.localhost`. Estos últimos se conectan a `127.0.0.1` conservando la cabecera `Host`. El monitor rechaza credenciales, rutas distintas de la raíz, parámetros y fragmentos. No sigue redirecciones ni usa proxies del entorno.

## Qué mide

Cada ronda realiza cuatro consultas GET consecutivas, sin cookies ni autenticación.

| Destino | Solicitud | Respuesta esperada |
| --- | --- | --- |
| `readiness` | `/health/ready` en Alumnos | HTTP 200 y JSON con `status` igual a `ready`. El backend comprueba SQL y Redis cuando está configurado. |
| `students`, `kitchen`, `administration` | `/` de cada portal | HTTP 200 y HTML con una única base `/` y el script `flutter_bootstrap.js`. |

Se mide desde la conexión hasta la comprobación del contenido, con un límite de 64 KiB por respuesta. Las pruebas cubren disponibilidad y tiempos de respuesta de los puntos de entrada. Para acreditar aislamiento de roles, carga, apertura completa en el navegador o entrega de pedidos se necesitan las pruebas funcionales correspondientes.

| Parámetro | Uso |
| --- | --- |
| `--duration` | Duración obligatoria. Admite segundos, minutos u horas, por ejemplo `120`, `10m` o `24h`. |
| `--interval` | Tiempo entre comienzos de ronda. Por defecto 60 segundos. Las rondas nunca se superponen. |
| `--timeout` | Tiempo de espera por operación de red, por defecto 5 segundos. No limita la resolución DNS ni el tiempo total de la ronda. |
| `--slow-ms` | Una respuesta válida de duración igual o superior al umbral genera una alerta de demora. Por defecto 1500 ms. |

El monitor termina la ronda en curso antes de salir. El tiempo real puede superar el solicitado. Evita intervalos breves durante observaciones largas. Si usas la redirección del primer ejemplo, consulta los eventos desde otra terminal con `Get-Content -Path monitor-24h.jsonl -Wait` en PowerShell o `tail -f monitor-24h.jsonl` en Linux.

## Eventos y decisión

Cada línea contiene un objeto JSON con fecha UTC. `start` registra la configuración temporal. `alert` identifica el destino y la causa de la incidencia. Las causas posibles son `http`, `connection`, `tls`, `timeout`, `body_size`, `content` y `slow`. Una misma causa continua genera una sola alerta por destino. Un cambio de causa genera otra. `recovery` indica que una comprobación posterior de ese destino respondió correctamente dentro del umbral. Los eventos excluyen URLs, cabeceras, cuerpos y mensajes de excepción.

Lee la última línea y el código de salida. En PowerShell, usa `$LASTEXITCODE` justo después del comando. En una terminal POSIX, usa `echo $?`.

| Código | Interpretación |
| ---: | --- |
| 0 | Terminó el período sin alertas. |
| 1 | Terminó con al menos una incidencia, aunque se haya recuperado. |
| 2 | Error de configuración o ejecución. Los argumentos inválidos se rechazan antes del inicio. |
| 130 | Interrupción con Ctrl+C procesada por Python. |
| 143 | Terminación por SIGTERM procesada por Python. |

El evento `summary` incluye `elapsedSeconds` medidos con reloj monotónico, `requestedSeconds`, `rounds` completas, `completed` y `exitCode`. Por destino indica muestras, fallos, demoras, alertas, recuperaciones, causa aún activa y latencias media y máxima en milisegundos. Las latencias incluyen intentos fallidos. Una interrupción puede dejar una ronda parcial. Si falta el resumen o `completed` es falso, la observación quedó incompleta. Una terminación forzada o una pérdida eléctrica pueden impedir escribir el resumen.
