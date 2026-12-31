#!/usr/bin/env bash
# Publica la imagen ya compilada de src/web-realestate (Real Estate, Gestoría y Legal), la verifica y limpia lo obsoleto.
#   scripts/compose.sh build web-realestate && scripts/publicar-portales.sh
# Si la verificación falla, vuelve a la versión anterior y no borra nada. Repetirlo sin versión nueva solo limpia.
#
# Retención: la versión en producción y las dos anteriores que superaron la verificación (imagen y código).
# Solo se borra lo que consta en state/portales-versiones.txt: una imagen que otra sesión esté preparando no consta
# y no se toca. Nunca toca volúmenes, bases de datos, secretos ni otros servicios.
source "$(dirname "$0")/lib.sh"
require_env_file

IMAGEN=clarto/web-realestate
REGISTRO="$BUNDLE_DIR/state/portales-versiones.txt"
PORTALES="${PORTALES:-https://realestate.clarto.es https://gestoria.clarto.es https://legal.clarto.es https://seguros.clarto.es}"
RETENER=3

exec 9>"$BUNDLE_DIR/state/portales.lock"
flock -n 9 || die "otra publicación de los portales está en marcha"

es_sha() { [[ "$1" =~ ^[0-9a-f]{40}$ ]]; }
libre() { df --output=avail -BM / | tail -1 | tr -d ' '; }
levantar() { dc up -d --no-deps --no-build web-realestate; }
verificar() { # en subproceso: wait_healthy termina el script si falla
  (wait_healthy web-realestate 120) || return 1
  local p r codigo
  for p in $PORTALES; do for r in $(case "$p" in *seguros.*) echo "/ /privacidad /hogar" ;; *) echo "/ /equipo /contacto" ;; esac); do
    codigo="$(curl -s -o /dev/null --max-time 20 --retry 2 -w '%{http_code}' "$p$r")" || true
    [ "$codigo" = 200 ] || { log "FALLA $p$r: $codigo"; return 1; }
  done; done
}

nueva="$WEB_REALESTATE_REF"
es_sha "$nueva" || die "src/web-realestate/.source-ref no es un commit"
docker image inspect "$IMAGEN:$nueva" >/dev/null 2>&1 || die "falta la imagen de $nueva: compila antes"
cid="$(dc ps -q web-realestate)"
anterior="$([ -z "$cid" ] || docker inspect -f '{{.Config.Image}}' "$cid")"
anterior="${anterior#"$IMAGEN":}"
antes="$(libre)"

if ! { levantar && verificar; }; then
  prev="src/web-realestate.prev-${anterior:0:7}"
  if es_sha "$anterior" && [ "$anterior" != "$nueva" ]; then
    export WEB_REALESTATE_REF="$anterior"
    levantar
    if [ -d "$prev" ]; then
      mv src/web-realestate "src/web-realestate.fallida-${nueva:0:7}"
      mv "$prev" src/web-realestate
    fi
    die "$nueva no supera la verificación; repuesta $anterior. No se ha borrado nada"
  fi
  die "$nueva no supera la verificación y no hay versión anterior que reponer"
fi

# La última línea es siempre la versión en producción; volver a una anterior la pone de nuevo al final.
touch "$REGISTRO"
{ grep -vx "$nueva" "$REGISTRO" || true; echo "$nueva"; } > "$REGISTRO.tmp" && mv "$REGISTRO.tmp" "$REGISTRO"

while read -r v; do
  es_sha "$v" || continue
  if docker image inspect "$IMAGEN:$v" >/dev/null 2>&1; then docker rmi "$IMAGEN:$v" >/dev/null && log "imagen borrada $v"; fi
  d="src/web-realestate.prev-${v:0:7}"
  if [ "$(cat "$d/.source-ref" 2>/dev/null)" = "$v" ]; then rm -rf -- "$d" && log "código borrado $d"; fi
done < <(head -n "-$RETENER" "$REGISTRO")

# Solo la etapa «build» de web/Dockerfile: el código cambia en cada versión y su caché no se reutiliza.
docker builder prune -af --filter 'description~=^\[build ' | tail -1 || log "aviso: caché sin limpiar"

log "portales $nueva verificados; libre $antes -> $(libre); se conservan $(tail -n "$RETENER" "$REGISTRO" | cut -c1-7 | tr '\n' ' ')" | tee -a state/portales-limpieza.log
