# Use a Samsung Galaxy Watch with an iPhone

**WearBridge**: Wear OS and iOS apps for notifications, calls, music, maps and Apple Health.

[![CI](https://github.com/MetadHInd/galaxy-watch-iphone/actions/workflows/ci.yml/badge.svg)](https://github.com/MetadHInd/galaxy-watch-iphone/actions/workflows/ci.yml)
[![License: MIT](https://img.shields.io/badge/license-MIT-0EAFA6.svg)](LICENSE)

**English** · [Español](README.es.md)

<img src="docs/media/hero.svg" alt="An iPhone and a round watch exchange data over Bluetooth. A message, a call, a route and the heart rate appear on both in turn." width="100%">

Samsung does not support the Galaxy Watch 4 and later with an iPhone. WearBridge is **two apps that talk over Bluetooth**,
one on the watch and one on the iPhone, and they bring back what is lost: notifications, calls, music, routes with a live map,
weather, contacts, calendar, and your steps, heart rate and sleep in Apple Health.

- **The watch stays stock.** No root and no firmware change.
- **The watch app has no internet permission.** The iPhone fetches maps and weather and sends them over an encrypted link.
- **No account, no server, no subscription.** You build it and install it yourself.

Developed on a Galaxy Watch 4 (One UI Watch 6) and an iPhone 11. It builds on [WearBridge](https://github.com/jjspscl/WearBridge); see [Credits](#credits).

## What it does

<table>
  <tr>
    <td align="center" valign="top" width="33%"><img src="docs/media/messages.svg" alt="Messages arriving one after another" width="180"><br><b>Messages</b><br><sub>One alert per chat, with the whole conversation inside. Reply by dictating, typing or recording audio, then tap Send on the iPhone.</sub></td>
    <td align="center" valign="top" width="33%"><img src="docs/media/calls.svg" alt="A call ringing" width="180"><br><b>Calls</b><br><sub>Answer and talk through the watch. The audio channel opens only while a call lasts, to save battery.</sub></td>
    <td align="center" valign="top" width="33%"><img src="docs/media/routes.svg" alt="An arrow following a route" width="180"><br><b>Routes</b><br><sub>Streets, turns and a live arrow. One buzz means right, two mean left. Drag, zoom, satellite view and a mode for gloves.</sub></td>
  </tr>
  <tr>
    <td align="center" valign="top"><img src="docs/media/health.svg" alt="A beating heart and a pulse line" width="180"><br><b>Health</b><br><sub>Steps, heart rate, floors, distance and sleep times go to Apple Health. The iPhone confirms every record it saves.</sub></td>
    <td align="center" valign="top"><img src="docs/media/weather.svg" alt="Sun, cloud and rain" width="180"><br><b>Weather and day</b><br><sub>24 hours and 10 days of forecast, air quality, sun and moon, pressure from the watch's barometer, and your next events.</sub></td>
    <td align="center" valign="top"><img src="docs/media/find.svg" alt="A phone ringing so you can find it" width="180"><br><b>Find the iPhone</b><br><sub>It rings for up to 3 minutes, also in silent mode. Stop it from either device.</sub></td>
  </tr>
</table>

It also controls music, shows all your contacts, opens audio and pictures you share from the iPhone, and speaks English and Spanish.

### What has been tried

This is a personal project, so here is what ran on real devices and what has only passed its tests.

| Feature | State |
|---|---|
| Pairing, reconnection, notification text | Works on the real watch and iPhone |
| Answering a cellular call on the watch | Works on the real watch and iPhone |
| Health records sent and confirmed | Works on the real watch and iPhone; a full day and night not yet checked in Apple Health |
| Map and search on the iPhone, weather on the watch | Works on the real watch and iPhone |
| Route on the watch | One real trip with an earlier version; the current one only at home |
| Calling from the watch, replying to messages, calendar | Built and tested in code, not yet tried in real use |
| Chats, voice replies, sharing, new weather, Find with an alarm | Installed on both devices, not yet tried in real use |
| Music, contacts | Tried with simulated data |

## How it works

<img src="docs/media/link.svg" alt="Five lanes between the iPhone and the watch. Notifications and calls go to the watch. Music, routes, weather, contacts and voice go both ways. Steps, heart rate and sleep go to the iPhone. Call audio goes both ways, only during a call." width="100%">

- **ANCS and AMS** are Apple services that iOS offers to any paired accessory. Notifications and music work even with the iPhone app closed.
- **B2 to B7** are the project's own encrypted channels, published by the iPhone app.
- **Hands-free** is classic Bluetooth. The watch opens it when a call rings and closes it when the call ends.

The exact messages are in the [tools protocol](docs/companion-protocol.md) and the [health protocol](docs/health/health-ble-protocol.md).

## Requirements

- A watch with Wear OS 4 or later (API 33+) that has already been set up. A Galaxy Watch needs an Android phone for that first setup.
- An iPhone with iOS 26 or later.
- A Mac with Xcode, JDK 17, Python 3 and the Android SDK (platform 36).
- An Apple developer team that can sign HealthKit and App Groups.

## Install

```bash
git clone https://github.com/MetadHInd/galaxy-watch-iphone.git
cd galaxy-watch-iphone
cp ios-app/Config/Local.xcconfig.example ios-app/Config/Local.xcconfig   # your team and bundle ID
```

`Local.xcconfig` is ignored by Git. Google Maps keys are optional; without them the app uses Apple's map and search.

**iPhone**, connected by cable and unlocked:

```bash
bash scripts/instalar-iphone.sh
```

**Watch**, with *Developer options → Wireless debugging* on:

```bash
adb pair WATCH_IP:PAIRING_PORT
adb connect WATCH_IP:CONNECTION_PORT
bash scripts/instalar-reloj.sh
```

Both scripts install the optimized build and keep your data. Then open WearBridge on both devices, pair from the watch, and compare the code shown on each screen. Turn wireless debugging off when you finish.

### Calls on the watch

Android hides from apps the two functions that open and close the hands-free channel. The watch script allows **only those two**, and also grants `WRITE_SECURE_SETTINGS`, used to rest the raise-to-wake gesture during a route. To undo both:

```bash
adb shell settings delete global hidden_api_blacklist_exemptions
adb shell pm revoke com.wearos.ancsbridge android.permission.WRITE_SECURE_SETTINGS
```

## Limits

- iOS does not let an app send messages for you, so a reply ends with your tap on the iPhone.
- Notifications carry text only. Pictures and audio reach the watch when you share them to WearBridge.
- WhatsApp calls stay on the iPhone.
- Sleep has no stages: on a Galaxy Watch, Samsung computes them on an Android phone.
- No ECG, blood pressure or payments.
- It uses internal Android functions, so a system update can break calls.

This is not a medical device.

## Privacy

- Notification, call and song contents are never written to logs or disk. A test watches for it.
- The encrypted link is confirmed by comparing a code on both devices.
- The iPhone contacts Apple for routes, Google for the map and search if you add keys, and Open-Meteo for the weather, with your position rounded to 1 km.

## Tests

```bash
python3 scripts/check.py      # offline checks
bash scripts/test-mac.sh      # watch and iPhone suites
```

There is also an [end-to-end run](scripts/emulator-e2e/) of the watch app in an emulator against a virtual iPhone.

## Project layout

| Folder | What is there |
|---|---|
| `wearos-app/` | Watch app: Kotlin and Jetpack Compose |
| `ios-app/` | iPhone app and widget: Swift and SwiftUI |
| `docs/` | [Manual](docs/manual.md) and protocols |
| `scripts/` | Checks, installation and the emulator run |

## Credits

Based on [WearBridge](https://github.com/k97/WearBridge) by Karthik Rajendran and its contributors, through the [jjspscl fork](https://github.com/jjspscl/WearBridge) that added Apple Health, at commit [`eee6fb7`](https://github.com/jjspscl/WearBridge/commit/eee6fb7). Their work arrives here as the first commit; the original history is in those repositories. The health bridge keeps [its own notice](docs/health/watch-bridge.LICENSE).

Not affiliated with Samsung, Apple or Google.

## License

[MIT](LICENSE)
