# Gotchas & Past Bugs

1. **GattCallback parameter naming**: The `onServicesDiscovered` lambda was named the same as the override method, causing infinite recursion (StackOverflowError). Renamed to `onServicesDiscoveredCallback`.

2. **Notification channel caching**: Android permanently caches channel settings. `deleteNotificationChannel()` + recreate with same ID does NOT reset vibration/importance. Must use new channel IDs (versioned).

3. **getBondedIPhone() device name**: The bonded iPhone may appear as "AncsBrid" (truncated) instead of "iPhone". Match multiple name patterns.

4. **iOS entitlements**: `com.apple.developer.bluetooth.peripheral` requires a paid Apple Developer account with proper provisioning. Can be removed — ANCS works without the companion app.

5. **Wear OS full-screen intent**: `setFullScreenIntent()` alone doesn't reliably launch activities on Wear OS. Also call `startActivity()` directly from the service.

6. **macOS `find` commands**: Avoid `find ~` on the home directory — triggers macOS privacy permission dialogs for Music, Desktop, Documents, etc.

7. **`setNotificationSilent()` kills heads-up overlays**: On Wear OS, calling `setNotificationSilent()` on a notification sets `sound=null` which prevents heads-up/overlay display even with IMPORTANCE_HIGH channels. Never use it — let channel settings handle sound, use direct Vibrator API for haptics. The one deliberate exception is the "call in progress" ongoing-activity notification (`showAsOngoingCall` in `AncsService`, ANCS category 12): the call was just answered on the iPhone, so no heads-up is wanted there.

8. **`USE_FULL_SCREEN_INTENT` permission**: On Android 14+ (API 34), this is a special app-op that must be explicitly granted: `adb shell appops set <pkg> USE_FULL_SCREEN_INTENT allow`. Without it, full-screen intents are silently rejected.

9. **Telecom self-managed ConnectionService**: Self-managed calls do NOT use the system's InCallService UI. The app must handle its own call UI. Only `CallProvider` connections (like the native dialer) get the system call screen. Our self-managed connection still gets priority over the charging screen though.

10. **GATT writes trigger system haptics**: During attribute fetching, GATT characteristic writes trigger system haptic feedback on Wear OS. This caused constant vibration on reconnect when pre-existing notifications triggered attribute fetches. Fixed by skipping pre-existing notifications at NS event level — no attribute fetch = no GATT writes = no haptics.

11. **Notification channel sound for overlays**: Channels must have a sound set (even the default `notification_sound`) for heads-up overlays to trigger. Channels with `setSound(null, null)` won't show overlays regardless of importance level.

12. **Double ANCS subscription on rediscovery**: When `discoverServices()` is called again (e.g., to find the companion service), the `onServicesDiscovered` callback must check if ANCS is already subscribed to avoid re-subscribing and resetting the session.

13. **Android auto-grouping silences notifications**: When multiple notifications are posted from the same app, Android auto-groups them and applies `GROUP_ALERT_SUMMARY`, adding the `SILENT` flag to all child notifications. This kills overlays, vibration, and sound. Fix: each notification must have a unique group key (`ancs_{uid}`) to prevent auto-grouping.

14. **Samsung One UI Watch overlay needs MessagingStyle**: Samsung's heads-up overlay only shows message body for `MessagingStyle` notifications. `BigTextStyle` shows content in the notification list but NOT in the overlay popup. Always use `MessagingStyle` for message-type notifications.

15. **Multi-watch ANCS prioritization**: When multiple watches are bonded to the same iPhone, ANCS uses last-in-first-get — the watch that subscribed to Notification Source most recently receives events. Only one watch active at a time.

16. **ANCS doesn't send REMOVE when call is answered**: When an incoming call is answered on iPhone, ANCS sends a MODIFIED event (EventID=1), not REMOVED. REMOVED only comes when the call fully ends. The call overlay must handle MODIFIED to transition to "Active on iPhone" state, otherwise it stays showing "Incoming Call" for the entire call duration.

17. **Telecom is optional on Wear OS**: Some watches (OnePlus Watch 2) don't ship `android.software.telecom`; `registerPhoneAccount` throws `UnsupportedOperationException` and crashed the service on start. Guard with `hasSystemFeature(FEATURE_TELECOM)`; calls fall back to `IncomingCallActivity` + CallStyle notification.

18. **A Bluetooth restart leaves a dead `BluetoothGatt` with no callback**: Toggle, stack crash or OTA reboot kills every GATT client without `onConnectionStateChange`, so state stayed `Connecting` and `reconnect()` skipped as "already connecting". Listen to `ACTION_STATE_CHANGED`: reset on TURNING_OFF/OFF, reconnect on ON (falling back to the bonded iPhone, since a service started with Bluetooth off never set a target).

19. **ANCS attribute tuples split anywhere across GATT packets**: The parser must not start a tuple until ID + 2-byte length are buffered. JVM unit tests need `unitTests.isReturnDefaultValues = true`, or `android.util.Log` throws and every parser test fails before asserting (this hid the bug).

20. **A slow search started as Bluetooth comes on can go deaf**: `connectGatt(autoConnect=true)` right after `STATE_ON` stayed in `Connecting` for minutes next to the iPhone (Watch 4), and that state blocks every later attempt. Wait 1.5 s, try directly, and renew searches that last too long (`SearchRenewal`).

21. **Compile after the background dexopt job, not during it**: The job cleans up with the package list from its start, so it deletes the compiled code of an app installed meanwhile (`status=run-from-apk`). Check with `dumpsys package dexopt`.

22. **"Connected" with dead tools**: After a quick reconnect iOS may never report `didUnsubscribe`, so the iPhone kept the old tools session and `ToolSession` silently refused every new HELLO: routes, weather and calendar waited forever while ANCS and health worked. A HELLO with a new ID from the connected watch now starts over, and the same ID only repeats STATE. The Find page shows "Waiting for iPhone" in that state.

23. **A Galaxy Watch hides `ambient_tilt_to_wake` from apps**: Reading it throws `SecurityException` even with `WRITE_SECURE_SETTINGS`, while writing works; the emulator allows both, so its test passed while the watch did nothing. `WristWake` counts an unreadable value as on, and keeps its own note of having turned it off.

24. **Satellite squares did not fit in the link**: At 440 pixels no JPEG quality got under `maxBytes`, so every one was dropped (0 bytes) and the watch showed no streets. `RouteStreets.fitting` now also lowers the size. Test with noise, not with flat colours.

25. **Texts fixed at start stay in the old language**: An enum or a `val` built with `say(...)` keeps the language of the moment the class loaded, so the home buttons stayed in English on a Spanish watch. Keep the `R.string` id and read it each time (`get()`).

26. **Two HOME presses open the app list**: On the watch face, HOME opens the launcher, so an emulator check that presses it "to be sure" swipes through apps instead of notifications. `watch_face()` in `run.py` looks before going on.

27. **The text of a notification can come after its removal**: ANCS gives the attributes a moment after the event. A call that ended in under a second rang again by itself, because its name arrived when it was already gone and nothing would remove it. `Removals` remembers what left lately, and those are neither asked for nor shown.
