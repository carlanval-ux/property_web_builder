#!/usr/bin/env bash
# Rota la clave del catálogo (CATALOGO_API_KEY) sin imprimirla nunca y sin cortar el servicio.
#
#   scripts/rotar-catalogo.sh            # clave nueva; la anterior sigue valiendo hasta --revocar
#   scripts/rotar-catalogo.sh --estado   # qué claves acepta la API (sin mostrar valores)
#   scripts/rotar-catalogo.sh --revocar  # la anterior deja de valer
#
# Entre los dos pasos hay que poner la nueva en clarto.es (Lovable → secretos → CATALOGO_API_KEY). Se copia al
# portapapeles desde el equipo del propietario, sin verla: ver README, «Rotar la clave del catálogo».
source "$(dirname "$0")/lib.sh"
require_env_file

leer() { sed -n "s/^$1=//p" "$BUNDLE_DIR/.env" | tail -n1; }
poner() { # poner CLAVE VALOR, literal, sin pasar el valor por argumentos de otro proceso
  local tmp; tmp="$(umask 077; mktemp)"
  grep -v "^$1=" "$BUNDLE_DIR/.env" > "$tmp" || true
  printf '%s=%s\n' "$1" "$2" >> "$tmp"
  cat "$tmp" > "$BUNDLE_DIR/.env"; rm -f "$tmp"; chmod 600 "$BUNDLE_DIR/.env"
}
codigo() { # la clave va por la entrada estándar, no en la línea de órdenes
  printf 'header = "X-Catalogo-Clave: %s"\n' "$1" |
    dc exec -T liberu-app curl -s -o /dev/null -w '%{http_code}' -K - 'http://localhost/api/v1/catalogo/inmuebles?por_pagina=1'
}
aplicar() {
  # lib.sh ya exportó los valores antiguos del .env y ganarían a los nuevos.
  export CATALOGO_API_KEY="$(leer CATALOGO_API_KEY)" CATALOGO_API_KEY_ANTERIOR="$(leer CATALOGO_API_KEY_ANTERIOR)"
  dc up -d --no-deps liberu-app >/dev/null; wait_healthy liberu-app 300
  dc up -d --no-deps liberu-worker liberu-scheduler >/dev/null
  COMPOSE_PROFILES=realestate dc up -d --no-deps web-realestate >/dev/null
}

case "${1:-}" in
  "")
    [ -z "$(leer CATALOGO_API_KEY_ANTERIOR)" ] || die "ya hay una rotación en curso: termina con --revocar"
    poner CATALOGO_API_KEY_ANTERIOR "$(leer CATALOGO_API_KEY)"
    poner CATALOGO_API_KEY "$(openssl rand -hex 32)"
    aplicar ;;
  --estado) ;;
  --revocar)
    anterior="$(leer CATALOGO_API_KEY_ANTERIOR)"
    [ -n "$anterior" ] || die "no hay clave anterior que revocar"
    poner CATALOGO_API_KEY_ANTERIOR ""
    aplicar
    log "clave revocada → HTTP $(codigo "$anterior") (debe ser 401)" ;;
  *) die "opción desconocida: $1" ;;
esac
log "clave actual → HTTP $(codigo "$(leer CATALOGO_API_KEY)") (debe ser 200)"
ant="$(leer CATALOGO_API_KEY_ANTERIOR)"
[ -z "$ant" ] || log "clave anterior → HTTP $(codigo "$ant") (200 hasta --revocar)"
log "sin clave → HTTP $(codigo "") (debe ser 401)"
