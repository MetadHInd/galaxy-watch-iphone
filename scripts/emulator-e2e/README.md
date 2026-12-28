# Emulator end-to-end check

Runs the real watch app on a Wear OS emulator against a virtual iPhone, through the emulator's virtual Bluetooth. It covers pairing, notifications, conversations, voice replies, shared audio and pictures, calls, quick reply, music, health transfer, the address book, routes, reconnection, a restarted iPhone app, a killed process and a reboot. All content is synthetic.

It does not replace a physical test: radio range, sensors, vibration, battery use and iOS behavior are not covered. The virtual iPhone follows the protocol documents, so it can only be as accurate as they are.

## Requirements

- Android SDK with a Wear OS 36 image: `system-images;android-36;android-wear-signed;arm64-v8a`
- Python 3.11 or later with `bumble[android]` (tested with bumble 0.0.236)
- A debug or `watch` APK. Only the debug one allows the killed process check

## Run

Start the emulator from factory state, because an old pairing cannot be reused:

```bash
emulator -avd <wear avd> -port 5584 -no-window -no-audio -no-snapshot -wipe-data
```

Wait for the boot to finish, then:

```bash
python scripts/emulator-e2e/run.py emulator-5584 wearos-app/app/build/outputs/apk/debug/app-debug.apk
```

To check only a part, or to take pictures, set these before the command:

| Variable | Effect |
|---|---|
| `E2E_ONLY=chats` | Pairing and conversations |
| `E2E_ONLY=voice` | Recording a reply, shared audio and pictures, headphones |
| `E2E_ONLY=tools` | Contacts, weather, calendar and the map |
| `E2E_ONLY=tour` | A picture of every screen, with no checks |
| `E2E_LANG=es` | With `tour`, the watch in Spanish |

The whole run takes about ten minutes and exits with 1 if a check fails. The script clears the app's data and reboots its target, so it refuses to run on anything that is not an emulator. Logs stay in the work directory printed at the end.

## Failures that are not the app

- **The Mac slept:** every wait runs out. Keep the lid open and put `caffeinate -ims` before the command.
- **The emulated Bluetooth chip died:** the log shows `on_hci_timeout` and then `Fatal signal 6` in `droid.bluetooth`, and everything after it fails. Start again from factory state.
- **The Mac is busy:** with a load average near 20, the virtual radio loses pieces of the map squares and the watch asks for them again every 8 seconds. Only the map checks fail, for lack of time. Look at `uptime` and run it again with the Mac free.
