#!/bin/bash
# SPDX-License-Identifier: MIT
set -euo pipefail
cd "$(dirname "$0")"
B="$HOME/Builds/bespoke-files"
D="$HOME/Applications/Bespoke Files.app"
V="$HOME/Applications/Archivos.app"
RESPALDO=""
COPIANDO=0
INSTALADO=0

rollback() {
  if [[ "$INSTALADO" -eq 0 ]]; then
    if [[ "$COPIANDO" -eq 1 ]]; then rm -rf "$D"; fi
    [[ -d "$RESPALDO" ]] || return 0
    if [[ -e "$RESPALDO/Bespoke Files.app" ]]; then
      mv "$RESPALDO/Bespoke Files.app" "$D"
      echo "Error al instalar; se restauró la versión anterior." >&2
    fi
    if [[ -e "$RESPALDO/Archivos.app" ]]; then
      mv "$RESPALDO/Archivos.app" "$V"
      echo "Error al instalar; se restauró Archivos.app." >&2
    fi
    rmdir "$RESPALDO"
  fi
}
trap rollback EXIT

# Una app suelta queda registrada en macOS con el mismo identificador, y podría abrirse en lugar de la
# instalada: los respaldos se guardan comprimidos, y lo suelto se borra solo si el zip está completo.
comprimir() {
  local zip=$1 origen=$2; shift 2
  ditto -c -k --sequesterRsrc "$@" "$origen" "$zip.parcial" && unzip -tq "$zip.parcial" > /dev/null \
    && mv "$zip.parcial" "$zip" && rm -rf "$origen" && return 0
  rm -f "$zip.parcial"
  echo "No se pudo comprimir el respaldo; queda en $origen." >&2
}

if [[ "${1:-}" != "--compilado" ]]; then ./build.sh; fi
codesign --verify --strict "$B/Bespoke Files.app"
mkdir -p "$HOME/Applications" "$B"
# Copia con el nombre antiguo (mismo identificador): se retira para no dejar dos.
if [[ -e "$V" ]]; then
  [[ "$(plutil -extract CFBundleIdentifier raw "$V/Contents/Info.plist")" == com.arithon.archivos ]] || { echo "Ya existe otra aplicación con ese nombre."; exit 1; }
fi
if [[ -e "$D" ]]; then
  [[ "$(plutil -extract CFBundleIdentifier raw "$D/Contents/Info.plist")" == com.arithon.archivos ]] || { echo "Ya existe otra aplicación con ese nombre."; exit 1; }
fi
# Por nombre del proceso: vale cualquier copia abierta, también la recién compilada o un respaldo.
for p in "Bespoke Files" Archivos; do
  if pgrep -x -U "$(id -u)" "$p" > /dev/null; then echo "Cierra $p antes de actualizar."; exit 1; fi
done
if [[ -e "$D" || -e "$V" ]]; then
  RESPALDO="$B/Bespoke Files-respaldo-$(date +%Y%m%d-%H%M%S)"
  mkdir "$RESPALDO"
  if [[ -e "$V" ]]; then mv "$V" "$RESPALDO/"; fi
  if [[ -e "$D" ]]; then mv "$D" "$RESPALDO/"; fi
fi
COPIANDO=1
ditto "$B/Bespoke Files.app" "$D"
codesign --verify --strict "$D"
INSTALADO=1

if [[ -n "$RESPALDO" ]]; then comprimir "$RESPALDO.zip" "$RESPALDO"; fi
# Los respaldos que dejaron versiones anteriores del instalador se comprimen y no se borran nunca.
for viejo in "$B"/Archivos-anterior-*.app "$B"/"Bespoke Files"-anterior-*.app; do
  if [[ -d "$viejo" ]]; then comprimir "${viejo%.app}.zip" "$viejo" --keepParent; fi
done
# De los nuevos se conservan los 3 más recientes; el nombre lleva la fecha.
while IFS= read -r viejo; do
  if [[ -n "$viejo" ]]; then rm -f "$viejo"; fi
done < <(ls -1r "$B"/"Bespoke Files"-respaldo-*.zip 2>/dev/null | tail -n +4 || true)

echo "$D"
