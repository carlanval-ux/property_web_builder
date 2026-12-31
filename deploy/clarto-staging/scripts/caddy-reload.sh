#!/usr/bin/env bash
# Recarga Caddy SIN reiniciar y comprueba todos los dominios.
# No usar `caddy reload --config /etc/caddy/Caddyfile` (trampa conocida): se pasa el fichero por stdin.
# Uso: scripts/caddy-reload.sh   (desde deploy/clarto-staging)
set -euo pipefail
cd "$(dirname "$0")/.."
C=clarto-staging-caddy-1
docker exec -i "$C" caddy validate --config - --adapter caddyfile < Caddyfile >/dev/null
docker exec -i "$C" caddy reload --config - --adapter caddyfile < Caddyfile
fail=0
for h in realestate gestoria legal seguros; do
  code=$(curl -s -o /dev/null -m 15 -w '%{http_code}' "https://$h.clarto.es/" || true)
  echo "$h.clarto.es -> $code"; [ "$code" = 200 ] || fail=1
done
for h in panel valoraciones conector-wa; do
  code=$(curl -s -o /dev/null -m 15 -w '%{http_code}' "https://$h.clarto.es/" || true)
  echo "$h.clarto.es -> $code"; case "$code" in 200|302|401|404) ;; *) fail=1;; esac
done
[ "$fail" = 0 ] || { echo "FALLO: revisar antes de dar por buena la recarga" >&2; exit 1; }
