#!/bin/bash
# Tests, builds and installs WearBridge on the watch, keeping its data.
# First, on the watch: Developer options > Wireless debugging. Then: adb connect IP:PORT
set -uo pipefail
cd "$(dirname "$0")/.."
export JAVA_HOME="$(/usr/libexec/java_home -v 17)" ANDROID_HOME="${ANDROID_HOME:-$HOME/Library/Android/sdk}"
ADB="$ANDROID_HOME/platform-tools/adb"; P=com.wearos.ancsbridge
W="$("$ADB" devices | awk '/\tdevice$/ && $1 !~ /^emulator/ {print $1; exit}')"
[ -n "$W" ] || { echo "No watch found: adb connect IP:PORT"; exit 1; }
(cd wearos-app && ./gradlew -q testDebugUnitTest assembleWatch) || exit 1
"$ADB" -s "$W" push wearos-app/app/build/outputs/apk/watch/app-watch.apk /data/local/tmp/wb.apk >/dev/null || exit 1
"$ADB" -s "$W" shell "pm install -r /data/local/tmp/wb.apk; rm /data/local/tmp/wb.apk
# Fully compiled: it uses less processor than when Android interprets it
cmd package compile -m speed -f $P
appops set $P USE_FULL_SCREEN_INTENT allow
# Only to rest raise-to-wake during a route
pm grant $P android.permission.WRITE_SECURE_SETTINGS
B='Landroid/bluetooth/BluetoothHeadsetClient;->'; A='(Landroid/bluetooth/BluetoothDevice;)Z'
# Only to open and close the call channel. Undo with: settings delete global hidden_api_blacklist_exemptions
[ \"\$(settings get global hidden_api_blacklist_exemptions)\" = null ] && settings put global hidden_api_blacklist_exemptions \"\${B}connect\$A,\${B}disconnect\$A\"
settings get global hidden_api_blacklist_exemptions | grep -q HeadsetClient && echo 'Call channel allowed' || echo 'WARNING: the call channel was not allowed'
am start -n $P/.ui.MainActivity >/dev/null" </dev/null
