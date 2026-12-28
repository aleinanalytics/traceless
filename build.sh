#!/bin/sh
# Compila y arma "dist/Traceless.app" para esta Mac.
#   --install    ademas la copia a /Applications
#   --release    la arma para Apple y para Intel, y deja "dist/Traceless.zip" listo para publicar
set -e
cd "$(dirname "$0")"
if [ "$1" = "--release" ]; then
  # Sin Xcode, SwiftPM no arma las dos arquitecturas juntas: se compila una por vez y se unen.
  for a in arm64 x86_64; do
    swift build -c release --product Traceless --triple "$a-apple-macosx14.0"
  done
else
  swift build -c release --product Traceless
fi
APP="dist/Traceless.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" .build/icono.iconset
if [ "$1" = "--release" ]; then
  lipo -create .build/arm64-apple-macosx/release/Traceless .build/x86_64-apple-macosx/release/Traceless \
    -output "$APP/Contents/MacOS/Traceless"
else
  cp .build/release/Traceless "$APP/Contents/MacOS/"
fi
# Saca los simbolos de depuracion, que guardan las rutas de la Mac donde se compilo.
strip -S -x "$APP/Contents/MacOS/Traceless"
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
if [ "$1" = "--release" ]; then
  rm -f dist/Traceless.zip
  ditto -c -k --norsrc --noextattr --keepParent "$APP" dist/Traceless.zip
  echo "Para publicar: $PWD/dist/Traceless.zip"
fi
