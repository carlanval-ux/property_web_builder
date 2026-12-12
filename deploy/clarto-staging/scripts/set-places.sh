#!/usr/bin/env bash
# Autocompletar direcciones con Google Places (API New) en el panel: guarda la clave en .env (modo 600).
# La clave se teclea aquí, en el servidor, nunca como argumento. La usa el navegador, así que en Google Cloud
# debe estar restringida a https://$LIBERU_HOST/* (sitios web) y a «Places API (New)».
#
#   scripts/set-places.sh          # pide la clave
#   scripts/set-places.sh --off
source "$(dirname "$0")/lib.sh"
require_env_file

set_env() { # set_env KEY VALUE (replace or append, value kept literal)
  local key="$1" value="$2" tmp
  tmp="$(mktemp)"; grep -v "^${key}=" "$BUNDLE_DIR/.env" > "$tmp" || true
  printf '%s=%s\n' "$key" "$value" >> "$tmp"
  cat "$tmp" > "$BUNDLE_DIR/.env"; rm -f "$tmp"; chmod 600 "$BUNDLE_DIR/.env"
}

if [ "${1:-}" = "--off" ]; then
  sed -i '/^GOOGLE_PLACES_KEY=/d' "$BUNDLE_DIR/.env"
else
  [ -t 0 ] || die "run it in an interactive terminal: the key is read from the keyboard"
  read -r -s -p "Clave de Google Places (no se ve al pegarla): " key; echo
  case "$key" in AIza*) ;; *) die "una clave de Google empieza por AIza" ;; esac
  set_env GOOGLE_PLACES_KEY "$key"
  unset key
fi
dc up -d --force-recreate liberu-app liberu-worker liberu-scheduler >/dev/null
log "Google Places: hecho (contenedores reiniciados)"
