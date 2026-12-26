# Emulator end-to-end check

Runs the real watch app on a Wear OS emulator against a virtual iPhone, through the emulator's virtual Bluetooth. It covers pairing, notifications, calls, quick reply, music, health transfer, the address book, routes, reconnection, a restarted iPhone app, a killed process and a reboot. All content is synthetic.

It does not replace a physical test: radio range, sensors, vibration, battery use and iOS behavior are not covered. The virtual iPhone follows the protocol documents, so it can only be as accurate as they are.

## Requirements

- Android SDK with a Wear OS 36 image: `system-images;android-36;android-wear-signed;arm64-v8a`
- Python 3.11 or later with `bumble` and `grpcio` (tested with bumble 0.0.236)
- A debug APK

## Run

Start the emulator from factory state, because an old pairing cannot be reused:

```bash
emulator -avd <wear avd> -port 5584 -no-window -no-audio -no-snapshot -wipe-data
```

Wait for the boot to finish, then:

```bash
python scripts/emulator-e2e/run.py emulator-5584 wearos-app/app/build/outputs/apk/debug/app-debug.apk
```

It takes about four minutes and exits with 1 if a check fails. The script clears the app's data and reboots its target, so it refuses to run on anything that is not an emulator. Logs stay in the work directory printed at the end.
