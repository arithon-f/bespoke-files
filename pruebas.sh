#!/bin/bash
# SPDX-License-Identifier: MIT
set -euo pipefail
cd "$(dirname "$0")"
B="$HOME/Builds/bespoke-files"
mkdir -p "$B"
# Preferencias de una ejecución: com.arithon.prueba.<id> y com.arithon.prueba.<id>.<sufijo>, con
# <id> = prueba.XXXXXXXX (incluye .std, el dominio por defecto del ejecutable, que se llama como ella).
borrar_preferencias() {
  local id=$1 f dom
  for f in "$HOME/Library/Preferences/com.arithon.prueba.$id.plist" \
    "$HOME/Library/Preferences/com.arithon.prueba.$id".*.plist; do
    [[ -e $f ]] || continue
    dom=${f##*/}; dom=${dom%.plist}
    defaults delete "$dom" 2>/dev/null || true
    rm -f "$f"
  done
}
# Desmonta las imágenes montadas dentro de una ejecución, quita de la Papelera solo lo que
# esa ejecución anotó (por ruta exacta y con su prefijo) y borra su carpeta.
limpiar() {
  local d=$1 m p
  while read -r m; do
    hdiutil detach -quiet "$m" || hdiutil detach -quiet -force "$m" || true
  done < <(/sbin/mount | sed -n "s|^/dev/[^ ]* on \($d/.*\) ([^(]*$|\1|p")
  if [[ -f "$d/papelera.txt" ]]; then
    while IFS= read -r p; do
      if [[ $p == "$HOME/.Trash/BFDX-${d##*/}-"* && $p != *..* ]]; then rm -rf "$p"; fi
    done < "$d/papelera.txt"
  fi
  # Primero los permisos: en una carpeta cerrada no se puede quitar el bloqueo de lo que hay dentro.
  chmod -R u+rwX "$d" 2>/dev/null || true
  chflags -R nouchg "$d" 2>/dev/null || true
  chmod -RN "$d" 2>/dev/null || true
  borrar_preferencias "${d##*/}"
  if /sbin/mount | grep -q " on $d/"; then
    echo "Sigue montada una imagen en $d; no se borra la carpeta." >&2
  else
    rm -rf "$d" || echo "No se pudo borrar $d." >&2
  fi
}
# Ejecuciones anteriores que terminaron sin limpiar; nunca una que siga viva.
for d in "$B"/prueba.*; do
  if [[ -f "$d/pid" ]] && ! kill -0 "$(cat "$d/pid")" 2>/dev/null; then limpiar "$d"; fi
done
# Preferencias huérfanas: su carpeta ya no existe (o su ejecución murió); nunca las de una viva.
for f in "$HOME/Library/Preferences"/com.arithon.prueba.prueba.*.plist; do
  [[ ${f##*/} =~ ^com\.arithon\.prueba\.(prueba\.[A-Za-z0-9]{8})(\..*)?\.plist$ ]] || continue
  id=${BASH_REMATCH[1]}
  if [[ ! -d "$B/$id" ]]; then
    borrar_preferencias "$id"
  elif [[ -f "$B/$id/pid" ]] && ! kill -0 "$(cat "$B/$id/pid")" 2>/dev/null; then
    borrar_preferencias "$id"
  fi
done
# Uso: ./pruebas.sh [grupo…] [--unidades]. Sin grupos los corre todos, cada uno en su proceso y su
# carpeta. El resumen dice cuáles fallaron.
opciones=(); pedidos=()
for a in "$@"; do if [[ $a == --* ]]; then opciones+=("$a"); else pedidos+=("$a"); fi; done
carpetas=()
terminar() { local d; for d in "${carpetas[@]}"; do limpiar "$d"; done; }
trap terminar EXIT
trap 'exit 130' INT TERM
nueva() {
  T=$(mktemp -d "$B/prueba.XXXXXXXX")
  echo $$ > "$T/pid"
  carpetas+=("$T")
}
nueva; C=$T
# Compilación incremental: un caché por checkout, con candado para que dos corridas no lo pisen.
compilar() {
  local cache="$B/incremental/$(pwd | shasum | cut -c1-12)" f n
  mkdir -p "$cache"
  {
    echo "{\"\": {\"swift-dependencies\": \"$cache/modulo.swiftdeps\"}"
    for f in Fuentes/[A-Z]*.swift Pruebas/*.swift; do
      n=${f//\//-}; n=${n%.swift}
      echo ",\"$f\": {\"object\": \"$cache/$n.o\", \"swift-dependencies\": \"$cache/$n.swiftdeps\"}"
    done
    echo "}"
  } > "$C/salidas.json"
  lockf "$cache/candado" swiftc -swift-version 5 -target arm64-apple-macos14.0 -module-name pruebas \
    -incremental -enable-batch-mode -output-file-map "$C/salidas.json" \
    Fuentes/[A-Z]*.swift Pruebas/*.swift -o "$C/pruebas"
}
compilar
[[ ${#pedidos[@]} -gt 0 ]] || while read -r g; do pedidos+=("$g"); done < <("$C/pruebas" grupos "$C")
# El ejecutable lleva el nombre de la suite: así su dominio de preferencias por defecto
# (el de UserDefaults.standard) cae bajo com.arithon.prueba.<id> y se limpia con el resto.
correr() {
  local exe="$1/com.arithon.prueba.${1##*/}.std"
  cp "$C/pruebas" "$exe"
  # Sin recursos, las capturas mezclan claves en español con fechas en inglés.
  if [[ $2 == interfaz ]]; then cp -R Recursos/es.lproj "$1/"; fi
  "$exe" preparar "$1" && "$exe" "$2" "$1" ${opciones[@]+"${opciones[@]}"}
}
pids=(); registros=()
for g in "${pedidos[@]}"; do
  nueva
  registros+=("$T/registro.txt")
  # El montaje de la imagen de solo lectura falla intermitentemente si compite
  # con otros montajes. Ejecutar este grupo cuando los demás hayan terminado.
  if [[ $g == version16 ]]; then pids+=(pendiente); continue; fi
  correr "$T" "$g" > "$T/registro.txt" 2>&1 &
  pids+=($!)
done
/bin/bash Pruebas/sesion.sh > "$C/sesion.txt" 2>&1 &
pids+=($!); registros+=("$C/sesion.txt"); pedidos+=(sesion)
python3 Pruebas/cadenas.py > "$C/cadenas.txt" 2>&1 &
pids+=($!); registros+=("$C/cadenas.txt"); pedidos+=(cadenas)
fallidos=()
for i in "${!pids[@]}"; do
  [[ ${pids[$i]} != pendiente ]] || continue
  ok=0; wait "${pids[$i]}" || ok=$?
  echo "== ${pedidos[$i]}"
  cat "${registros[$i]}"
  if [[ $ok -ne 0 ]]; then fallidos+=("${pedidos[$i]}"); fi
done
for i in "${!pids[@]}"; do
  [[ ${pids[$i]} == pendiente ]] || continue
  echo "== ${pedidos[$i]}"
  registro=${registros[$i]}
  correr "${registro%/*}" "${pedidos[$i]}" > "$registro" 2>&1 || fallidos+=("${pedidos[$i]}")
  cat "$registro"
done
echo "Verificaciones correctas: $(cat "${registros[@]}" | grep -c '^OK')"
if [[ ${#fallidos[@]} -gt 0 ]]; then echo "FALLARON: ${fallidos[*]}"; exit 1; fi
