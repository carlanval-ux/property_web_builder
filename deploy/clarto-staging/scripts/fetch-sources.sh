#!/usr/bin/env bash
# Exports the pinned Liberu commit into src/liberu (no .git, reproducible).
source "$(dirname "$0")/lib.sh"

cache="$BUNDLE_DIR/src/.liberu.git"
target="$BUNDLE_DIR/src/liberu"

if [ -f "$target/.source-ref" ] && [ "$(cat "$target/.source-ref")" = "$LIBERU_REF" ]; then
  log "src/liberu already at ${LIBERU_REF}"
  exit 0
fi

mkdir -p "$BUNDLE_DIR/src"
[ -d "$cache" ] || git init -q --bare "$cache"
git -C "$cache" fetch -q --depth 1 "$LIBERU_REPO" "$LIBERU_REF"
rm -rf "$target.tmp"
mkdir -p "$target.tmp"
git -C "$cache" archive "$LIBERU_REF" | tar -x -C "$target.tmp"
echo "$LIBERU_REF" > "$target.tmp/.source-ref"
# One command per line: under set -e a failure inside an && list does not stop the script (a root-owned
# src/liberu once made the swap fail silently and the build used the previous code).
rm -rf "$target"
mv "$target.tmp" "$target"
[ "$(cat "$target/.source-ref")" = "$LIBERU_REF" ] || die "src/liberu is not at ${LIBERU_REF}"
log "src/liberu exported at ${LIBERU_REF}"
