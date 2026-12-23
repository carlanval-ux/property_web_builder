#!/usr/bin/env bash
# Prueba de publicar-portales.sh con docker y curl simulados, en una carpeta temporal: no toca nada real.
set -euo pipefail
aqui="$(cd "$(dirname "$0")" && pwd)"
T="$(mktemp -d)"; trap 'rm -rf -- "$T"' EXIT
B="$T/repo/deploy/staging"; mkdir -p "$B/scripts" "$B/state" "$B/src/web-realestate" "$T/bin" "$T/img"
cp "$aqui/lib.sh" "$aqui/publicar-portales.sh" "$B/scripts/"
echo LIBERU_REF=x > "$B/versions.env"; : > "$B/.env"
git -C "$T/repo" init -q; git -C "$T/repo" -c user.name=p -c user.email=p@p commit -q --allow-empty -m p

cat > "$T/bin/docker" <<'D'
#!/usr/bin/env bash
case "$*" in
  "image inspect "*) [ -e "$T/img/${3#*:}" ] ;;
  "rmi "*) rm "$T/img/${2#*:}" ;;
  "builder prune "*) echo "$*" >> "$T/cache"; echo "Total: 0B" ;;
  *" ps -q "*) echo c1 ;;
  *" up "*) echo "$WEB_REALESTATE_REF" > "$T/activa" ;;
  "inspect -f {{.Config.Image}}"*) echo "clarto/web-realestate:$(cat "$T/activa")" ;;
  "inspect "*) echo healthy ;;
  *) echo "docker inesperado: $*" >&2; exit 9 ;;
esac
D
cat > "$T/bin/curl" <<'C'
#!/usr/bin/env bash
if [ "$(cat "$T/activa")" = "$(cat "$T/rota" 2>/dev/null)" ]; then echo 500; else echo 200; fi
C
chmod +x "$T/bin/"*; export T PATH="$T/bin:$PATH"

sha() { printf "$1%.0s" {1..40}; }
v() { mkdir -p "$1"; sha "$2" > "$1/.source-ref"; touch "$T/img/$(sha "$2")"; }
R="$B/src/web-realestate"
publicar() { mv "$R" "$R.prev-$(cut -c1-7 "$R/.source-ref")"; v "$R" "$1"; "$B/scripts/publicar-portales.sh" >"$T/salida" 2>&1; }
ok() { "${@:2}" || { echo "FALLA: $1"; cat "$T/salida"; exit 1; }; }
no() { ! "$@"; }

v "$R" 1; sha 1 > "$T/activa"; "$B/scripts/publicar-portales.sh" >"$T/salida" 2>&1
touch "$T/img/$(sha 9)" # imagen que otra sesión tiene en preparación
for n in 2 3 4; do publicar $n; done
ok "en producción la 4" test "$(cat "$T/activa")" = "$(sha 4)"
ok "se conservan imagen y código de 2 y 3" test -e "$T/img/$(sha 2)" -a -d "$R.prev-2222222" -a -e "$T/img/$(sha 3)" -a -d "$R.prev-3333333"
ok "se borran imagen y código de 1" no test -e "$T/img/$(sha 1)" -o -d "$R.prev-1111111"
ok "no se toca la imagen no registrada" test -e "$T/img/$(sha 9)"
ok "solo caché de la etapa build" no grep -qv 'description~=^\\\[build ' "$T/cache"

cp "$B/state/portales-versiones.txt" "$T/antes"; sha 5 > "$T/rota"
ok "una versión rota termina con error" no publicar 5
ok "vuelve la 4" test "$(cat "$T/activa")$(cat "$R/.source-ref")" = "$(sha 4)$(sha 4)"
ok "el fallo no borra ni registra nada" cmp -s "$T/antes" "$B/state/portales-versiones.txt"
ok "siguen 2 y 3" test -e "$T/img/$(sha 2)" -a -d "$R.prev-3333333"

"$B/scripts/publicar-portales.sh" >"$T/salida" 2>&1
ok "repetirlo no cambia nada" cmp -s "$T/antes" "$B/state/portales-versiones.txt"
echo "publicar-portales: 10 comprobaciones correctas"
