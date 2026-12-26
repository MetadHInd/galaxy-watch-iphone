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

def top(): return sh('dumpsys activity activities | grep -m1 topResumed')
def pid(): return sh(f'pidof {PKG}').strip()
def in_foreground(): return 'isForeground=true' in sh(f'dumpsys activity services {PKG}')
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

def test_calls():
    call = lambda uid, name: notify(uid, name, **CALL)
    sh('input keyevent KEYCODE_HOME'); call(200, 'Caller One')
    check('call screen with the name', wait(lambda: 'IncomingCall' in top(), 5) and wait(lambda: on_screen('Caller One'), 5))
    phone('mod 200'); check('answered on iPhone', wait(lambda: on_screen('Active on iPhone'), 6))
    phone('rm 200'); check('call screen closes', wait(lambda: 'IncomingCall' not in top(), 6))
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

def test_links():
    m = Mark(); notify(210, 'Caller Four', **CALL); wait(lambda: 'IncomingCall' in top(), 5); phone('drop')
    check('link lost during a call closes its screen', wait(lambda: 'IncomingCall' not in top(), 8))
    check('reconnects by itself', m.saw('CAPS', 25))
    phone('app0'); time.sleep(4); m = Mark(); phone('app1')
    check('iPhone app reopened: health comes back', m.saw('CAPS', 20))
    m = Mark(); phone('broken'); phone('drop'); m.saw('MTU', 20); time.sleep(3)
    m = Mark(); phone('ancs0'); phone('ancs1'); check('recovers from an incomplete service list', m.saw('CAPS', 40))
    m = Mark(); sh('cmd bluetooth_manager disable'); time.sleep(4); sh('cmd bluetooth_manager enable')
    check('watch Bluetooth off and on', m.saw('CAPS', 40))

def test_process():
    m = Mark(); sh('input keyevent KEYCODE_HOME'); sh(f'run-as {PKG} kill -9 {pid()}')
    check('service comes back after being killed', wait(lambda: pid() and in_foreground(), 25) and m.saw('CAPS', 40))
    before = crashes()
    for _ in range(3):
        sh(f'am force-stop {PKG}; sleep 1; am start -n {PKG}/.ui.MainActivity; am start -a android.settings.SETTINGS'); time.sleep(4)
    check('opened after a force stop behind another screen', crashes() == before)
    open_app(); time.sleep(5); m = Mark(); adb('reboot'); time.sleep(10)
    wait(lambda: sh('getprop sys.boot_completed').strip() == '1', 90)
    check('starts and reconnects after a reboot', m.saw('CAPS', 90) and in_foreground())


def main():
    if sh('getprop ro.kernel.qemu').strip() != '1' and 'emulator' not in sh('getprop ro.build.characteristics'):
        sys.exit('Refusing to run: the target is not an emulator')
    for f in ('cmd.txt', 'iphone.log', 'keys.json'): open(f'{WORK}/{f}', 'w').close()
    os.remove(f'{WORK}/keys.json')
    sh(f'pm clear {PKG}'); print(adb('install', '-r', APK, timeout=120).strip())
    for p in ('BLUETOOTH_CONNECT', 'BLUETOOTH_SCAN', 'BLUETOOTH_ADVERTISE', 'POST_NOTIFICATIONS', 'ACTIVITY_RECOGNITION', 'BODY_SENSORS'):
        sh(f'pm grant {PKG} android.permission.{p}')
    sh('dumpsys battery unplug; input keyevent KEYCODE_WAKEUP')
    adb('logcat', '-c', '-b', 'all'); adb('logcat', '-G', '8M')
    iphone = subprocess.Popen([sys.executable, f'{HERE}/virtual_iphone.py', 'android-netsim', WORK],
                              stdout=open(f'{WORK}/iphone.out', 'w'), stderr=subprocess.STDOUT)
    try:
        if not wait(lambda: 'READY' in open(f'{WORK}/iphone.log').read(), 15): sys.exit(f'Virtual iPhone did not start: {WORK}/iphone.out')
        connected = test_pairing()
        if os.environ.get('E2E_ONLY') == 'tools':
            sh('input keyevent KEYCODE_HOME') if os.environ.get('E2E_BACK') else None; test_tools(); print(f'{results.count(True)} ok, {results.count(False)} failed'); sys.exit(0 if all(results) else 1)
        test_music(); test_calls()
        # The app ignores non-call notifications for a while after each connection.
        time.sleep(max(0, connected + 12 - time.time())); test_notifications(); test_tools()
        log = adb('logcat', '-d', f'--pid={pid()}')
        check('no notification content in the log', log != '' and not re.search('Test Contact|Burst|Body 1|Caller (One|Two)|After junk|Test Song|Test Artist|Persona|Reply Test|4\\.6058', log))
        test_links(); test_process(); check('no crashes', crashes() == 0)
    finally:
        iphone.terminate(); sh('dumpsys battery reset')
    print(f'{results.count(True)} ok, {results.count(False)} failed. Details: {WORK}'); sys.exit(0 if all(results) else 1)


main()
