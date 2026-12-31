#!/bin/bash
# SPDX-License-Identifier: MIT
set -euo pipefail
cd "$(dirname "$0")"
B="$HOME/Builds/bespoke-files"
mkdir -p "$B"
T=$(mktemp -d "$B/compilar.XXXXXXXX")
trap 'rm -rf "$T"' EXIT
A="$T/Bespoke Files.app"
mkdir -p "$A/Contents/MacOS" "$A/Contents/Resources" "$T/AppIcon.iconset"
cp Recursos/Info.plist "$A/Contents/"
cp -R Recursos/*.lproj "$A/Contents/Resources/"
cp Recursos/sesion.sh Recursos/*.svg "$A/Contents/Resources/"
plutil -lint "$A/Contents/Info.plist"
swift Icono.swift "$T/icono.png"
for t in 16 32 128 256 512; do
  sips -z "$t" "$t" "$T/icono.png" --out "$T/AppIcon.iconset/icon_${t}x${t}.png" >/dev/null
  sips -z "$((2*t))" "$((2*t))" "$T/icono.png" --out "$T/AppIcon.iconset/icon_${t}x${t}@2x.png" >/dev/null
done
iconutil -c icns "$T/AppIcon.iconset" -o "$A/Contents/Resources/AppIcon.icns"
swiftc -swift-version 5 -O -target arm64-apple-macos14.0 Fuentes/*.swift -o "$A/Contents/MacOS/Bespoke Files"
codesign --force --sign "${FIRMA:-Apple Development}" "$A"
codesign --verify --deep --strict "$A"
if [[ -d "$B/Bespoke Files.app" ]]; then mv "$B/Bespoke Files.app" "$T/anterior.app"; fi
mv "$A" "$B/"
# La app compilada comparte identificador con la instalada: sin registro, macOS no la elige al abrir una
# carpeta. Si algo la vuelve a registrar, install.sh igual detecta cualquier copia abierta.
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister \
  -u "$B/Bespoke Files.app" > /dev/null 2>&1 || true
echo "$B/Bespoke Files.app"
