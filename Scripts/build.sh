#!/bin/zsh
# Compila y arma "Grabador de Llamadas.app" en /Applications.
set -euo pipefail

RAIZ="$(cd "$(dirname "$0")/.." && pwd)"
APP="/Applications/Grabador de Llamadas.app"
cd "$RAIZ"

echo "--- compilando"
swift build -c release

echo "--- armando el bundle"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

cp .build/release/GrabadorLlamadas "$APP/Contents/MacOS/GrabadorLlamadas"
cp Scripts/procesar.sh Scripts/unir_transcripciones.py "$APP/Contents/Resources/"
chmod +x "$APP/Contents/Resources/procesar.sh"

cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key>              <string>Grabador de Llamadas</string>
    <key>CFBundleDisplayName</key>       <string>Grabador de Llamadas</string>
    <key>CFBundleIdentifier</key>        <string>com.facu.grabador-llamadas</string>
    <key>CFBundleExecutable</key>        <string>GrabadorLlamadas</string>
    <key>CFBundlePackageType</key>       <string>APPL</string>
    <key>CFBundleShortVersionString</key><string>1.0</string>
    <key>CFBundleVersion</key>           <string>1</string>
    <key>LSMinimumSystemVersion</key>    <string>15.0</string>
    <key>LSUIElement</key>               <true/>
    <key>NSMicrophoneUsageDescription</key>
    <string>Para grabar tu voz junto con el audio de la llamada.</string>
    <key>NSHumanReadableCopyright</key>  <string>Uso personal</string>
</dict>
</plist>
PLIST

# Firmar con una identidad real (no ad-hoc) es lo que hace que los permisos de macOS
# sobrevivan a los rebuilds: el designated requirement queda atado al Team ID y no al
# hash del binario, que cambia en cada compilación. Sin identidad caemos a ad-hoc y
# habrá que reconceder los permisos cada vez.
IDENTIDAD=$(security find-identity -v -p codesigning 2>/dev/null \
  | grep -oE '"(Developer ID Application|Apple Development)[^"]*"' | head -1 | tr -d '"')
if [[ -n "$IDENTIDAD" ]]; then
  echo "--- firmando con: $IDENTIDAD"
else
  IDENTIDAD="-"
  echo "--- firmando ad-hoc (sin identidad de firma: los permisos se van a resetear)"
fi
codesign --force --sign "$IDENTIDAD" --timestamp=none "$APP/Contents/MacOS/GrabadorLlamadas"
codesign --force --sign "$IDENTIDAD" --timestamp=none "$APP"
codesign --verify --verbose "$APP" 2>&1 | sed 's/^/    /'
echo "--- designated requirement (si no aparece cdhash, los permisos persisten)"
codesign -d --requirements - "$APP" 2>&1 | grep designated | sed 's/^/    /'

echo
echo "=== listo: $APP"
