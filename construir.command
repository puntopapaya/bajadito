#!/bin/bash
# Compila la app (chip Apple + Intel) con las Command Line Tools de Apple. Los datos están en app.conf.
cd "$(dirname "$0")" || exit 1
. ./app.conf
APP="$NOMBRE.app"
echo "== $NOMBRE $VERSION: construyendo la app =="
if ! xcrun --find swiftc >/dev/null 2>&1; then
  echo "Faltan las Command Line Tools. Acepta la ventana que se abre y, cuando terminen, corre esto de nuevo."
  xcode-select --install; exit 1
fi
rm -rf "./$APP" build/bin
mkdir -p build/bin "$APP/Contents/MacOS" "$APP/Contents/Resources"
SDK="$(xcrun --show-sdk-path)"
HECHOS=()
for A in arm64 x86_64; do
  echo "Compilando para ${A}…"
  if xcrun swiftc -parse-as-library -swift-version 5 -O -module-name PapayaApp -sdk "$SDK" -target $A-apple-macos13.0 \
      Fuente/Comun.swift Fuente/App.swift -o "build/bin/$A" 2>"build/bin/$A.log"; then HECHOS+=("build/bin/$A")
  else
    grep -A3 "error:" "build/bin/$A.log" | head -60
    echo "La compilación falló. Copia el error de arriba y mándaselo a Claude."
    rm -rf "./$APP"; exit 1
  fi
done
lipo -create "${HECHOS[@]}" -output "$APP/Contents/MacOS/$NOMBRE" || exit 1

ICONSET="build/bin/icono.iconset"; mkdir -p "$ICONSET"
for s in 16 32 128 256 512; do
  d=$((s*2))
  sips -z $s $s Fuente/icono.png --out "$ICONSET/icon_${s}x${s}.png" >/dev/null
  sips -z $d $d Fuente/icono.png --out "$ICONSET/icon_${s}x${s}@2x.png" >/dev/null
done
iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/$NOMBRE.icns" || exit 1

# El nombre ya viene dibujado como imagen: no hace falta tener la fuente instalada.
cp Fuente/logotipo.png build/logotipo.png && cp Fuente/logotipo.png "$APP/Contents/Resources/" || exit 1

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleName</key><string>$NOMBRE</string>
<key>CFBundleDisplayName</key><string>$NOMBRE</string>
<key>CFBundleIdentifier</key><string>$IDENTIFICADOR</string>
<key>CFBundleExecutable</key><string>$NOMBRE</string>
<key>CFBundleIconFile</key><string>$NOMBRE</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>$VERSION</string>
<key>CFBundleVersion</key><string>$BUILD</string>
<key>CFBundleDevelopmentRegion</key><string>es</string>
<key>LSMinimumSystemVersion</key><string>13.0</string>
<key>NSHighResolutionCapable</key><true/>
<key>NSPrincipalClass</key><string>NSApplication</string>
<key>NSHumanReadableCopyright</key><string>$NOMBRE by Punto Papaya. Gratis, sin garantías.</string>
<key>PapayaRepo</key><string>$REPO</string>
$PLIST_EXTRA
</dict></plist>
PLIST
plutil -lint "$APP/Contents/Info.plist" >/dev/null || exit 1
xattr -cr "$APP"
codesign --force -s - "$APP" 2>/dev/null || { echo "No pude firmar la app."; exit 1; }
echo "Listo: $APP ($(lipo -archs "$APP/Contents/MacOS/$NOMBRE"))"
