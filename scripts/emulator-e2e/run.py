#!/usr/bin/env python3
"""End-to-end check of the watch app against a virtual iPhone. See README.md.

Usage: run.py <emulator serial> <debug apk> [work dir]
Only for emulators: it reinstalls the app, clears its data and reboots the target.
"""
import json, os, re, subprocess, sys, tempfile, time

SERIAL, APK = sys.argv[1], sys.argv[2]
WORK = sys.argv[3] if len(sys.argv) > 3 else tempfile.mkdtemp(prefix='wb-e2e-')
PKG = 'com.wearos.ancsbridge'
ADB = os.path.join(os.environ.get('ANDROID_HOME', os.path.expanduser('~/Library/Android/sdk')), 'platform-tools/adb')
HERE = os.path.dirname(os.path.abspath(__file__))
CALL = {'cat': 1, 'flags': 24, 'app': 'com.apple.mobilephone', 'pos': 'Answer', 'neg': 'Decline'}
results = []


def adb(*args, timeout=40):
    try:
        return subprocess.run([ADB, '-s', SERIAL, *args], capture_output=True, text=True, errors='replace', timeout=timeout).stdout
    except subprocess.TimeoutExpired:
        return ''

def sh(cmd): return adb('shell', cmd)

def wait(fn, seconds):
    end = time.time() + seconds
    while time.time() < end:
        if fn(): return True
        time.sleep(0.4)
    return bool(fn())

def check(name, ok):
    results.append(ok); print(f"{'ok  ' if ok else 'FAIL'} {name}", flush=True)
    if not ok:
        with open(f'{WORK}/fail-{len(results)}.log', 'w') as f: f.write(adb('logcat', '-d'))

def phone(line):
    with open(f'{WORK}/cmd.txt', 'a') as f: f.write(line + '\n')

class Mark:
    """What the virtual iPhone logged from now on."""
    def __init__(self): self.at = os.path.getsize(f'{WORK}/iphone.log')
    def text(self):
        with open(f'{WORK}/iphone.log') as f: f.seek(self.at); return f.read()
    def saw(self, s, seconds=0): return wait(lambda: s in self.text(), seconds)

def notify(uid, title, message='', **extra): phone('n ' + json.dumps({'uid': uid, 't': title, 'm': message, **extra}))

def nodes(): sh('uiautomator dump /sdcard/u.xml'); return re.findall(r'<node[^>]*>', sh('cat /sdcard/u.xml'))

def on_screen(text): return any(f'"{text}"' in n for n in nodes())

def shot(name):
    with open(f'{WORK}/{name}.png', 'wb') as f: f.write(subprocess.run([ADB, '-s', SERIAL, 'exec-out', 'screencap', '-p'], capture_output=True).stdout)

def tap(text):
    for n in nodes():
        if f'text="{text}"' in n or f'content-desc="{text}"' in n:
            x1, y1, x2, y2 = map(int, re.findall(r'\d+', re.search(r'bounds="([^"]+)', n).group(1)))
            sh(f'input tap {(x1 + x2) // 2} {(y1 + y2) // 2}'); return True
    return False

def watch_face():
    """HOME goes to the face, but from the face it opens the list of apps."""
    for _ in range(3):
        sh('input keyevent KEYCODE_HOME'); time.sleep(3)
        if not (on_screen('Apps') or on_screen('List view')): return

def top(): return sh('dumpsys activity activities | grep -m1 topResumed')
def pid(): return sh(f'pidof {PKG}').strip()
def in_foreground(): return 'isForeground=true' in sh(f'dumpsys activity services {PKG}')
def debuggable(): return 'DEBUGGABLE' in sh(f'dumpsys package {PKG} | grep -m1 pkgFlags')
def crashes(): return adb('logcat', '-d', '-b', 'crash').count(f'Process: {PKG}')
def open_app():
    # The charging screen may cover the app right after a boot.
    return wait(lambda: sh(f'am start -n {PKG}/.ui.MainActivity') and PKG in top(), 15)

def shown():
    """title -> text of the mirrored notifications."""
    dump = sh('dumpsys notification --noredact'); out = {}
    for block in dump[dump.find('Notification List:'):].split('NotificationRecord(')[1:]:
        title = re.search(r'android\.title=\w+ \((.*?)\)\n', block)
        text = re.search(r'android\.bigText=\w+ \((.*?)\)\n', block) or re.search(r'android\.text=\w+ \((.*?)\)\n', block)
        if f'pkg={PKG}' in block[:200] and title: out[title.group(1)] = text.group(1) if text else ''
    return out

def visible(title): return any(title in t for t in shown())


def test_pairing():
    m = Mark(); open_app()
    wait(lambda: tap('Pair iPhone'), 15); wait(lambda: tap('Start scanning'), 10)
    asked = wait(lambda: 'PairingConsent' in top(), 15); time.sleep(1); tap('OK')
    check('pairs through its own screens', asked and m.saw('PAIRED', 15))
    check('no false scan error', not any('error' in n.lower() and 'Scan' in n for n in nodes()))
    check('subscribes and starts health', m.saw('CAPS', 25))
    return time.time()

def test_notifications():
    notify(101, 'Test Contact', '¿Vienes mañana? 🎄')
    check('notification with accents and emoji', wait(lambda: '¿Vienes mañana? 🎄' in shown().values(), 6))
    for i in range(102, 107): notify(i, f'Burst {i}', f'Body {i} ' + 'x' * 60, chunk=20)
    check('five at once, fragmented, not mixed up',
          wait(lambda: all(any(f'Burst {i}' in t and b.startswith(f'Body {i} ') for t, b in shown().items()) for i in range(102, 107)), 8))
    phone('mute 1'); notify(107, 'Unanswered'); notify(108, 'After the gap')
    check('one unanswered request does not block the next', wait(lambda: visible('After the gap'), 12) and not visible('Unanswered'))
    for junk in ('00650000000003000a', 'ffffffffff', '00'): phone('raw ' + junk)
    notify(109, 'After junk'); check('survives junk responses', wait(lambda: visible('After junk'), 6))
    phone('rm 101'); check('dismissed on iPhone, dismissed on watch', wait(lambda: not visible('Test Contact'), 5))

def chat(name):
    """One entry for each notification of a chat: how many messages it holds."""
    records = sh('dumpsys notification --noredact').split('NotificationRecord(')
    return [int(m.group(1)) if (m := re.search(r'android\.messages=\S+ \((\d+)\)', r)) else 0
            for r in records if f'pkg={PKG}' in r[:200] and re.search(rf'android\.(title|conversationTitle)=\w+ \([^\n]*{name}', r)]

def test_chats():
    notify(120, 'Chat Test', 'La primera'); wait(lambda: chat('Chat Test') == [1], 6); notify(121, 'Chat Test', 'La segunda')
    check('two messages of a chat are one notification', wait(lambda: chat('Chat Test') == [2], 8))
    phone('rm 120'); check('the one read on the iPhone leaves, the other stays', wait(lambda: chat('Chat Test') == [1] and 'La segunda' in shown().values(), 8))
    phone('rm 121'); check('the notification goes with its last message', wait(lambda: not chat('Chat Test'), 6))
    watch_face()
    for uid, name, text in ((122, 'Ana', 'Hola a todos'), (123, 'Luis', '¿A qué hora?'), (124, 'Ana', 'A las ocho')): notify(uid, name, text, s='Grupo Test')
    check('a group is one notification', wait(lambda: chat('Grupo Test') == [3], 10)); shot('chat-alert')
    text = lambda: next((r for r in sh('dumpsys notification --noredact').split('NotificationRecord(') if 'Grupo Test' in r and f'pkg={PKG}' in r[:200]), '')
    # Without a tap on it: soon after it comes, from the watch face to the notification, and up through it
    seen = ''
    time.sleep(3); sh('input swipe 225 440 225 60 200'); time.sleep(2)
    for i in range(5): seen += ''.join(nodes()); shot(f'chat-list-{i}'); sh('input swipe 225 170 225 270 800'); time.sleep(1)
    check('the notification holds them all, with their names', all(t in seen for t in ('Hola a todos', '¿A qué hora?', 'A las ocho', 'Ana', 'Luis')))
    card = re.search(r'\bid=(\d+)', text()); card = card.group(1) if card else '0'
    sh(f'am start -n {PKG}/.ui.MainActivity -a {PKG}.OPEN_CHAT --ei card {card}')
    check('the chat opens whole, with who wrote', wait(lambda: any('Luis' in n and '¿A qué hora?' in n or '"Luis"' in n for n in nodes()) and any('Hola a todos' in n for n in nodes()), 8)); shot('chat-screen')
    check('and its notification leaves', wait(lambda: not chat('Grupo Test'), 5))
    long = 'Texto largo ' * 40 + 'hasta el final'
    notify(125, 'Luis', long, s='Grupo Test'); check('a new one appears while reading, however long', wait(lambda: any('hasta el final' in n for n in nodes()) or (sh('input swipe 225 350 225 100 200') and False), 12)); shot('chat-more')
    notify(126, 'Luis', 'Texto partido ' * 60, s='Grupo Test', chunk=514)
    check('one that loses its start is asked for again', wait(lambda: any('Texto partido' in n for n in nodes()) or (sh('input swipe 225 350 225 100 200') and False), 20))
    sh('input keyevent KEYCODE_BACK'); check('once read and closed nothing is left', wait(lambda: not chat('Grupo Test'), 6))

def open_card(name):
    records = sh('dumpsys notification --noredact').split('NotificationRecord(')
    card = next((m.group(1) for r in records if name in r and (m := re.search(r'\bid=(3\d{6})', r))), '0')
    sh(f'am start -n {PKG}/.ui.MainActivity -a {PKG}.OPEN_CHAT --ei card {card}')

def sound():
    """Three seconds of a tone: Opus, as WhatsApp's, when ffmpeg is here."""
    import math, shutil, struct, wave
    wav, opus = f'{WORK}/tone.wav', f'{WORK}/tone.opus'
    with wave.open(wav, 'wb') as f:
        f.setnchannels(1); f.setsampwidth(2); f.setframerate(16_000)
        f.writeframes(b''.join(struct.pack('<h', int(9_000 * math.sin(i / 6))) for i in range(48_000)))
    if not shutil.which('ffmpeg'): return wav
    return opus if subprocess.run(['ffmpeg', '-y', '-loglevel', 'error', '-i', wav, '-c:a', 'libopus', '-b:a', '16k', opus]).returncode == 0 else wav

def test_voice():
    """A reply recorded on the watch, and an audio and a picture sent to it."""
    sh('input keyevent KEYCODE_HOME'); phone('trust 31')
    # Not there until the phone asks for it
    sh(f'pm grant {PKG} android.permission.RECORD_AUDIO')
    notify(140, 'Ana', '¿Vienes?', s='Los del barrio'); wait(lambda: visible('Los del barrio'), 8); open_card('Los del barrio')
    found = lambda: tap('Reply with audio') or (sh('input swipe 225 340 225 120 300') is None)
    check('the chat offers to reply with audio', wait(found, 20))
    check('it records', wait(lambda: on_screen('Stop'), 6)); shot('voice-record'); time.sleep(3)
    using = sh('dumpsys audio | grep -c "rec start.*ancsbridge"').strip(); tap('Stop')
    check('it stops and keeps it', wait(lambda: on_screen('Send'), 6)); shot('voice-ready')
    m = Mark(); tap('Send')
    check('the iPhone gets it whole', m.saw('VOICE whole True', 40)); check('for that chat', "for 'wa\\x01Ana'" in m.text())
    check('and the watch says so', wait(lambda: on_screen('It is on your iPhone. Tap its alert to send it.'), 8)); shot('voice-sent')
    check('no recording left on the watch', 'voice-reply' not in sh(f'run-as {PKG} ls cache 2>/dev/null'))
    print(f'note recordings seen by the system: {using}'); sh('input keyevent KEYCODE_HOME')
    m = Mark(); phone(f'share 0 2 {sound()}')
    check('an audio arrives although pieces are lost', m.saw('SHARE whole', 40) and wait(lambda: visible('From your iPhone. Tap to listen.') or 'Tap to listen' in sh('dumpsys notification --noredact'), 8))
    sh(f'am start -n {PKG}/.ui.MainActivity --es wearbridge_page shared')
    check('with its length', wait(lambda: on_screen('0:03'), 8)); shot('shared-audio')
    check('it plays', tap('Play') and wait(lambda: on_screen('Pause'), 4)); check('and ends by itself', wait(lambda: on_screen('Play'), 10))
    sh('input keyevent KEYCODE_HOME'); m = Mark(); phone('picture'); check('a picture arrives', m.saw('SHARE whole', 40))
    sh(f'am start -n {PKG}/.ui.MainActivity --es wearbridge_page shared'); check('and is shown', wait(lambda: on_screen('Picture'), 8)); shot('shared-picture')
    # Without the call permissions the sound never comes to the watch, so it has nothing to ask
    for p in ('ANSWER_PHONE_CALLS', 'READ_PHONE_STATE', 'CALL_PHONE'): sh(f'pm grant {PKG} android.permission.{p}')
    m = Mark(); phone('headphones 1'); sh('input keyevent KEYCODE_HOME'); notify(240, 'Con audífonos', **CALL)
    check('each call asks for the headphones', m.saw('HEADPHONES asked', 5)); phone('rm 240'); time.sleep(3)
    m = Mark(); phone('headphones 0'); notify(241, 'Sin audífonos', **CALL)
    check('and the next one too', m.saw('HEADPHONES asked', 5)); phone('rm 241'); time.sleep(2)
    sh(f'am start -n {PKG}/.ui.MainActivity --es wearbridge_page home'); time.sleep(1)
    check('no voice content in the log', not re.search('Los del barrio|¿Vienes', adb('logcat', '-d', f'--pid={pid()}')))

def test_calls():
    call = lambda uid, name: notify(uid, name, **CALL)
    sh('input keyevent KEYCODE_HOME'); call(200, 'Caller One')
    check('call screen with the name', wait(lambda: 'IncomingCall' in top(), 5) and wait(lambda: on_screen('Caller One'), 5))
    phone('mod 200'); check('answered on iPhone', wait(lambda: on_screen('Active on iPhone'), 6))
    phone('rm 200'); check('call screen closes', wait(lambda: 'IncomingCall' not in top(), 6))
    phone('slow 2'); call(203, 'Caller Short'); wait(lambda: 'IncomingCall' in top(), 5); phone('rm 203'); time.sleep(4)
    check('a call that ends before its name comes stays ended', 'IncomingCall' not in top() and not visible('Caller Short')); phone('slow 0')
    m = Mark(); call(201, 'Caller Two'); wait(lambda: 'IncomingCall' in top(), 5); time.sleep(1); tap('Decline')
    check('declined from the watch', m.saw('ACTION uid 201 negative', 5))
    m = Mark(); call(202, 'Caller|Three'); wait(lambda: 'IncomingCall' in top(), 5); time.sleep(1)
    tap('Quick Reply'); time.sleep(1.5); tap("Can&apos;t talk right now.") or tap("Can't talk right now.")
    check('quick reply', m.saw('QUICK REPLY "Caller/Three|', 6))

def test_music():
    m = Mark(); open_app(); time.sleep(1); sh('input keyevent KEYCODE_VOLUME_UP')
    check('volume', m.saw('MUSIC command 5', 4))
    sh('am start -n com.google.android.wearable.media.sessions/com.google.android.clockwork.media.umo.UmoActivity'); time.sleep(2.5)
    if not on_screen('Next'): print('skip system music screen not available'); return
    for label, command in (('Pause', 1), ('Next', 3), ('Previous', 4)):
        m = Mark(); tap(label); check(f'music: {label.lower()}', m.saw(f'MUSIC command {command}', 4))

def test_tools():
    phone('trust 31'); arrived = 0
    for size in (3000, 1, 900, 600):
        m = Mark(); phone(f'book {size}'); arrived += m.saw('code 0', 30); lost = m.text().count('lost')
        if lost: print(f'note book of {size} needed {lost + 1} attempts')
    check('address books of any size received', arrived == 4)
    m = Mark(); phone('book 600'); check('unchanged address book not sent again', m.saw('code 0', 6) and 'code 2' not in m.text())
    open_app(); wait(lambda: tap('Call'), 10)
    check('everyone in one list, by letter', wait(lambda: any('Persona 0000' in n for n in nodes()) and on_screen('Search'), 10))
    check('contact photos asked for', m.saw('PHOTO asked', 5)); shot('contacts'); sh('input keyevent KEYCODE_BACK')
    m = Mark(); wait(lambda: tap('Weather'), 10)
    check('weather on the watch', m.saw('ASKED 1', 5) and wait(lambda: on_screen('Testville') and on_screen('29°'), 8)); shot('weather')
    check('feels like and humidity', wait(lambda: on_screen('Feels like 31° · 78%'), 5))
    check('every figure further down', wait(lambda: sh('input swipe 225 350 225 60 150') is not None and on_screen('Dew point 24°'), 25)); shot('weather-figures')
    if 'type: android.sensor.pressure' in sh('dumpsys sensorservice'):
        m = Mark(); phone('pressure'); check('its barometer answers', m.saw('PRESSURE', 8))
    sh('input keyevent KEYCODE_BACK'); m = Mark(); wait(lambda: tap('Calendar'), 10)
    check('calendar on the watch', m.saw('ASKED 2', 5) and wait(lambda: on_screen('Test Meeting'), 8)); shot('calendar')
    sh('input keyevent KEYCODE_BACK'); time.sleep(1); shot('home')
    m = Mark(); phone('route 1 46058000 -740555000'); m.saw('code ', 6)
    maps = 'package:' in sh('pm path com.google.android.apps.maps')
    check('route offered in Google Maps', visible('Route from your iPhone') if maps else 'code 2' in m.text())
    m = Mark(); phone('trust 0'); phone('book 601'); check('nothing accepted without trust', m.saw('code 1', 6))
    notify(110, 'Reply Test', 'x', app='com.apple.MobileSMS'); notify(111, 'Mail Test', 'x', app='com.apple.mobilemail')
    wait(lambda: visible('Reply Test') and visible('Mail Test'), 8)
    records = sh('dumpsys notification --noredact').split('NotificationRecord(')
    replies = lambda title: any(title in r and '"Reply"' in r for r in records)
    check('Reply only on message apps', replies('Reply Test') and not replies('Mail Test'))

def green():
    """Part of the screen with the colour of the virtual map."""
    raw = subprocess.run([ADB, '-s', SERIAL, 'exec-out', 'screencap'], capture_output=True).stdout[16:]
    spots = [raw[i:i+3] for i in range(0, len(raw) - 4, 4 * 97)]
    return sum(abs(p[0] - 0x20) + abs(p[1] - 0xC0) + abs(p[2] - 0x40) < 40 for p in spots) / max(1, len(spots))

def test_map():
    asked = lambda m, route: [int(i) for i in re.findall(rf'MAP asked {route}/(\d+)', m.text()) if int(i) < 12]
    # What counts is what arrives: the virtual radio breaks some packets, and those squares are rightly asked for again
    kept = lambda: adb('logcat', '-d', '-s', 'WatchTools:D').count('Streets complete, empty=false')
    wrist = lambda: sh('settings get global ambient_tilt_to_wake').strip(); sh('settings put global ambient_tilt_to_wake 1')
    phone('trust 31'); m = Mark(); phone('guide 0 5 6 First Street')
    check('a route opens by itself with its turn', wait(lambda: on_screen('First Street') and on_screen('1.2 km'), 10))
    check('the whole map is kept', wait(lambda: kept() >= 12, 60) and len(set(asked(m, 5))) == 12)
    check('raising the wrist rests during the trip', wait(lambda: wrist() == '0', 5))
    check('the map is drawn', wait(lambda: green() > 0.2, 6)); shot('map')
    n = Mark()
    for along in range(20, 420, 40): phone(f'guide {along} 5 6 First Street'); time.sleep(1)
    check('it follows the trip', wait(lambda: on_screen('820 m'), 6) and green() > 0.2); check('each square came only once', kept() == 12)
    # The iPhone is told only when the level changes: the second touch of "nearer"
    for button, touches, sees in (('nearer', 2, 'VIEW [4, 0'), ('farther', 1, 'VIEW [1, 0'), ('show the satellite', 1, 'VIEW [1, 1'), ('show the map', 1, 'VIEW [1, 0')):
        n = Mark(); check(f'button: {button}', all([tap(button) for _ in range(touches)]) and n.saw(sees, 5))
    n = Mark(); phone('guide 400 6 2 Second Street')
    check('a new route changes the line and keeps the map', wait(lambda: on_screen('Second Street'), 6) and green() > 0.2)
    check('and gets the rest of its map', wait(lambda: len(set(asked(n, 6))) >= 9, 120 if debuggable() else 40))  # The slow build loses pieces and asks again
    felt = lambda: len(re.findall(rf'{PKG}.*|.*{PKG}', sh('dumpsys vibrator_manager')))
    before = felt(); phone('arrived'); check('arrival on the screen', wait(lambda: on_screen('You have arrived') and on_screen('Done'), 6))
    check('and felt on the wrist', wait(lambda: felt() > before, 4)); check('raising the wrist is back', wait(lambda: wrist() == '1', 5))
    with open(f'{WORK}/vibrator.txt', 'w') as f: f.write(sh('dumpsys vibrator_manager'))
    phone('guide_end'); check('the end closes it', wait(lambda: not on_screen('Second Street'), 8))
    n = Mark(); phone('guide 0 5 6 First Street'); check('nothing of the map stays after the trip', wait(lambda: 0 in asked(n, 5) and 1 in asked(n, 5), 15))
    n = Mark(); rested = wrist() == '0'; check('ended from the watch', wait(lambda: tap('End'), 8) and n.saw('GUIDE END', 5))
    check('and the wrist is back again', rested and wait(lambda: wrist() == '1', 5))

def test_links():
    m = Mark(); notify(210, 'Caller Four', **CALL); wait(lambda: 'IncomingCall' in top(), 5); phone('drop')
    check('link lost during a call closes its screen', wait(lambda: 'IncomingCall' not in top(), 8))
    check('reconnects by itself', m.saw('CAPS', 25))
    m = Mark(); phone('deaf 2'); phone('drop'); m.saw('HELLO missed', 25)
    check('tools come back after a missed hello', m.saw('TOOLS op 1', 25))
    phone('app0'); time.sleep(4); m = Mark(); phone('app1')
    check('iPhone app reopened: health comes back', m.saw('CAPS', 20))
    m = Mark(); phone('broken'); phone('drop'); m.saw('MTU', 20); time.sleep(3)
    m = Mark(); phone('ancs0'); phone('ancs1'); check('recovers from an incomplete service list', m.saw('CAPS', 40))
    m = Mark(); sh('cmd bluetooth_manager disable'); time.sleep(4); sh('cmd bluetooth_manager enable')
    check('watch Bluetooth off and on', m.saw('CAPS', 40))

def test_process():
    if debuggable():
        time.sleep(12)  # Just reconnected: until then the app ignores what comes
        for uid, text in ((130, 'Antes uno'), (131, 'Antes dos'), (132, 'Antes tres')): notify(uid, 'Restart Chat', text)
        wait(lambda: chat('Restart Chat') == [3], 10)
        m = Mark(); sh('input keyevent KEYCODE_HOME'); sh(f'run-as {PKG} kill -9 {pid()}')
        check('service comes back after being killed', wait(lambda: pid() and in_foreground(), 25) and m.saw('CAPS', 40))
        time.sleep(12)
        phone('rm 130'); check('a chat from before the restart loses the one read', wait(lambda: chat('Restart Chat') == [2], 8))
        phone('rm 131'); phone('rm 132'); check('and goes with the last one', wait(lambda: not chat('Restart Chat'), 8))
    else: print('note not killed: only a debug APK allows it')
    before = crashes()
    for _ in range(3):
        sh(f'am force-stop {PKG}; sleep 1; am start -n {PKG}/.ui.MainActivity; am start -a android.settings.SETTINGS'); time.sleep(4)
    check('opened after a force stop behind another screen', crashes() == before)
    open_app(); time.sleep(5); m = Mark(); adb('reboot'); time.sleep(10)
    wait(lambda: sh('getprop sys.boot_completed').strip() == '1', 90)
    check('starts and reconnects after a reboot', m.saw('CAPS', 90) and in_foreground())


def spanish():
    """Puts the app in Spanish and gives its own Spanish for each English text."""
    read = lambda folder: dict(re.findall(r'<string name="(\w+)">(.*?)</string>', open(f'{HERE}/../../wearos-app/app/src/main/res/{folder}/strings.xml', encoding='utf-8').read()))
    english, other = read('values'), read('values-es')
    sh(f'cmd locale set-app-locales {PKG} --locales es-CO'); time.sleep(3)
    return lambda text: [other[name] for name, value in english.items() if value == text and name in other] or [text]


def tour(connected):
    """Pictures of every screen, checking nothing. E2E_LANG=es takes them in Spanish."""
    words = spanish() if os.environ.get('E2E_LANG') == 'es' else lambda text: [text]
    press = lambda text: any(tap(word) for word in words(text))
    down = lambda: (sh('input swipe 225 340 225 120 300'), time.sleep(1.5))
    back = lambda: (sh('input keyevent KEYCODE_BACK'), time.sleep(1.5))
    phone('trust 31'); phone('book 40'); open_app(); time.sleep(5); shot('01-home')
    for name, label, more in (('02-call', 'Call', 1), ('03-weather', 'Weather', 4), ('04-calendar', 'Calendar', 1), ('05-find', 'Find', 0), ('06-camera', 'Camera', 0), ('07-more', 'More', 4), ('14-replies', 'Replies', 1)):
        if not wait(lambda: press(label), 8): print('not found', label); open_app(); continue
        time.sleep(3); shot(name)
        for i in range(more): down(); shot(f'{name}-{i + 2}')
        back()
    if press('More'): time.sleep(2); press('Alerts'); time.sleep(2); shot('15-alerts'); down(); shot('15-alerts-2'); back(); back()
    sh('input tap 225 225'); time.sleep(3); shot('16-today')
    for page in ('status',): sh(f'am start -n {PKG}/.ui.MainActivity --es wearbridge_page {page}'); time.sleep(3); shot('08-status')
    sh('input keyevent KEYCODE_HOME'); time.sleep(max(0, connected + 12 - time.time()))
    for uid, name, text in ((122, 'Ana', '¿Vamos hoy?'), (123, 'Ana', 'Yo llego a las 7'), (124, 'Luis', 'Listo, llevo la pizza 🍕'), (125, 'Ana', '📷 Foto'), (126, 'Marta', 'Yo también voy')): notify(uid, name, text, s='Los del barrio')
    wait(lambda: chat('Los del barrio') == [5], 15); shot('09-chat-alert'); time.sleep(8)
    sh('input swipe 225 440 225 60 200'); time.sleep(2); shot('10-chat-list')
    records = sh('dumpsys notification --noredact').split('NotificationRecord(')
    card = next((m.group(1) for r in records if 'Los del barrio' in r and (m := re.search(r'\bid=(3\d{6})', r))), '0')
    sh('input tap 225 225'); time.sleep(3); shot('11-chat-tapped'); sh('input keyevent KEYCODE_HOME'); time.sleep(1)
    sh(f'am start -n {PKG}/.ui.MainActivity -a {PKG}.OPEN_CHAT --ei card {card}'); time.sleep(3); shot('12-chat'); down(); shot('12-chat-2'); down(); shot('12-chat-3')
    sh(f'pm grant {PKG} android.permission.RECORD_AUDIO')
    if wait(lambda: press('Reply with audio') or down() is None, 12): time.sleep(2); shot('17-record'); press('Stop'); time.sleep(2); shot('18-ready'); press('Send'); time.sleep(6); shot('19-sent')
    sh('input keyevent KEYCODE_HOME'); phone(f'share 0 0 {sound()}'); time.sleep(8); sh(f'am start -n {PKG}/.ui.MainActivity --es wearbridge_page shared'); time.sleep(3); shot('20-audio')
    sh('input keyevent KEYCODE_HOME'); notify(200, 'Mamá', **CALL); time.sleep(3); shot('13-call'); phone('mod 200'); time.sleep(2); shot('13-call-2'); phone('rm 200')


def main():
    if sh('getprop ro.kernel.qemu').strip() != '1' and 'emulator' not in sh('getprop ro.build.characteristics'):
        sys.exit('Refusing to run: the target is not an emulator')
    for f in ('cmd.txt', 'iphone.log', 'keys.json'): open(f'{WORK}/{f}', 'w').close()
    os.remove(f'{WORK}/keys.json')
    sh(f'pm clear {PKG}'); print(adb('install', '-r', APK, timeout=120).strip())
    for p in ('BLUETOOTH_CONNECT', 'BLUETOOTH_SCAN', 'BLUETOOTH_ADVERTISE', 'POST_NOTIFICATIONS', 'ACTIVITY_RECOGNITION', 'BODY_SENSORS', 'WRITE_SECURE_SETTINGS'):
        sh(f'pm grant {PKG} android.permission.{p}')
    # A slow transfer outlasts the 15 s of screen, and then every tap falls on the dimmed watch
    sh('settings put system screen_off_timeout 1800000; dumpsys battery unplug; input keyevent KEYCODE_WAKEUP')
    adb('logcat', '-c', '-b', 'all'); adb('logcat', '-G', '8M')
    iphone = subprocess.Popen([sys.executable, f'{HERE}/virtual_iphone.py', 'android-netsim', WORK],
                              stdout=open(f'{WORK}/iphone.out', 'w'), stderr=subprocess.STDOUT)
    try:
        if not wait(lambda: 'READY' in open(f'{WORK}/iphone.log').read(), 15): sys.exit(f'Virtual iPhone did not start: {WORK}/iphone.out')
        connected = test_pairing()
        if os.environ.get('E2E_ONLY') == 'tools':
            sh('input keyevent KEYCODE_HOME') if os.environ.get('E2E_BACK') else None; test_tools(); test_map(); print(f'{results.count(True)} ok, {results.count(False)} failed'); sys.exit(0 if all(results) else 1)
        if os.environ.get('E2E_ONLY') == 'tour': tour(connected); return
        if os.environ.get('E2E_ONLY') == 'voice':
            time.sleep(max(0, connected + 12 - time.time())); test_voice(); check('no crashes', crashes() == 0)
            print(f'{results.count(True)} ok, {results.count(False)} failed'); sys.exit(0 if all(results) else 1)
        if os.environ.get('E2E_ONLY') == 'chats':
            time.sleep(max(0, connected + 12 - time.time())); test_chats()
            for page in ('home', 'status', 'weather', 'agenda'): sh(f'am start -n {PKG}/.ui.MainActivity --es wearbridge_page {page}'); time.sleep(3); shot(f'page-{page}')
            check('no crashes', crashes() == 0); print(f'{results.count(True)} ok, {results.count(False)} failed'); sys.exit(0 if all(results) else 1)
        test_music(); test_calls()
        # The app ignores non-call notifications for a while after each connection.
        time.sleep(max(0, connected + 12 - time.time())); test_notifications(); test_chats(); test_voice(); test_tools(); test_map()
        log = adb('logcat', '-d', f'--pid={pid()}')
        check('no notification content in the log', log != '' and not re.search('Test Contact|Burst|Body 1|Hola a todos|Texto largo|Caller (One|Two|Short)|After junk|Test Song|Test Artist|Persona|Reply Test|4\\.6058', log))
        test_links(); test_process(); check('no crashes', crashes() == 0)
    finally:
        iphone.terminate(); sh('dumpsys battery reset')
    print(f'{results.count(True)} ok, {results.count(False)} failed. Details: {WORK}'); sys.exit(0 if all(results) else 1)


main()
