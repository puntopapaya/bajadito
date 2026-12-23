#!/bin/bash
# Compila la app y la empaqueta en dist/, con fondo, acceso a Aplicaciones e instrucciones.
cd "$(dirname "$0")" || exit 1
. ./app.conf
bash ./construir.command || exit 1
[ -f build/logotipo.png ] || { echo "No armé el .dmg porque el nombre saldría sin su tipografía."; exit 1; }
echo "== Armando el instalador =="
STAGE="build/dmg"; RW="build/temporal.dmg"
rm -rf "$STAGE" "$RW"; mkdir -p "$STAGE/.fondo" dist
ditto "$NOMBRE.app" "$STAGE/$NOMBRE.app"
ln -s /Applications "$STAGE/Aplicaciones"
cp Fuente/instalacion/Instrucciones.pdf "$STAGE/"
if xcrun swift Fuente/herramientas/fondo_dmg.swift "$NOMBRE" "$ALTO_LOGO" build/fondo.png build/fondo@2x.png build/logotipo.png >/dev/null 2>build/fondo.log; then
  tiffutil -cathidpicheck build/fondo.png build/fondo@2x.png -out "$STAGE/.fondo/fondo.tiff" >/dev/null 2>&1
else echo "Aviso: no pude dibujar el fondo del instalador."; fi

# Si quedó montado un instalador anterior, lo expulso.
for v in "/Volumes/$NOMBRE" "/Volumes/$NOMBRE "[0-9]*; do [ -d "$v" ] && hdiutil detach "$v" >/dev/null 2>&1; done
hdiutil create -quiet -volname "$NOMBRE" -srcfolder "$STAGE" -fs HFS+ -format UDRW -ov "$RW" || { echo "No pude crear el disco."; exit 1; }
SALIDA=$(hdiutil attach -readwrite -noverify -noautoopen "$RW")
DEV=$(echo "$SALIDA" | grep -E '^/dev/' | head -1 | awk '{print $1}')
MNT=$(echo "$SALIDA" | grep -o '/Volumes/.*' | head -1)
[ -d "$MNT" ] || { echo "No pude abrir el disco temporal."; exit 1; }
sleep 2
cp "$NOMBRE.app/Contents/Resources/$NOMBRE.icns" "$MNT/.VolumeIcon.icns"
xattr -wx com.apple.FinderInfo "0000000000000000040000000000000000000000000000000000000000000000" "$MNT" 2>/dev/null

echo "Acomodando la ventana (si macOS pregunta si Terminal puede controlar Finder, acepta)…"
osascript <<APPLESCRIPT || echo "Aviso: no pude acomodar la ventana; el instalador funciona igual."
tell application "Finder"
  tell disk "$(basename "$MNT")"
    open
    set v to container window
    set current view of v to icon view
    set toolbar visible of v to false
    set statusbar visible of v to false
    try
      set pathbar visible of v to false
    end try
    try
      set sidebar width of v to 0
    end try
    set the bounds of v to {200, 120, 860, 700}
    set opts to the icon view options of v
    set arrangement of opts to not arranged
    set icon size of opts to 96
    set text size of opts to 13
    try
      set background picture of opts to file ".fondo:fondo.tiff"
    end try
    set position of item "$NOMBRE.app" of v to {165, 150}
    set position of item "Aplicaciones" of v to {495, 150}
    set position of item "Instrucciones.pdf" of v to {520, 360}
    repeat with oculto in {".fondo", ".fseventsd", ".VolumeIcon.icns", ".Trashes", ".DS_Store"}
      try
        set position of item oculto of v to {900, 900}
      end try
    end repeat
    close
    open
    update without registering applications
    delay 2
    close
  end tell
end tell
APPLESCRIPT
sync
hdiutil detach "$DEV" >/dev/null 2>&1 || { sleep 3; hdiutil detach "$DEV" -force >/dev/null; }
hdiutil convert -quiet "$RW" -format UDZO -imagekey zlib-level=9 -ov -o "dist/$NOMBRE.dmg" || { echo "No pude comprimir el instalador."; exit 1; }
hdiutil verify -quiet "dist/$NOMBRE.dmg" || { echo "El .dmg quedó dañado, corre esto de nuevo."; exit 1; }
rm -rf "$RW" "$STAGE"
echo "Listo: dist/$NOMBRE.dmg ($(du -h "dist/$NOMBRE.dmg" | cut -f1 | tr -d ' '))"
open -R "dist/$NOMBRE.dmg"
