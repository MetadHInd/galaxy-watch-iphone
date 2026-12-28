# Companion tools v1

Optional B7 (`A0E3D5B7-4C6F-4E8A-9B2D-7F1E3A5C8D0B`) on companion service B1. Encrypted write with response from watch, encrypted notifications from iPhone to that subscriber only. Independent of B5/B6 and their compatibility rules. One watch at a time. No subscription, different version or missing capabilities disables tools only.

Each frame is 6–20 bytes: version 1, opcode, request ID (nonzero unsigned 32-bit little-endian), payload. Decimal codes below. Watch starts with HELLO using a random ID shown on both devices for trust confirmation. Each subsequent watch command increments the ID. No replay across connections. A HELLO with another ID from the connected watch starts a new session, as iOS may not report the end of the old one; the same ID again only repeats STATE. The watch repeats an unanswered HELLO. Phone responds with capabilities on HELLO and on changes. ATT completion is transport only. No automatic retry of a timed-out command. Reject old/duplicate command IDs within the session, including while capture is pending.

| Code | Direction | Payload |
|---|---|---|
| 1 HELLO | watch → phone | empty |
| 2 STATE | phone → watch | one mask byte: 1 trusted, 2 camera allowed, 4 camera ready, 8 ring allowed, 16 contacts allowed. ID = HELLO ID. Untrusted mask = 0. |
| 3 RESULT | either | original request ID, one byte: 0 completed, 1 denied, 2 unavailable, 3 failed, 4 cancelled |
| 4 CAPTURE | watch → phone | delay seconds (0,3,10), count (1,3). Success only after Photos save. |
| 5 FLIP, 6 CANCEL | watch → phone | empty |
| 7 RING, 8 STOP | either | empty. Stop both local and remote alerts; 30 s maximum on the watch, 180 s on the iPhone, which rings with a system alarm when allowed and sends STOP when it is stopped there. |
| 9 CONTACT | phone → watch | index byte starting at 0, total chunk count (1–16), 1–12 bytes of UTF-8 `name` + NUL + `number`, same ID throughout. Append one selected contact after full validated reassembly. |
| 10 CLEAR | phone → watch | empty. Clear all shared contacts. |
| 16 CAMERA_STATE | phone → watch | HELLO ID. Three bytes: flags (1 video enabled for this preview, 2 recording, 4 photo flash supported, 8 flash on, 16 busy), maximum zoom (1–5), current zoom (1–maximum). |
| 17 COUNTDOWN | phone → watch | Outstanding CAPTURE ID. Remaining seconds (one byte, 0–10). Zero ends the countdown. |
| 18 ZOOM | watch → phone | One byte: integer factor 1–5, bounded by the current lens. |
| 19 FLASH | watch → phone | One byte: 0 off, 1 on for still photos. |
| 20 VIDEO_START | watch → phone | Empty. Requires visible preview, camera grant and separate opt-in on the phone. Silent recording, up to 60 seconds. |
| 21 VIDEO_STOP | watch → phone | Empty. Finalize recording and save to Photos. |
| 22 BOOK_START | phone → watch | Whole address book: CRC-32 u32, byte count u32 (at most 512 KiB). Needs trust and the contacts grant. RESULT completed = the watch already has this book; unavailable = send the data. |
| 23 BOOK_DATA | phone → watch | BOOK_START ID. Sequence u16 from 0, then the next bytes. Over 20 bytes: up to 512, bounded by the link. Content: `name` NUL `number` LF for each number, UTF-8, at most 5000. The phone sends up to the next multiple of 16 pieces and waits for BOOK_NEXT. Extra bytes or a wrong checksum rejects the transfer (RESULT failed) and keeps the previous book. Other frames may go in between. |
| 25 BOOK_NEXT | watch → phone | BOOK_START ID, sequence u16 of the next piece wanted. Sent at each multiple of 16 and once when a piece is missing: Android drops notifications that arrive in a flood. |
| 26 TEMPERATURE | watch → phone | HELLO ID, i16 tenths of a degree Celsius from the watch's battery sensor (-40 to 100). Needs no trust. Sent on connection and after a change of one degree. It is not body temperature. |
| 24 ROUTE | phone → watch | Mode u8 (0 drive, 1 walk, 2 bicycle), latitude i32, longitude i32 in 1e-7 degrees. Needs trust. The watch shows an alert that opens Google Maps. RESULT unavailable = no Google Maps. |
| 27 INFO_ASK | watch → phone | HELLO ID, kind u8: 1 weather, 2 calendar. |
| 28 WEATHER | phone → watch | HELLO ID, status u8 (0 ready, 1 not set, 2 not allowed, 3 failed). When ready: flags u8 (1 day, 2 °F), epoch u32 s, temperature i16 tenths °C, code u8 (WMO), elevation i16 m, ground pressure u16 tenths hPa, hour count u8 and hours (hour u8, °C i8, code u8, rain u8), day count u8 and days (weekday u8, high i8, low i8, code u8, rain u8), place UTF-8 up to 40 bytes. Needs no trust. Up to 512 bytes. |
| 29 AGENDA | phone → watch | HELLO ID, status as above, count u8, items (kind u8, start u32 s, title length u8, title up to 40 bytes). Needs trust. Up to 512 bytes. |
| 30 ALTITUDE | watch → phone | HELLO ID, i16 metres. Sent by older watches; now the phone works it out from PRESSURE. |
| 31 PHOTO_ASK | watch → phone | HELLO ID, u32 key: CRC-32 of `name` NUL `number`. |
| 32 PHOTO | phone → watch | HELLO ID, key u32, piece u8, count u8 (0 = no photo, 16 at most), bytes. Needs trust. Up to 512 bytes. |
| 33 GUIDE | phone → watch | HELLO ID, flags u8 (1 arrived, 2 rerouting, 4 miles, 8 the turn is near, 16 turn now), turn u8 (0 straight, 1 slight left, 2 left, 3 sharp left, 4 U-turn, 5 slight right, 6 right, 7 sharp right, 8 arrive), metres to the turn u32, metres left u32, seconds left u32, heading u16 degrees, map square key u32 (0 = none), its middle from here (east i16, north i16) and side u16 in metres, the direction its upper side looks u16 degrees, speed u8 in m/s, point count u8 (80 at most, the real corners of the path), points ahead (east i16, north i16, metres from here), instruction UTF-8 up to 80 bytes. Needs trust. Only the newest one waits to be sent. Up to 512 bytes. |
| 34 GUIDE_END | either | HELLO ID, empty. From the watch it asks the phone to stop; from the phone the trip is over. |
| 35 GUIDE_VIEW | watch → phone | HELLO ID, u8: 0 the route is not on the screen, 1 to 4 it is, at that level of map (1 usual, 2 three times wider, 3 ten times wider, 4 very close). Then, optional: u8 1 for satellite, and where the wrist moved the map (east i16, north i16, metres from here). While it is, the phone sends GUIDE each second. While it is not, only when the turn changes, gets near (12 s away, 200 m at least, or 40 m on foot) or is now (6 s away, 50 m at least, or 15 m on foot), and otherwise every 30 s, or 5 s near a turn. |
| 36 MAP_ASK | watch → phone | HELLO ID, key u32 of the square named in GUIDE or of one further along the route. One at a time, also with the screen off, until the watch has the whole route. |
| 37 MAP_TILE | phone → watch | Same layout as PHOTO: a JPEG of the streets, 440 x 440, up to 48 pieces, light or dark by the iPhone's hour, turned as GUIDE says. Squares of a route have consecutive keys: the watch asks for all of them ahead (300 at most) and keeps them in memory until the trip ends. Count 0: not drawn yet, or past the end. Needs trust. |
| 38 CHARGE | watch → phone | HELLO ID, state u8 (0 off the charger, 1 charging, 2 full), minutes to 100 % u16 (0xFFFF unknown). Sent when it changes by 3 minutes. Needs no trust. |
| 39 PRESSURE | both | HELLO ID. Empty from the phone: asks for a reading. From the watch: u16 tenths of hPa where it is, i16 tenths of hPa in three hours (-32768 unknown, before two hours of readings). Sent at most every 30 minutes with the screen off, only when the watch is awake already, and while a screen shows it if it moved 0.2 hPa. Needs no trust. |
| 40 WEATHER_MORE | phone → watch | HELLO ID, right after WEATHER, 33 bytes: epoch u32 s of its forecast, flags u8 (1 miles and inches), feels like i16 tenths °C, humidity u8 %, dew point i16 tenths °C, wind and gusts u16 tenths km/h, wind from u16 degrees, UV now and highest today u8 tenths, visibility u16 tens of m, sea-level pressure u16 tenths hPa, rain of the last and next 24 h u16 tenths mm, sunrise and sunset u16 minutes of the day, moon u8 (0 new, 128 full), US air quality index u16. Unknown is all ones, or -32768 for the signed ones. Needs no trust. |
| 41 HEADPHONES | both | HELLO ID. Empty from the watch when a call rings. From the phone, u8: 1 its sound goes to headphones (wired or Bluetooth; a Bluetooth speaker or car also counts), 0 it does not. With 1, answering on the watch answers on the iPhone and the hands-free channel stays closed. Needs trust. An older app rejects it and the watch takes the call as before. |
| 42 VOICE_START | watch → phone | HELLO ID, `number u8, seconds u16, size u32, CRC32 u32, app SOH sender`. A reply recorded on the watch: AAC in MP4, 120 s and 600 KB at most. `app` as in B3 |
| 43 VOICE_DATA | watch → phone | HELLO ID, `number u8, offset u32, bytes`, in order, each written with response and never longer than the link takes. A piece out of place drops the audio |
| 44 VOICE_RESULT | phone → watch | HELLO ID, `number u8, code u8`: 0 the user will see it, 1 alerts are off on the iPhone, 2 broken |
| 45 SHARE_START | phone → watch | HELLO ID, `number u8, kind u8 (0 audio, 1 picture), size u32, CRC32 u32`, 2 MB at most |
| 46 SHARE_DATA | phone → watch | HELLO ID, `number u8, offset u32, bytes` |
| 47 SHARE_NEXT | watch → phone | HELLO ID, `number u8, offset u32`: send 16 more pieces from here. The whole size means done, 0xFFFFFFFF refused. Said again after 3 s without a piece, 5 times at most |
| 126 RESYNC | phone → watch | empty, ID 1. A restored iPhone peripheral requests a fresh HELLO. Drop old grants, commands and contacts before starting over. |

Clear transfers and contacts on disconnect, revoke or new session. Only selected contacts, in memory; no inferred caller identity. No health grants required. Synthetic fixture: capture after 3 seconds, burst of 3, ID 0x12345678 = `01 04 78 56 34 12 03 03`; success = `01 03 78 56 34 12 00`.

### Optional camera controls

The original STATE mask remains unchanged. A trusted, camera-ready session enables additional controls only after CAMERA_STATE with the matching HELLO ID. Legacy watches can ignore the new frames. Example: a video-enabled rear camera with flash available, 5× maximum and 2× selected, HELLO ID 1: `01 10 01 00 00 00 05 05 02`. Countdown ticks and camera state are replaceable during backpressure.

Recording status comes from the iPhone. The VIDEO_START result is deferred until the clip finishes. A watch VIDEO_STOP has its own result for the same save. Neither command may report completed before Photos confirms the save. The watch allows 90 seconds for START and the usual 20 seconds for STOP. A timeout leaves the outcome unknown. No audio is captured. Losing the visible session cancels unsubmitted work. A save already submitted to Photos can finish after closing.

### Whole address book

Off until the user turns on Share all contacts, and off again for a newly trusted watch. The watch keeps it in memory only, across lost links, and drops it on CLEAR, on losing trust or the grant, and when the app stops.

### Message replies (B3)

A reply to a Messages or WhatsApp alert is written to B3 as `SOH app SOH sender SOH text`, at most 512 bytes, with app `sms`, `wa` or `wb`. The leading SOH tells it from a call's `name|reply`. iOS lets no app send a message by itself: the iPhone opens the chat with the text written, at once in the foreground or after a tap on a generic alert. The recipient is filled in only when Contacts gives exactly one number for that sender.

### Voice replies and shared files

The iPhone keeps a recorded reply in its temporary folder, encrypted by iOS, under a random name, until it is shared or for a day. iOS lets no app send it: tapping the alert opens the share sheet and the user picks the chat. An audio or picture opened with WearBridge from another app goes to the watch; the copy iOS leaves in the inbox is deleted at once and the watch keeps it in memory only. ANCS never carries audio or pictures.

### Selecting a watch

The iPhone routes B5/B6, B7, quick replies and optional live call state through one selected `CBCentral.identifier`. Scanned peripheral names and discovery IDs do not establish this identity. Selection survives link loss and restoration. A standby B7 HELLO can supply a temporary match code only. Selecting its watch does not confirm trust. Confirmed trust and grants persist independently for each central, and live call state defaults to off for each watch.

Switching clears pending notifications on the BLE channels, contact transfers, camera and ring sessions and display state. A new Tools HELLO is requested with RESYNC. Reconnect from the selected watch for a fresh health HELLO. Removing a watch clears local permissions and its installation caches. Remote CLEAR, STATE and trigger replacement are best effort; no remote wipe is implied. System Bluetooth pairing and ANCS remain under OS control.

## Failure handling and device acceptance

- Compare the decimal HELLO ID on the watch and iPhone before trusting the current subscriber. A second subscriber cannot issue commands on that session. Revoking contact permission must discard queued chunks and the watch list. The phone lists contacts only after a matching successful RESULT. Test a denied grant, lost last chunk and disconnect during transfer using synthetic contacts.
- Watch drops unsent B7 writes after five seconds or a session change. After 20 seconds without a result the watch reports an unknown outcome. Check Photos before initiating a new capture. A stalled B7 write or subscription disables tools until reconnect; late B7 callbacks must leave other operations alone. An underlying Bluetooth stack stall can still trigger the existing link watchdog.
- With music, notifications and health active, verify B7 absent, subscription rejected, delayed writes and restored peripheral state. RESYNC (`01 7e 01 00 00 00`) clears transient watch state and generates a new HELLO without replay. Check that an old or duplicated shutter request never creates a second burst.
- Verify no capture when preview is closed, permission denied, iPhone locked, or during backgrounding. Confirm 0/3/10-second single and three-photo captures in Photos; check that cancellation stops future shots. An already submitted save may finish.
- Test ring and stop in both directions, disconnect and 30-second limit. A background iPhone uses a local notification. A successful schedule cannot guarantee an audible alert under Focus or Silent mode.
- Verify watch Tile, complication, per-app filtering and session history cleanup. Watch swipe is local. Confirm only explicitly selected ANCS actions affect the phone. Check Live Activity start/stop, five-minute stale indication and navigation to Tools on supported iPhones.
