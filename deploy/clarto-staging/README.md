# CLARTO — staging (VPS OVH)

Panel interno **CLARTO Gestión Inmobiliaria** (Liberu, con la identidad de CLARTO) y **vista previa** de la web
con el catálogo `clarto.es/inmuebles`. Docker Compose sobre un único VPS, HTTPS automático (Let's Encrypt
con renovación) y despliegue reproducible desde esta rama (`staging/clarto` del fork de PWB).

| URL | Qué es | Acceso |
|---|---|---|
| https://panel.clarto.es | Panel del equipo (Filament) | inicio de sesión en **cualquier** URL; sin registro público |
| https://panel.clarto.es/buzon/ | Buzón de pruebas (Mailpit): todo el correo saliente de staging | basic auth de operación |
| https://panel.clarto.es/api/v1/catalogo/* | API de catálogo de solo lectura | clave de servidor `X-Catalogo-Clave` |
| https://inmuebles-previa.clarto.es | Vista previa de la web (rama `feat/catalogo-inmuebles`) | abierta, `noindex` + `robots.txt` Disallow |
| https://valoraciones.clarto.es/r/{codigo} | Enlace público del informe de valoración (página + PDF) | código aleatorio de 128 bits; solo `/r/*`, el resto 404; `noindex`, `no-referrer`, CSP; Apache registra `/r/[codigo-oculto]` y Caddy no tiene log de accesos |
| ~~inmuebles.clarto.es~~ | PropertyWebBuilder | **en pausa** (perfil `pwb`, `ENABLE_PWB=true`) |

```
Equipo ─► panel.clarto.es ─(API catálogo, clave)─► servidor de la web ─► /inmuebles · /inmuebles/{ficha}
             Liberu + SQLite (volumen)                 (Lovable en producción; web-preview aquí)
```

## Servicios

`caddy` (TLS y proxy) · `liberu-app` (Apache + PHP 8.5), `liberu-worker` (cola Redis), `liberu-scheduler` ·
`redis` · `mailpit` · `waha` (WhatsApp, solo red interna) · `web-preview` (TanStack Start en Node; solo si se ha subido la web) ·
`iopaint` (quitar marcas de agua; opcional, red interna sin salida, ver abajo) · `voz` (notas de voz del informe semanal; opcional, red interna sin salida, ver abajo).

Versiones fijadas: Liberu por SHA en `versions.env` (rama `staging/clarto` del fork `carlanval-ux/realstate`),
imágenes por etiqueta (`caddy:2.10.2`, `redis:7.4.5`, `axllent/mailpit:v1.27.10`, `php:8.5-apache-trixie`,
`node:22.18`, `oven/bun:1.4.2`), web por SHA de la rama (`src/web/.source-ref`).

## Despliegue

```bash
# Primera vez (Ubuntu limpio, usuario con sudo; Ploi ya instala Docker en «Docker Server»)
git clone -b staging/clarto https://github.com/carlanval-ux/property_web_builder.git /srv/clarto-staging/pwb
cd /srv/clarto-staging/pwb/deploy/clarto-staging
sudo scripts/install-host.sh "$USER"     # ufw 22/80/443, logs de Docker, actualizaciones
scripts/init-env.sh --liberu-host panel.clarto.es --pwb-host inmuebles.clarto.es   # .env y secrets/ (no se versionan)
scripts/deploy.sh                        # build + migraciones + semillas + identidad + arranque

# Actualizar (compila solo la imagen del panel; las imágenes que aún no existan se construyen al arrancar)
git pull && scripts/deploy.sh
scripts/deploy.sh voz                    # además recompila ese servicio (tras cambiar su Dockerfile)

# Web para la vista previa (desde un equipo con acceso al repositorio privado de la web)
scripts/upload-web.sh ../web feat/catalogo-inmuebles clarto-staging
ssh clarto-staging 'cd /srv/clarto-staging/pwb/deploy/clarto-staging && scripts/compose.sh build web-preview && scripts/compose.sh up -d web-preview'

# Operación
scripts/compose.sh ps | logs -f liberu-app | exec liberu-app php artisan about
```

Credenciales generadas: `secrets/credentials.txt` (modo 600, solo en el servidor). La clave del catálogo está en
`.env` (`CATALOGO_API_KEY`); en producción se configura como secreto de servidor en Lovable.

## Primer administrador del panel

No se reparte ninguna contraseña: el script crea (o reactiva) la cuenta con rol `super_admin` y muestra un
**enlace de un solo uso (60 min)** para que la persona elija su contraseña.

```bash
ssh clarto-staging
cd /srv/clarto-staging/pwb/deploy/clarto-staging
scripts/panel-admin.sh persona@clarto.es "Nombre Apellido"
# → abrir el LINK, elegir contraseña y entrar en https://panel.clarto.es/admin/login
```

«¿Olvidó su contraseña?» funciona, pero en staging el correo llega al buzón de pruebas (`/buzon/`).

## WhatsApp (WAHA)

Servicio `waha` (`devlikeapro/waha:gows-2026.10.1`, fijada por digest; WAHA Core, motor GOWS, sin navegador).
**Sin puertos publicados ni ruta en Caddy**: solo `liberu-app` lo alcanza por la red interna
(`http://waha:3000`, cabecera `X-Api-Key` = `WAHA_API_KEY`). WAHA avisa al panel por
`http://liberu-app/api/v1/whatsapp/webhook` con firma HMAC SHA-512 (`WAHA_WEBHOOK_HMAC_KEY`); el panel rechaza
lo que llegue sin firma válida o a través de Caddy. La sesión vinculada vive en el volumen `waha_sessions`
(sobrevive a reinicios; incluida en el backup del VPS, no en `scripts/backup.sh`: si se pierde, se vuelve a
escanear el QR). Panel: **Ajustes de la plataforma → WhatsApp** (solo administradores). Detalle:
`docs/clarto/whatsapp.md` en Liberu.

Primer despliegue con WhatsApp (Liberu con la rama `feat/whatsapp-waha` en `versions.env`):

```bash
cd /srv/clarto-staging/pwb/deploy/clarto-staging
git pull
scripts/init-env.sh                 # añade WAHA_API_KEY y WAHA_WEBHOOK_HMAC_KEY a .env (no toca lo existente)
sudo scripts/backup.sh
scripts/deploy.sh                   # migraciones (tablas clarto_whatsapp_*) + arranque de waha
scripts/compose.sh exec -T liberu-app php artisan clarto:whatsapp-prueba   # WAHA simulado; no guarda nada
scripts/compose.sh exec -T liberu-app sh -c 'curl -s -o /dev/null -w "%{http_code}\n" -H "X-Api-Key: $WAHA_API_KEY" http://waha:3000/api/sessions'   # 200
curl -s -o /dev/null -w "%{http_code}\n" -X POST https://panel.clarto.es/api/v1/whatsapp/webhook   # 403 (no entra desde fuera)
```

Después, un administrador vincula la línea: Ajustes de la plataforma → WhatsApp → «Vincular línea» y escanear el QR
desde el móvil de la línea (WhatsApp → Dispositivos vinculados).

## Quitar marcas de agua (IOPaint, opcional)

Servicio `iopaint` (`iopaint/Dockerfile`: IOPaint 1.6.0 + LaMa, torch CPU, modelo dentro de la imagen comprobado por
MD5). Solo en la red interna `marcas-agua` (`internal: true`, sin salida a internet): lo llama únicamente
`liberu-worker` por la cola `marcas-agua` (después de `default`, de una foto en una). Límites: 2 CPU con prioridad baja
(`cpu_shares: 256`) y 2,5 GB de memoria. El panel solo lo usa con colaboradores que lo autorizan por escrito; el
original se conserva en privado y el equipo aprueba cada foto (Liberu `docs/clarto/importacion-colaboradores.md`).

Medido en este VPS (22/11/2026, 4 vCPU Haswell, 7,7 GB): arranque 12 s; 1,2 GB en reposo, 1,6 GB de pico;
~5 s por foto de 1600×1200 con la máscara de la marca; 24 s en el peor caso (toda la foto). La imagen ocupa ~3,9 GB y
**construirla deja ~10 GB de caché de BuildKit**: liberarla después (`docker buildx du` → `docker buildx prune --filter id=…`
de las capas de `iopaint`) para no apretar el disco (el VPS estaba al 80 %).

Apagado por defecto. Para encenderlo:

```bash
echo 'IOPAINT_URL=http://iopaint:8080' >> .env   # activa el perfil «marcas-agua» (scripts/lib.sh) y la función del panel
scripts/deploy.sh                                # construye clarto/iopaint:1.6.0 y arranca el servicio
scripts/compose.sh exec -T liberu-worker sh -c 'curl -s -o /dev/null -w "%{http_code}\n" http://iopaint:8080/api/v1/server-config'   # 200
```

## Notas de voz del informe semanal (opcional)

Servicio `voz` (`voz/Dockerfile`: faster-whisper 1.2.1, modelo `small` int8 dentro de la imagen, ffmpeg). Solo en la red
interna `voz` (`internal: true`, sin salida a internet): lo llama únicamente `liberu-worker` cuando un socio manda una
nota de voz al agente del informe semanal (`POST /transcribir`, cabecera `X-Voz-Clave`). El audio no se guarda en
ningún sitio: va en la petición y se descarta al responder. Atiende de una en una, con 3 CPU a prioridad baja
(`cpu_shares: 256`) y 1,5 GB de memoria; el modelo vive en un proceso que se crea con la primera nota (~2 s) y se
cierra tras 5 min sin uso (en reposo, ~30 MB). Construirla deja caché de BuildKit: `docker builder prune` después.

Medido en este VPS (30/11/2026, audios ficticios; Liberu `docs/clarto/informe-semanal-whatsapp-agente.md` §3.3): nota de
60 s en 20–30 s (peor caso 32,5 s), ~1 GB mientras transcribe, el panel sin cambios (mediana 158–177 ms). Falla con
cifras («185.000» → «180 y 5000»): por eso el agente siempre enseña «He entendido: …» y espera el «sí».

Apagado por defecto. Para encenderlo (y después, en el panel: Informe semanal → Ajustes → «Entender notas de voz»):

```bash
echo 'VOZ_URL=http://voz:8000' >> .env              # activa el perfil «voz» (scripts/lib.sh)
echo "VOZ_CLAVE=$(openssl rand -hex 32)" >> .env    # clave compartida liberu-worker ↔ voz
scripts/deploy.sh                                   # construye clarto/voz:1.2.1 (~2,3 GB, ~1 min) y arranca el servicio
scripts/compose.sh exec -T voz python -c "import urllib.request; print(urllib.request.urlopen('http://localhost:8000/salud').status)"   # 200
```

## Decisiones y parches de staging (revisar con upstream)

* **Imágenes propias.** La de Liberu usa Octane/RoadRunner sin el binario `rr`; la de PWB falla en `bootsnap`.
* **SQLite** para el panel (WAL, en el volumen persistente).
* **Migraciones defectuosas en los módulos publicados** (Packagist): 6 migraciones alteran tablas que no existen
  o usan clases que el host no tiene. `liberu/patch-migrations.php` las envuelve y registra un aviso; el build
  falla si cambian. Hay que reportarlo a liberusoftware.
* **Modo interno** (`APP_STAFF_ONLY`): todas las URL exigen sesión, incluidas las públicas de los módulos
  registradas fuera del grupo `web`. Las fotos (`/storage`) se comprueban con `forward_auth`.
  Registro cerrado con `IDENTITY_REGISTRATION=closed`.
* **Identidad CLARTO**: logo, colores, tipografías, favicons y textos, sin marcas de terceros visibles (las
  licencias MIT se conservan en el código).
* **Superficie en m²**: el campo `area_sqft` se etiqueta «Superficie construida (m²)».

## Pruebas

* `scripts/e2e-catalogo.sh`: flujo completo con un inmueble ficticio. Último resultado: **37/37**. Cubre borrador
  fuera; publicar; precio; fotos (WebP firmadas); reservar; retirar (404 también por enlace directo y fotos sin
  servir); sin datos internos; sin duplicados; `noindex`.
* `scripts/demo-catalogo.sh [--retirar]`: dos anuncios ficticios para revisar la vista previa.

## Módulos

Inventario completo con versiones: [`MODULOS.md`](MODULOS.md). Resumen: el fork usa el mismo `composer.json` y
`composer.lock` que el proyecto oficial; los 78 módulos inmobiliarios (portales incluidos) están instalados y
cargados. «Modules» aparece vacío porque solo lista módulos `feature` y los oficiales son todos «infraestructura».

## Rotar la clave del catálogo

`CATALOGO_API_KEY` la usan el panel (valida), los portales (`web-realestate`) y clarto.es (Lovable). Durante la rotación valen dos claves, así que el catálogo no se corta.

1. `scripts/rotar-catalogo.sh`: crea la nueva y la aplica al panel y a los portales. La anterior sigue valiendo.
2. Ponerla en Lovable (secreto `CATALOGO_API_KEY`) y publicar. Se copia al portapapeles sin verla, desde el PowerShell de quien tenga acceso:
   `ssh <usuario>@<servidor> "sed -n 's/^CATALOGO_API_KEY=//p' <ruta>/.env" | Set-Clipboard`
3. Comprobar que `clarto.es/inmuebles` lista los inmuebles.
4. `scripts/rotar-catalogo.sh --revocar`: la anterior deja de valer y el script lo comprueba (HTTP 401).

`--estado` dice qué claves acepta la API, sin mostrarlas.

**Nunca** volcar el entorno de un contenedor (`docker inspect` sin filtro, `docker exec … env`, `compose config`) ni el `.env`: imprimen todas las claves. Así se expuso esta. Para saber si una variable existe: `docker exec <contenedor> sh -c 'test -n "$NOMBRE" && echo sí'`.

## Copias de seguridad

Política acordada: **backup automático del VPS de OVH** (diario, 18:40 UTC; la opción estándar guarda la última
copia). Además, antes de cada cambio de versión:

```bash
sudo scripts/backup.sh          # SQLite (VACUUM INTO) + volumen de ficheros + .env → /srv/clarto-staging/backups/<fecha>
sudo scripts/restore-test.sh    # restaura en un proyecto aislado, aplica migraciones y compara recuentos
```

## Publicar los portales y retención de versiones

Real Estate, Gestoría y Legal salen de una sola imagen (`clarto/web-realestate:<commit>`). Con el código nuevo en
`src/web-realestate` (el anterior, renombrado a `src/web-realestate.prev-<7 del commit>`):

```bash
scripts/compose.sh build web-realestate && scripts/publicar-portales.sh
```

El script pone la versión en marcha y comprueba los tres portales. Si algo falla, repone la anterior y no borra nada. Si
va bien, **conserva la versión en producción y las dos anteriores** (imagen y código) y borra las más antiguas y la caché
de compilación de la web. Solo borra versiones anotadas en `state/portales-versiones.txt`: una imagen que otra sesión
esté preparando no consta y no se toca. Nunca toca volúmenes, bases de datos, ficheros subidos, certificados ni secretos.
El espacio antes y después queda en `state/portales-limpieza.log`. Prueba sin tocar nada: `scripts/prueba-publicar-portales.sh`.

Volver a una versión conservada:

```bash
mv src/web-realestate "src/web-realestate.prev-$(cut -c1-7 src/web-realestate/.source-ref)"
mv src/web-realestate.prev-<7 del commit> src/web-realestate && scripts/publicar-portales.sh
```

Para una más antigua, volver a subir su commit desde GitHub y compilar.

## Volver atrás (rollback)

1. `git revert` del commit que cambió `versions.env` (o fijar el `LIBERU_REF` anterior) y `git push`.
2. En el servidor: `git pull && scripts/deploy.sh` (reconstruye la imagen anterior).
3. Si las migraciones nuevas cambiaron datos: `sudo scripts/restore.sh /srv/clarto-staging/backups/<fecha> --yes`.
