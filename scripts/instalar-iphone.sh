#!/bin/bash
# Compila firmada la versión optimizada (Release) e instala WearBridge en el iPhone conectado por cable. Necesita ios-app/Config/Local.xcconfig.
set -uo pipefail
cd "$(dirname "$0")/../ios-app"
[ -f Config/Local.xcconfig ] || { echo "Falta Config/Local.xcconfig (copia Local.xcconfig.example)"; exit 1; }
[ "$(df -g . | awk 'END{print $4}')" -ge 5 ] || { echo "Menos de 5 GB libres"; exit 1; }
D="$HOME/Library/Developer/Xcode/DerivedData/WearBridge-instalar"; mkdir -p "$D"; LOG="$D/instalar.log"
J="$(mktemp)"; xcrun devicectl list devices --json-output "$J" >/dev/null 2>&1
read -r CORE UDID < <(python3 -I -c "
import json,sys
for d in json.load(open(sys.argv[1]))['result']['devices']:
    h=d.get('hardwareProperties',{})
    if h.get('deviceType')=='iPhone' and h.get('reality')=='physical': print(d['identifier'],h['udid']); break" "$J")
rm -f "$J"
[ -n "${UDID:-}" ] || { echo "No veo el iPhone: conecta el cable y desbloquéalo"; exit 1; }
echo "Compilando..."
xcodebuild build -project AncsBridge.xcodeproj -scheme AncsBridge -configuration Release -destination "id=$UDID" \
  -derivedDataPath "$D" -allowProvisioningUpdates > "$LOG" 2>&1 || { grep "error:" "$LOG" | sort -u | head; echo "Registro: $LOG"; exit 1; }
xcrun devicectl device install app --device "$CORE" "$D/Build/Products/Release-iphoneos/AncsBridge.app" >> "$LOG" 2>&1 \
  && echo "Instalada en el iPhone" || { tail -3 "$LOG"; exit 1; }
