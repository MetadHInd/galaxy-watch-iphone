# Puente Galaxy Watch 4 y iPhone 11

Uso personal, sin tiendas ni TestFlight. Objetivo: notificaciones, avisos de llamada, música y datos de salud en Apple Health.

Base: https://github.com/jjspscl/WearBridge (MIT, conservar atribución), desde el commit `eee6fb7`. Su remoto se llama `upstream` y tiene el push desactivado. El nuestro es `origin`, **público**: https://github.com/MetadHInd/galaxy-watch-iphone.

**Empieza siempre por `docs/personal/resumen-maestro.md`:** es la guía del proyecto (qué hace, cómo funciona, qué está comprobado, qué falta y en qué orden). Al cambiar algo que diga ese resumen, actualízalo en el mismo cambio. Esa carpeta es personal: está solo en la Mac y Git la ignora.

Después, según la tarea: `docs/manual.md`, `HANDOFF.md`, `docs/health/health-ble-protocol.md`, `docs/companion-protocol.md` y las notas técnicas de `.claude/CLAUDE.md` y `.claude/rules/`. Si `docs/manual.md` y `HANDOFF.md` se contradicen sobre pruebas en físico, manda `HANDOFF.md`.

## Estructura
- `wearos-app/`: Kotlin + Compose, minSdk 33, compileSdk 36, JDK 17.
- `ios-app/`: Swift, iOS 26 o superior, proyecto `AncsBridge.xcodeproj`, extensión `WatchStatus`.
- Notificaciones por ANCS, música por AMS, salud por un servicio BLE GATT propio.

## Compilar
JDK 17 y `adb` no son los predeterminados de la máquina. Pásalos por comando, sin cambiar la configuración global.

```bash
export JAVA_HOME="$(/usr/libexec/java_home -v 17)"
export ANDROID_HOME="$HOME/Library/Android/sdk"
python3 scripts/check.py
(cd wearos-app && ./gradlew testDebugUnitTest assembleDebug)
bash scripts/test-mac.sh   # todo lo anterior más los tests de iOS en simulador
"$ANDROID_HOME/platform-tools/adb" devices
```

El disco suele estar casi lleno: un solo compilador a la vez.

## Fuera de alcance (no lo intentes)
ECG, presión arterial, cambiar el firmware, root. (El audio de llamadas y responder mensajes estaban aquí; el usuario los pidió después y ya están hechos.)

## Reglas
1. Haz que funcione antes de refactorizar. No reescribas lo que ya sirve.
2. Código nuevo en arquitectura hexagonal: dominio sin dependencias de Android, BLE ni HealthKit. Migra lo existente solo cuando toque modificarlo.
3. TDD en parsers y lógica de sincronización.
4. Seguridad: sin permiso INTERNET (revisa también el manifest fusionado), enlace BLE cifrado, sin contenido de notificaciones en logs ni en disco, valida longitudes de todo paquete BLE.
5. No subas `Local.xcconfig`, Team ID, llaves ni datos personales al repo: nombres, lugares, rutas o mediciones reales.
6. En la cuenta de Apple, no revoques certificados ni toques otras apps o perfiles. Usa un bundle ID nuevo.
7. Pregunta antes de hacer push o borrar algo. Instalar software está autorizado por el usuario.
8. No des nada por funcional sin una prueba en el dispositivo. Distingue "compila" de "verificado".
9. Responde en español, directo y sin rayas largas.

## Fases (detente al final de cada una y espera el OK del usuario)
0. Entorno.
1. Compilar sin dispositivos: `check.py`, tests, APK debug, iOS en simulador.
2. Auditoría: permisos, red, logs, almacenamiento y dependencias, por severidad.
3. Reloj: confirmar Wear OS 4+ e instalar por ADB inalámbrico.
4. iPhone: `Local.xcconfig`, HealthKit y App Group `group.<bundle ID>` en la app y en WatchStatus, instalar por cable.
5. Notificaciones: emparejar, probar WhatsApp, reconexión y reinicio.
6. Salud: primero pulso y pasos, verificados en Apple Health. Después sueño y entrenamientos.
7. Estabilidad: batería y desconexiones durante varios días.
