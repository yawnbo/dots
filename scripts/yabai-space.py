"""Display-local skhd bindings for yabai 7.1.25 on macOS 27 (issues #2822, #2853)."""
import ctypes as c
import json
import os
import platform
import pwd
import socket
import struct
import subprocess
import sys
import time

YABAI = '/opt/homebrew/bin/yabai'


def yabai(*args):
    return subprocess.check_output([YABAI, '-m', *map(str, args)])


def query(*args):
    return json.loads(yabai('query', *args))


def swipe(delta):
    # macOS 27 requires the IOHID record in field 4205 even for a Dock swipe.
    # Protocol: https://github.com/geesawra/InstantSpaceSwitcher/commit/79a17c4
    cg = c.CDLL('/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics')
    if not cg.CGPreflightPostEventAccess():
        raise SystemExit('skhd needs Accessibility permission to switch desktops')
    ptr, u32, u64 = c.c_void_p, c.c_uint32, c.c_uint64

    def bind(name, result, *args):
        fn = getattr(cg, name)
        fn.restype, fn.argtypes = result, args
        return fn

    create = bind('CGEventCreate', ptr, ptr)
    integer = bind('CGEventSetIntegerValueField', None, ptr, u32, c.c_int64)
    real = bind('CGEventSetDoubleValueField', None, ptr, u32, c.c_double)
    stamp = bind('CGEventGetTimestamp', u64, ptr)
    encode = bind('CGEventCreateData', ptr, ptr, ptr)
    decode = bind('CGEventCreateFromData', ptr, ptr, ptr)
    length = bind('CFDataGetLength', c.c_long, ptr)
    data = bind('CFDataGetBytePtr', ptr, ptr)
    cfdata = bind('CFDataCreate', ptr, ptr, c.c_char_p, c.c_long)
    post = bind('CGEventPost', None, u32, ptr)
    natural = subprocess.run(['/usr/bin/defaults', 'read', '-g', 'com.apple.swipescrolldirection'],
                             capture_output=True).stdout.strip() != b'0'
    sign = -1 if (delta > 0) == natural else 1

    def event(phase):
        e = create(None)
        for field, value in [(55, 30), (110, 23), (123, 1), (132, phase), (134, phase)]:
            integer(e, field, value)
        real(e, 124, sign * 0.000016)
        real(e, 125, 0.1)
        real(e, 138, 3.0)
        real(e, 169, stamp(e))
        # Header, horizontal fluid gesture, then velocity only at gesture end.
        payload = struct.pack('<QQIII', stamp(e), 0, 0, 0, 2 if phase == 4 else 1)
        payload += struct.pack('<IIIIiiiIHHi', 40, 23, phase << 24, 0, 6553, 0, 0, 0, 1, 3, sign)
        if phase == 4:
            real(e, 129, sign * 9999)
            payload += struct.pack('<IIIIiii', 28, 9, 0, 1, sign * 9999 * 65536, 0, 0)
        raw = encode(None, e)
        packet = c.string_at(data(raw), length(raw))
        if not packet.startswith(struct.pack('>I', 2)):
            raise SystemExit('Unsupported CGEvent format')
        packet += struct.pack('>HH', len(payload), 4205) + payload
        result = decode(None, cfdata(None, packet, len(packet)))
        if not result:
            raise SystemExit('Could not construct Dock gesture')
        return result

    for _ in range(abs(delta)):
        for e in [event(1), event(2), event(4)]:
            post(1, e)
        # Dock drops back-to-back swipes on long jumps (e.g. Desktop 1 -> 10).
        time.sleep(0.025)


def addition(request):
    # v7.1.25 src/sa.m: length-prefixed, little-endian, one request per socket.
    user = pwd.getpwuid(os.getuid()).pw_name
    with socket.socket(socket.AF_UNIX) as client:
        client.settimeout(1)
        client.connect(f'/tmp/yabai-sa_{user}.socket')
        client.sendall(struct.pack('<H', len(request)) + request)
        return client.recv(64)


def move(target, workaround):
    window = query('--windows', '--window')
    wid = window['id']
    if window['is-sticky'] or target['is-native-fullscreen']:
        raise SystemExit('Cannot send a sticky window or target a fullscreen Space')
    # Check the addition before changing the tile tree. Never guess the wire version.
    if workaround and not addition(b'\x01').startswith(b'2.1.29\0'):
        raise SystemExit('Expected the yabai 7.1.25 scripting addition')
    # Let yabai transfer the BSP node and focus first. On 27.3 WindowManager
    # rejects the actual move silently; finish it via WINDOW_TO_SPACE in Dock.
    yabai('window', wid, '--space', target['index'])
    if workaround and query('--windows', '--window', wid)['space'] != target['index']:
        addition(struct.pack('<BQI', 0x13, target['id'], wid))
        for _ in range(10):
            if query('--windows', '--window', wid)['space'] == target['index']:
                return
            time.sleep(0.02)
        raise SystemExit('Window did not move; check the yabai scripting addition')


def main(action, selector):
    spaces = query('--spaces', '--display')
    current = next(i for i, s in enumerate(spaces) if s['has-focus'])
    if selector in ('prev', 'next'):
        dest = current + (1 if selector == 'next' else -1)
    else:
        dest = int(selector) - 1
    if dest == current or not 0 <= dest < len(spaces):
        return
    target = spaces[dest]
    workaround = (platform.mac_ver()[0].startswith('27.') and
                  subprocess.check_output([YABAI, '--version']).strip() == b'yabai-v7.1.25')
    if action in ('send', 'follow'):
        move(target, workaround)
    if action in ('focus', 'follow'):
        if workaround:
            swipe(dest - current)
        else:
            yabai('space', '--focus', target['index'])


if __name__ == '__main__':
    # Serialize rapid shortcuts so each starts from the previous destination.
    import fcntl
    with open(__file__) as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        main(*sys.argv[1:])
