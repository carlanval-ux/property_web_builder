#!/usr/bin/env bash
# Compara los rangos de Cloudflare publicados con los de `trusted_proxies` del Caddyfile.
# Solo informa (no modifica). Salida distinta de 0 si difieren: actualizar el Caddyfile y recargar.
set -euo pipefail
cd "$(dirname "$0")/.."
act=$( (curl -fsS https://www.cloudflare.com/ips-v4; echo; curl -fsS https://www.cloudflare.com/ips-v6) | tr -s '\n ' '\n' | sed '/^$/d' | sort)
cur=$(grep -E '^\s*trusted_proxies static' Caddyfile | sed 's/.*static //' | tr ' ' '\n' | sed '/^$/d' | sort)
diff <(echo "$cur") <(echo "$act") && echo "Rangos de Cloudflare al día"
