#!/bin/sh
# Compila y arma "dist/Traceless.app". Con --install la copia a /Applications.
set -e
cd "$(dirname "$0")"
swift build -c release --product Traceless
APP="dist/Traceless.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" .build/icono.iconset
cp .build/release/Traceless "$APP/Contents/MacOS/"
cp recursos/Info.plist "$APP/Contents/"
cp -R recursos/en.lproj recursos/es.lproj "$APP/Contents/Resources/"
if [ ! -f .build/icono.icns ] || [ recursos/icono.swift -nt .build/icono.icns ]; then
  swift recursos/icono.swift .build/icono.png
  for t in 16 32 128 256 512; do
    sips -z $t $t .build/icono.png --out ".build/icono.iconset/icon_${t}x${t}.png" >/dev/null
    sips -z $((t * 2)) $((t * 2)) .build/icono.png --out ".build/icono.iconset/icon_${t}x${t}@2x.png" >/dev/null
  done
  iconutil -c icns .build/icono.iconset -o .build/icono.icns
fi
cp .build/icono.icns "$APP/Contents/Resources/"
codesign --force --sign - "$APP"
echo "Lista: $PWD/$APP"
if [ "$1" = "--install" ]; then
  rm -rf "/Applications/Traceless.app"
  cp -R "$APP" /Applications/
  echo "Instalada en /Applications"
fi
