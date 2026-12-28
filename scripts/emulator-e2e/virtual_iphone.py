"""Virtual iPhone for the Wear OS emulator: ANCS, AMS and the companion service over Bumble.

All content is synthetic. Runs in a work directory (argv[2]): obeys lines appended to cmd.txt
and writes what the watch did to iphone.log. See README.md.
"""
import asyncio, struct, sys, time, json, os, logging, zlib
from bumble.device import Device, DeviceConfiguration
from bumble.transport import open_transport
from bumble.gatt import Service, Characteristic, CharacteristicValue
from bumble.core import AdvertisingData, UUID
from bumble.pairing import PairingConfig, PairingDelegate
from bumble import hci, att
D = sys.argv[2]; T0 = time.time()
LOG = open(D + '/iphone.log', 'w', buffering=1)
def log(s): LOG.write(f'{time.time()-T0:7.2f}s  {s}\n')
C = Characteristic; P = C.Properties; ENC_W = C.WRITEABLE | C.WRITE_REQUIRES_ENCRYPTION; ENC_R = C.READABLE | C.READ_REQUIRES_ENCRYPTION
B = lambda n: f'A0E3D5{n}-4C6F-4E8A-9B2D-7F1E3A5C8D0B'
def weather():
    return (struct.pack('<BBIhBhHB', 0, 1, int(time.time()), 291, 2, 12, 10112, 2) + bytes([14, 29, 2, 10, 15, 30, 61, 80])
            + bytes([1, 5, 31, 24, 80, 60]) + 'Testville'.encode())

def weather_more(now):
    return struct.pack('<IBhBhHHHBBHHHHHHBH', now, 0, 310, 78, 240, 156, 364, 45, 72, 110, 1200, 10130, 17, 52, 367, 1070, 128, 34)

def agenda():
    title = 'Test Meeting'.encode()
    return bytes([0, 1, 0]) + struct.pack('<I', int(time.time()) + 3600) + bytes([len(title)]) + title

def photo(side=32, colour=b'\xff\x30\x90', extra=0):
    chunk = lambda kind, data: struct.pack('>I', len(data)) + kind + data + struct.pack('>I', zlib.crc32(kind + data))
    rows = b''.join(b'\0' + colour * side for _ in range(side))
    return (b'\x89PNG\r\n\x1a\n' + chunk(b'IHDR', struct.pack('>IIBBBBB', side, side, 8, 2, 0, 0, 0))
            + (chunk(b'juNk', os.urandom(extra)) if extra else b'') + chunk(b'IDAT', zlib.compress(rows)) + chunk(b'IEND', b''))

# A straight road to the north with a turn at its end: squares of 600 m, one each 150 m
SQUARES = 12; ROAD = 1200


class Phone:
    def __init__(s, dev):
        s.d = dev; s.conn = None; s.notes = {}; s.records = []; s.slow = 0.0; s.mute = 0; s.hello = False; s.actions = []; s.close_after = None
        s.build(); s.has = set()
    def build(s):
        w = lambda name: CharacteristicValue(write=lambda c, v: s.on_write(name, bytes(v)))
        s.ns = C('9FBF120D-6301-42D9-8C58-25E699A21DBD', P.NOTIFY, C.READABLE, b'')
        s.cp = C('69D1D8F3-45E1-49A8-9821-9BBDFDAAD9D9', P.WRITE, ENC_W, w('CP'))
        s.ds = C('22EAC6E9-24D6-4BB5-BE44-B36ACE7C7BFB', P.NOTIFY, C.READABLE, b'')
        s.rc = C('9B3C81D8-57B1-4A8A-B8DF-0E56F7CA51C2', P.WRITE | P.NOTIFY, ENC_W, w('AMS-RC'))
        s.eu = C('2F7CABCE-808D-411F-9A0C-BB92BA96C102', P.WRITE | P.NOTIFY, ENC_W, w('AMS-EU'))
        s.b2 = C(B('B2'), P.READ | P.NOTIFY, ENC_R, b'\1'); s.b3 = C(B('B3'), P.WRITE, ENC_W, w('B3'))
        s.b4 = C(B('B4'), P.READ | P.NOTIFY, ENC_R, b'\0')
        s.b5 = C(B('B5'), P.READ | P.NOTIFY | P.WRITE, ENC_W | ENC_R, w('B5')); s.b6 = C(B('B6'), P.WRITE, ENC_W, w('B6'))
        s.b7 = C(B('B7'), P.NOTIFY | P.WRITE, ENC_W, w('B7'))
        s.svcs = {'ancs': Service('7905F431-B5CE-4E99-A40F-4B1E122D00D0', [s.ns, s.cp, s.ds]),
                  'ams': Service('89D3502B-0F36-433A-8EF4-C502AD55F8DC', [s.rc, s.eu]),
                  'companion': Service(B('B1'), [s.b2, s.b3, s.b4, s.b5, s.b6, s.b7])}
    def add(s, *names):
        for n in names:
            if n not in s.has: s.d.add_service(s.svcs[n]); s.has.add(n); log(f'service {n} published')
    def remove(s, n):
        svc = s.svcs[n]; lo, hi = svc.handle, svc.end_group_handle; g = s.d.gatt_server
        s.top[0] = max(s.top[0], max(a.handle for a in g.attributes))
        g.attributes[:] = [a for a in g.attributes if not lo <= a.handle <= hi]; g.services.remove(svc); s.has.discard(n)
        for k in [k for k in getattr(g, 'attributes_by_handle', {}) if lo <= k <= hi]: del g.attributes_by_handle[k]
        for subs in g.subscribers.values():
            for k in [k for k in subs if lo <= k <= hi]: del subs[k]
        s.hello = False; s.build_one(n); log(f'service {n} removed')
    def build_one(s, n):
        old = dict(s.svcs); s.build(); keep = s.svcs[n]; s.svcs = {**old, n: keep}
        for k, svc in s.svcs.items():
            if k != n:
                names = {'ancs': ['ns', 'cp', 'ds'], 'ams': ['rc', 'eu'], 'companion': ['b2', 'b3', 'b4', 'b5', 'b6', 'b7']}[k]
                for a, ch in zip(names, svc.characteristics): setattr(s, a, ch)
    async def changed(s):
        sc = next((a for a in s.d.gatt_server.attributes if a.type == UUID.from_16_bits(0x2A05)), None)
        if s.conn and sc:
            try: await asyncio.wait_for(s.d.gatt_server.indicate_subscriber(s.conn, sc, struct.pack('<HH', 1, 0xFFFF), force=True), 5); log('Service Changed sent')
            except Exception as e: log(f'Service Changed failed: {type(e).__name__}')
    async def note(s, ch, v):
        if s.conn: await s.d.notify_subscriber(s.conn, ch, v)
    def on_write(s, n, v):
        asyncio.get_running_loop().create_task(s.handle(n, v))
    async def handle(s, n, v):
        if n == 'CP' and v[0] == 0:
            uid = struct.unpack('<I', v[1:5])[0]; i = 5; attrs = []
            while i < len(v):
                a = v[i]; i += 1; m = 0xFFFF
                if a in (1, 2, 3, 6, 7): m = struct.unpack('<H', v[i:i+2])[0]; i += 2
                attrs.append((a, m))
            log(f'CP wants uid {uid} attributes {[a for a, _ in attrs]}')
            if s.mute > 0: s.mute -= 1; log('  (left unanswered on purpose)'); return
            nt = s.notes.get(uid)
            if not nt: log('  unknown uid'); return
            out = b'\0' + struct.pack('<I', uid)
            for a, m in attrs:
                val = nt['attrs'].get(a, '').encode()[:m]; out += bytes([a]) + struct.pack('<H', len(val)) + val
            if s.slow: await asyncio.sleep(s.slow)
            size = min(s.conn.att_mtu - 3, nt.get('chunk', 512)) if s.conn else 20
            for k in range(0, len(out), size): await s.note(s.ds, out[k:k+size])
            log(f'  answered {len(out)} bytes in chunks of {size}')
        elif n == 'CP' and v[0] == 2:
            uid, act = struct.unpack('<IB', v[1:6]); log(f'ACTION uid {uid} {"positive" if act == 0 else "negative"}'); s.actions.append((uid, act))
            if uid in s.notes: await s.event(2, uid)
        elif n == 'AMS-RC': log(f'MUSIC command {v[0]}')
        elif n == 'AMS-EU':
            log(f'AMS registered entity {v[0]} attributes {list(v[1:])}')
            if v[0] == 2: await s.track('Test Song', 'Test Artist')
            else: await s.play(1, 12.5)
        elif n == 'B3': log(f'QUICK REPLY {v.decode(errors="replace")!r}')
        elif n == 'B5':
            if v[0] == 1:
                s.hello = True; log(f'HELLO {len(v)} bytes'); await s.note(s.b5, b'\3' + struct.pack('<Q', int(time.time()*1000))); await s.note(s.b5, b'\6\0')
            elif v[0] == 11: log('CAPS'); await s.note(s.b5, b'\x0c\x02\0' + struct.pack('<II', 0x3F7, 0))
            elif v[0] == 4: log('PING'); await s.note(s.b5, b'\5')
            else: log(f'B5 code {v[0]}')
        elif n == 'B6':
            if not s.hello: log('B6 WITHOUT HELLO'); return
            i = 1; ids = []; kinds = []
            for _ in range(v[0]):
                t, l = v[i], struct.unpack('<H', v[i+1:i+3])[0]; ids.append(struct.unpack('<Q', v[i+3:i+11])[0]); kinds.append(t); i += 3 + l
            assert i == len(v); s.records += list(zip(ids, kinds)); log(f'HEALTH types {kinds} ids {ids}')
            await s.note(s.b5, bytes([2, len(ids)]) + b''.join(struct.pack('<Q', x) for x in ids))
            if s.close_after is not None:
                delay, s.close_after = s.close_after, None; await asyncio.sleep(delay); s.remove('companion'); await s.changed()
        elif n == 'B7':
            if v[1] == 1 and s.deaf > 0: s.deaf -= 1; log('HELLO missed on purpose'); return
            log(f'TOOLS op {v[1]}')
            if v[1] == 1: s.hello_id = v[2:6]; await s.note(s.b7, bytes([1, 2]) + v[2:6] + bytes([s.mask]))
            elif v[1] == 3:
                rid, code = struct.unpack('<IB', v[2:7]); log(f'RESULT {rid} code {code}')
                if rid == s.book_id and code in (0, 1): s.book_done = True
                if rid == s.book_id and code == 2: await s.book_window(rid, 0)
            elif v[1] == 27:
                log(f'ASKED {v[6]}')
                body = weather() if v[6] == 1 else agenda(); await s.note(s.b7, bytes([1, 27 + v[6]]) + s.hello_id + body)
                if v[6] == 1: await s.note(s.b7, bytes([1, 40]) + s.hello_id + weather_more(struct.unpack_from('<I', body, 2)[0]))
            elif v[1] == 26: log(f'WATCH TEMPERATURE {struct.unpack("<h", v[6:8])[0]}')
            elif v[1] == 39: log(f'PRESSURE {struct.unpack("<Hh", v[6:10])}')
            elif v[1] == 30: log(f'ALTITUDE {struct.unpack("<h", v[6:8])[0]}')
            elif v[1] == 31:
                log('PHOTO asked'); image = photo(); half = len(image) // 2
                for i, part in enumerate((image[:half], image[half:])):
                    await s.note(s.b7, bytes([1, 32]) + s.hello_id + v[6:10] + bytes([i, 2]) + part)
            elif v[1] == 41: log('HEADPHONES asked'); await s.note(s.b7, bytes([1, 41]) + s.hello_id + bytes([s.headphones]))
            elif v[1] == 42:
                num, seconds, size, crc = struct.unpack('<BHII', v[6:17]); s.voice = (num, size, crc, bytearray()); log(f'VOICE starts {seconds} s {size} bytes for {v[17:].decode()!r}')
            elif v[1] == 43:
                num, at = struct.unpack('<BI', v[6:11]); want, size, crc, got = s.voice
                if num != want or at != len(got): log(f'VOICE piece out of place {at}'); return
                got += v[11:]
                if len(got) == size:
                    whole = zlib.crc32(got) == crc; open(D + '/voice.m4a', 'wb').write(got); log(f'VOICE whole {whole}')
                    await s.note(s.b7, bytes([1, 44]) + s.hello_id + bytes([num, 0 if whole else 2]))
            elif v[1] == 47:
                num, at = struct.unpack('<BI', v[6:11]); log(f'SHARE next {at}')
                if num != s.shared[0] or at >= len(s.shared[1]): log('SHARE whole' if at == len(s.shared[1]) else 'SHARE refused'); return
                size = min(s.conn.att_mtu - 3, 512) - 11
                for k in range(at, min(len(s.shared[1]), at + 16 * size), size):
                    if s.lose > 0: s.lose -= 1; continue
                    await s.note(s.b7, bytes([1, 46]) + s.hello_id + struct.pack('<BI', num, k) + s.shared[1][k:k+size]); await asyncio.sleep(0.004)
            elif v[1] == 35: log(f'VIEW {list(v[6:])}')
            elif v[1] == 34: log('GUIDE END from the watch')
            elif v[1] == 36:
                key = struct.unpack('<I', v[6:10])[0]; index = key & 0x3FF; log(f'MAP asked {key >> 14}/{index}')
                image = photo(440, b'\x20\xc0\x40', 12_000) if index < SQUARES else b''
                size = min(s.conn.att_mtu - 3, 512) - 12; parts = [image[k:k+size] for k in range(0, len(image), size)]
                for i, part in enumerate(parts or [b'']):
                    await s.note(s.b7, bytes([1, 37]) + s.hello_id + v[6:10] + bytes([i, len(parts)]) + part); await asyncio.sleep(0.004)  # the virtual radio loses pieces of a burst
            elif v[1] == 25:
                rid, nxt = struct.unpack('<IH', v[2:8]); log(f'BOOK next {nxt}')
                if rid == s.book_id: await s.book_window(rid, nxt)
    async def book_window(s, rid, nxt):
        size = min(s.conn.att_mtu - 3, 512) - 8
        for q in range(nxt, (nxt // 16 + 1) * 16):
            if q * size < len(s.book): await s.tool(23, rid, struct.pack('<H', q) + s.book[q*size:(q+1)*size])
    headphones = 0; voice = (0, 0, 0, bytearray()); shared = (0, b''); lose = 0
    hello_id = bytes(4); deaf = 0; mask = 0; book = b''; book_id = 0; next_id = 0
    async def tool(s, op, i, payload=b''): await s.note(s.b7, bytes([1, op]) + struct.pack('<I', i) + payload)
    async def send_book(s):
        # Like the iPhone app: no answer in time means starting over, three times at most.
        for attempt in range(3):
            s.next_id = s.book_id = i = max(s.next_id + 1, int(time.time())); s.book_done = False
            await s.tool(22, i, struct.pack('<II', zlib.crc32(s.book), len(s.book)))
            for _ in range(80):
                await asyncio.sleep(0.1)
                if s.book_done or s.book_id != i: return
            log(f'BOOK attempt {attempt + 1} lost')
    async def request(s, op, payload=b''):
        s.next_id = max(s.next_id + 1, int(time.time())); await s.tool(op, s.next_id, payload); return s.next_id
    async def event(s, ev, uid):
        n = s.notes.get(uid, {}); await s.note(s.ns, struct.pack('<BBBBI', ev, n.get('flags', 0), n.get('cat', 0), 1, uid)); log(f'NS {["added", "modified", "removed"][ev]} uid {uid}')
        if ev == 2: s.notes.pop(uid, None)
    async def track(s, t, a):
        for at, v in ((0, a), (1, 'Album'), (2, t), (3, '200.0')): await s.note(s.eu, bytes([2, at, 0]) + v.encode())
        await s.note(s.rc, bytes([0, 1, 2, 3, 4, 5, 6]))
    async def play(s, st, el):
        for at, v in ((0, 'Music'), (1, f'{st},{1.0 if st else 0.0},{el}'), (2, '0.5')): await s.note(s.eu, bytes([0, at, 0]) + v.encode())
    async def run(s, line):
        a = line.split(' ', 1); k = a[0]; r = a[1] if len(a) > 1 else ''
        if k == 'note': log('## ' + r)
        elif k == 'n':
            j = json.loads(r); uid = j['uid']; s.notes[uid] = {'cat': j.get('cat', 4), 'flags': j.get('flags', 0), 'chunk': j.get('chunk', 512), 'attrs': {0: j.get('app', 'net.whatsapp.WhatsApp'), 1: j.get('t', ''), 2: j.get('s', ''), 3: j.get('m', ''), 5: '20261225T023000', 6: j.get('pos', ''), 7: j.get('neg', '')}}
            await s.event(0, uid)
        elif k == 'trust': s.mask = int(r); await s.note(s.b7, bytes([1, 2]) + s.hello_id + bytes([int(r)]))
        elif k == 'book':
            s.book = ''.join(f'Persona {i:04d} ñ\0+57 300 {i:07d}\n' for i in range(int(r))).encode()
            asyncio.get_running_loop().create_task(s.send_book())
        elif k == 'route': m, la, lo = r.split(); await s.request(24, struct.pack('<Bii', int(m), int(la), int(lo)))
        elif k == 'guide':  # metres from the start, number of the route, 2 left or 6 right, street
            along, route, turn, street = r.split(' ', 3); along = int(along); index = min(SQUARES - 1, round((along + 60) / 150)); left = ROAD - along
            points = [(0, 0), (0, 0), (0, left), (300 if turn == '6' else -300, left)]
            await s.note(s.b7, bytes([1, 33]) + s.hello_id + struct.pack('<BBIIIHIhhHHBB', 8, int(turn), left, left + 300, (left + 300) // 10, 0,
                int(route) << 14 | index, 0, index * 150 - along, 600, 0, 10, len(points)) + b''.join(struct.pack('<hh', *p) for p in points) + f'Turn onto {street}'.encode())
        elif k == 'arrived':
            await s.note(s.b7, bytes([1, 33]) + s.hello_id + struct.pack('<BBIIIHIhhHHBB', 25, 8, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0) + b'You have arrived')
        elif k == 'guide_end': await s.note(s.b7, bytes([1, 34]) + s.hello_id)
        elif k == 'mod': await s.event(1, int(r))
        elif k == 'rm': await s.event(2, int(r))
        elif k == 'call': await s.note(s.b4, bytes([int(r)])); log(f'B4 state {r}')
        elif k == 'track': t, ar = r.split('|'); await s.track(t, ar)
        elif k == 'play': await s.play(int(r), 30.0)
        elif k == 'slow': s.slow = float(r)
        elif k == 'pressure': await s.note(s.b7, bytes([1, 39]) + s.hello_id)
        elif k == 'mute': s.mute = int(r)
        elif k == 'headphones': s.headphones = int(r)
        elif k == 'picture': open(D + '/picture.png', 'wb').write(photo(440, b'\x30\x60\xd0', 12_000)); await s.run(f'share 1 0 {D}/picture.png')
        elif k == 'share':  # 0 an audio or 1 a picture, how many pieces to lose, file
            kind, lose, path = r.split(' ', 2); data = open(path, 'rb').read(); s.lose = int(lose); s.shared = (s.shared[0] % 255 + 1, data)
            await s.note(s.b7, bytes([1, 45]) + s.hello_id + struct.pack('<BBII', s.shared[0], int(kind), len(data), zlib.crc32(data)))
        elif k == 'deaf': s.deaf = int(r)
        elif k == 'raw': await s.note(s.ds, bytes.fromhex(r)); log('raw DS')
        elif k == 'app0_after_health': s.close_after = float(r)
        elif k == 'app0': s.remove('companion'); await s.changed()
        elif k == 'app1': s.add('companion'); await s.changed()
        elif k == 'ancs0': s.remove('ancs'); await s.changed()
        elif k == 'ancs1': s.add('ancs'); await s.changed()
        elif k == 'broken':
            g = s.d.gatt_server; s.top[0] = max(a.handle for a in g.attributes); lo, hi = s.ds.handle, s.ds.end_group_handle
            g.attributes[:] = [a for a in g.attributes if not lo < a.handle <= hi]
            for h in range(lo + 1, hi + 1): g.attributes_by_handle.pop(h, None)
            log('ANCS incomplete')
        elif k == 'drop':
            if s.conn: await s.conn.disconnect()
        elif k == 'adv0': await s.d.stop_advertising(); log('hidden')
        elif k == 'adv1': await s.adv()
        else: log('unknown command ' + k)
    async def adv(s):
        await s.d.start_advertising(auto_restart=True, own_address_type=hci.OwnAddressType.PUBLIC); log('visible')
async def main():
    async with await open_transport(sys.argv[1]) as tr:
        cfg = DeviceConfiguration(name='Virtual iPhone', address=hci.Address('F0:F1:F2:F3:F4:F5'), keystore='JsonKeyStore:' + D + '/keys.json')
        dev = Device.from_config_with_hci(cfg, tr.source, tr.sink); ph = Phone(dev)
        # Bumble reuses handles after a removal; a real server never does.
        g = dev.gatt_server; top = ph.top = [0]
        def next_handle():
            return max(top[0], max((a.handle for a in g.attributes), default=0)) + 1
        g.next_handle = next_handle
        dev.pairing_config_factory = lambda c: PairingConfig(sc=True, mitm=False, bonding=True, delegate=PairingDelegate(PairingDelegate.IoCapability.NO_OUTPUT_NO_INPUT))
        dev.advertising_data = bytes(AdvertisingData([(AdvertisingData.FLAGS, bytes([6])), (AdvertisingData.INCOMPLETE_LIST_OF_128_BIT_SERVICE_CLASS_UUIDS, bytes(UUID(B('B1'))))]))
        dev.scan_response_data = bytes(AdvertisingData([(AdvertisingData.COMPLETE_LOCAL_NAME, b'Virtual iPhone')]))
        ph.add('companion')
        if os.path.exists(D + '/keys.json') and not os.path.exists(D + '/no_ancs'): ph.add('ancs', 'ams')
        def on_conn(c):
            ph.conn = c; ph.hello = False; log('watch connected')
            async def bonded(why):
                log(why); new = [n for n in ('ancs', 'ams') if n not in ph.has]
                if new and not os.path.exists(D + '/no_ancs'): ph.add(*new); await ph.changed()
            c.on('pairing', lambda keys: asyncio.ensure_future(bonded('PAIRED')))
            c.on('pairing_failure', lambda r: log(f'pairing failed {r}'))
            c.on('connection_encryption_change', lambda: log(f'encrypted {bool(c.encryption)}'))
            c.on('connection_att_mtu_update', lambda: log(f'MTU {c.att_mtu}'))
            c.on('disconnection', lambda r: (log(f'watch disconnected, reason {r}'), setattr(ph, 'conn', None)))
        dev.on('connection', on_conn)
        await dev.power_on(); await ph.adv(); log('READY'); pos = 0
        while True:
            try: lines = open(D + '/cmd.txt').read().split('\n')[:-1]
            except FileNotFoundError: lines = []
            while pos < len(lines):
                l = lines[pos]; pos += 1
                try: await ph.run(l)
                except Exception as e: log(f'ERROR {l[:40]}: {type(e).__name__} {e}')
            await asyncio.sleep(0.05)
logging.basicConfig(level='WARNING', filename=D + '/bumble.log', filemode='w'); asyncio.run(main())
