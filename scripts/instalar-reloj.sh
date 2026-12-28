#!/bin/bash
# Prueba, compila e instala WearBridge en el reloj, conservando sus datos.
# Antes: en el reloj, Opciones de desarrollador > Depuración inalámbrica, y: adb connect IP:PUERTO
set -uo pipefail
cd "$(dirname "$0")/.."
export JAVA_HOME="$(/usr/libexec/java_home -v 17)" ANDROID_HOME="${ANDROID_HOME:-$HOME/Library/Android/sdk}"
ADB="$ANDROID_HOME/platform-tools/adb"; P=com.wearos.ancsbridge
W="$("$ADB" devices | awk '/\tdevice$/ && $1 !~ /^emulator/ {print $1; exit}')"
[ -n "$W" ] || { echo "No veo el reloj: adb connect IP:PUERTO"; exit 1; }
(cd wearos-app && ./gradlew -q testDebugUnitTest assembleWatch) || exit 1
"$ADB" -s "$W" push wearos-app/app/build/outputs/apk/watch/app-watch.apk /data/local/tmp/wb.apk >/dev/null || exit 1
"$ADB" -s "$W" shell "pm install -r /data/local/tmp/wb.apk; rm /data/local/tmp/wb.apk
# Compilada entera: gasta menos procesador que si Android la interpreta
cmd package compile -m speed -f $P
appops set $P USE_FULL_SCREEN_INTENT allow
# Solo para que levantar la muñeca descanse durante una ruta
pm grant $P android.permission.WRITE_SECURE_SETTINGS
B='Landroid/bluetooth/BluetoothHeadsetClient;->'; A='(Landroid/bluetooth/BluetoothDevice;)Z'
# Solo abrir y cerrar el canal de llamadas. Se deshace con: settings delete global hidden_api_blacklist_exemptions
[ \"\$(settings get global hidden_api_blacklist_exemptions)\" = null ] && settings put global hidden_api_blacklist_exemptions \"\${B}connect\$A,\${B}disconnect\$A\"
settings get global hidden_api_blacklist_exemptions | grep -q HeadsetClient && echo 'Canal de llamadas permitido' || echo 'AVISO: el canal de llamadas no quedó permitido'
am start -n $P/.ui.MainActivity >/dev/null" </dev/null
