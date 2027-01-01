# Galaxy Watch and iPhone bridge

Personal use, no stores or TestFlight. Goal: notifications, call alerts, music and health data in Apple Health.

Base: https://github.com/jjspscl/WearBridge (MIT, keep the attribution), from commit `eee6fb7`. Its remote is `upstream`, with push disabled. Ours is `origin`, **public**: https://github.com/MetadHInd/galaxy-watch-iphone.

**Always start with `docs/personal/resumen-maestro.md`:** it is the project guide (what it does, how it works, what is verified, what is missing and in which order). When you change something it says, update it in the same change. That folder is personal: it exists only on the owner's Mac and Git ignores it.

Then, depending on the task: `docs/manual.md`, `HANDOFF.md`, `docs/health/health-ble-protocol.md`, `docs/companion-protocol.md` and the technical notes in `.claude/CLAUDE.md` and `.claude/rules/`. If `docs/manual.md` and `HANDOFF.md` disagree about physical tests, `HANDOFF.md` wins.

## Structure
- `wearos-app/`: Kotlin + Compose, minSdk 33, compileSdk 36, JDK 17.
- `ios-app/`: Swift, iOS 26 or later, project `AncsBridge.xcodeproj`, extension `WatchStatus`.
- Notifications over ANCS, music over AMS, health over our own BLE GATT service.

## Build
JDK 17 and `adb` are not the machine's defaults. Pass them per command, without changing the global configuration.

```bash
export JAVA_HOME="$(/usr/libexec/java_home -v 17)"
export ANDROID_HOME="$HOME/Library/Android/sdk"
python3 scripts/check.py
(cd wearos-app && ./gradlew testDebugUnitTest assembleDebug)
bash scripts/test-mac.sh   # all of the above plus the iOS tests in the simulator
"$ANDROID_HOME/platform-tools/adb" devices
```

The disk is usually almost full: one compiler at a time.

## Out of scope (do not try)
ECG, blood pressure, changing the firmware, root. (Call audio and replying to messages were here; the user asked for them later and they are done.)

## Rules
1. Make it work before refactoring. Do not rewrite what already works.
2. New code in hexagonal architecture: a domain with no dependency on Android, BLE or HealthKit. Migrate existing code only when it has to change.
3. TDD in parsers and sync logic.
4. Security: no INTERNET permission (check the merged manifest too), encrypted BLE link, no notification content in logs or on disk, validate the length of every BLE packet.
5. Never commit `Local.xcconfig`, the Team ID, keys or personal data: names, places, routes or real measurements. That includes test data and comments.
6. In the Apple account, do not revoke certificates or touch other apps or profiles. Use a new bundle ID.
7. Ask before pushing or deleting anything. The user has authorized installing software.
8. Call nothing working without a test on the device. Tell "it builds" from "verified".
9. Answer the user in Spanish, direct and without em dashes. What goes in the repository is in English.

## Phases (stop at the end of each one and wait for the user's OK)
0. Environment.
1. Build without devices: `check.py`, tests, debug APK, iOS in the simulator.
2. Audit: permissions, network, logs, storage and dependencies, by severity.
3. Watch: confirm Wear OS 4+ and install over wireless ADB.
4. iPhone: `Local.xcconfig`, HealthKit and App Group `group.<bundle ID>` in the app and in WatchStatus, install by cable.
5. Notifications: pair, try WhatsApp, reconnection and restart.
6. Health: heart rate and steps first, verified in Apple Health. Then sleep and workouts.
7. Stability: battery and disconnections over several days.
