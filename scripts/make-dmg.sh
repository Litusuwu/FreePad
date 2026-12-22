#!/bin/bash
# Crea un DMG con ventana personalizada: FreePad.app → Applications, con fondo.
# Uso: scripts/make-dmg.sh <ruta/FreePad.app> <salida.dmg>
set -euo pipefail

APP="$1"
OUT="$2"
NAME="FreePad"
HERE="$(cd "$(dirname "$0")" && pwd)"

# Nunca publicar un build con el icono del sistema (make ... ICON=apps)
if [ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIconName' "$APP/Contents/Info.plist")" != "FreePad" ] \
   || [ -f "$APP/Contents/Resources/AppIcon.icns" ]; then
    echo "error: $APP lleva el icono de Apps del sistema; compila con ICON=freepad" >&2
    exit 1
fi
WORK="$(mktemp -d)"
trap 'hdiutil detach "$MNT" -quiet 2>/dev/null || true; rm -rf "$WORK"' EXIT

mkdir -p "$WORK/src/.background" "$(dirname "$OUT")"
cp -R "$APP" "$WORK/src/"
ln -s /Applications "$WORK/src/Applications"
cp "$HERE/dmg/background.tiff" "$WORK/src/.background/background.tiff"

# Imagen de lectura/escritura para colocar los iconos con el Finder
hdiutil create -quiet -volname "$NAME" -srcfolder "$WORK/src" -fs HFS+ -format UDRW -ov "$WORK/rw.dmg"
MNT="/Volumes/$NAME"
hdiutil detach "$MNT" -quiet 2>/dev/null || true
hdiutil attach "$WORK/rw.dmg" -mountpoint "$MNT" -nobrowse -noautoopen -quiet

# Icono del volumen = icono de la app
if [ -f "$APP/Contents/Resources/FreePad.icns" ]; then
    cp "$APP/Contents/Resources/FreePad.icns" "$MNT/.VolumeIcon.icns"
    SetFile -a C "$MNT" 2>/dev/null || true
fi

osascript <<APPLESCRIPT || echo "warning: el Finder no pudo maquetar la ventana (permiso de Automatización); el DMG funciona igual"
tell application "Finder"
    tell disk "$NAME"
        open
        set current view of container window to icon view
        set toolbar visible of container window to false
        set statusbar visible of container window to false
        set bounds of container window to {200, 120, 840, 548}
        set opts to the icon view options of container window
        set arrangement of opts to not arranged
        set icon size of opts to 112
        set text size of opts to 13
        set background picture of opts to file ".background:background.tiff"
        set position of item "$NAME.app" of container window to {170, 190}
        set position of item "Applications" of container window to {470, 190}
        update without registering applications
        delay 1
        close
    end tell
end tell
APPLESCRIPT

sync
hdiutil detach "$MNT" -quiet
rm -f "$OUT"
hdiutil convert "$WORK/rw.dmg" -format ULFO -quiet -o "$OUT"
echo "DMG: $OUT ($(du -h "$OUT" | cut -f1))"
