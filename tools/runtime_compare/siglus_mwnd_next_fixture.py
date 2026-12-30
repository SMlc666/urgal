#!/usr/bin/env python3
"""Authored normal two-page MWND/KEYLIST hard-wait fixture. No music or game assets.
Usage: generate_next.py OUTPUT_ROOT FONT_TTF [--message-key|--message-auto|--message-audio|--message-font-change|--moving-wait].
"""
import math
import pathlib
import shutil
import struct
import sys
import wave

def word(n):
    return struct.pack("<i", n)


def set_word(buf, i, n):
    struct.pack_into("<i", buf, i * 4, n)


def element(path, args):
    return b"\x08" + b"".join(
        b"\x02" + word(ty) + word(value)
        for ty, value in [(10, n) for n in path] + args
    )


def command(path, overload, args):
    return (element(path, args) + b"\x30" + word(overload) + word(len(args))
            + b"".join(word(ty) for ty, _ in reversed(args)) + word(0) + word(0))


def wait(ms):
    return command([54], 0, [(10, ms)])


def pack_scene(code, names):
    """Literal compiled scene and string-table format, matching existing fixture.rs."""
    idx = 132 + len(code)
    st = idx + 8 * len(names)
    ch = bytearray(st)
    ch[132:idx] = code
    units = 0
    for i, name in enumerate(names):
        struct.pack_into("<ii", ch, idx + 8 * i, units, len(name))
        units += len(name)
        for c in name:
            ch += struct.pack("<H", ord(c) ^ ((28807 * i) & 65535))
    flags = len(ch)
    ch += word(10) + word(20)
    lab = len(ch)
    ch += word(0)
    for i in range(3, 32, 2):
        set_word(ch, i, len(ch))
    for i, n in {0: 132, 1: 132, 2: len(code), 3: idx, 4: len(names), 5: st,
                 6: len(names), 7: lab, 8: 1, 9: lab, 10: 1, 31: flags, 32: 2}.items():
        set_word(ch, i, n)
    p = bytearray(100)
    struct.pack_into("<ii", p, 92, 0, 5)
    p += "start".encode("utf-16le")
    idx = len(p)
    p += word(0) + word(len(ch))
    base = len(p)
    p += ch
    for i, n in {0: 92, 1: 92, 3: 92, 5: 92, 7: 92, 9: 92, 11: 92,
                 13: 92, 14: 1, 15: 100, 16: 1, 17: idx, 18: 1, 19: base, 20: 1}.items():
        set_word(p, i, n)
    return p



modes = ("--message-key", "--message-auto", "--message-audio", "--message-font-change", "--moving-wait")
if len(sys.argv) not in (3, 4) or len(sys.argv) == 4 and sys.argv[3] not in modes:
    raise SystemExit("Usage: siglus_mwnd_next_fixture.py OUTPUT_ROOT FONT_TTF [" + "|".join(modes) + "]")
mode = sys.argv[3] if len(sys.argv) == 4 else ""
message_key = mode in ("--message-key", "--message-auto", "--message-audio", "--message-font-change")
moving_wait = mode == "--moving-wait"
root = pathlib.Path(sys.argv[1]).resolve()
root.mkdir(parents=True, exist_ok=True)
if moving_wait:
    # Same public Code operation descriptors as fixture.rs's authored
    # rect/hard wait: FRONT.OBJECT[0].CREATE_RECT then real X_EVE.SET
    # (value, duration, delay, speed) before independent KEYLIST.WAIT_FORCE.
    code = bytearray(b"\x01" + word(10))
    code += command([38, 2, -1, 0, 40], 0, [(10, x) for x in (0, 0, 64, 64, 224, 32, 64, 255, 1)])
    code += command([38, 2, -1, 0, 51, 0], 0, [(10, x) for x in (48, 96, 0, 0)])
    code += command([24, 1], 0, [])
    code += b"\x16"
    (root / "Scene.pck").write_bytes(pack_scene(code, []))
    (root / "Gameexe.ini").write_bytes(b'#SCREEN_SIZE=160,120\r\n#START_SCENE="start",0\r\n')
    print("Generated true native moving rectangle during hard WAIT")
    raise SystemExit(0)
font = root / "font"
font.mkdir(exist_ok=True)
shutil.copyfile(sys.argv[2], font / "AuditSans.ttf")
names = ["DejaVu Sans",
         "A clear morning lights the hallway. I check the clock, close the door, and take a deep breath before leaving.",
         "Zebras cross a quiet field after dusk."]
if mode == "--message-font-change":
    # Same mixed-script line after actual R/CLEAR/MSG_BLOCK and font
    # selection. Both primary faces have Latin ink; the engine resolves
    # CJK through its independent fallback path.
    serif = pathlib.Path(sys.argv[2]).with_name("DejaVuSerif.ttf")
    shutil.copyfile(serif, font / "AuditSerif.ttf")
    text = "A中A中A中A中A中A中A中A中A中A中"
    names = ["DejaVu Sans", text, text, "DejaVu Serif"]
# Actual current public Code::typed_command_overload descriptors.
# PRINT has an extra native DWORD read-flag index; without it the next
# opcode's first four bytes are consumed as read-flag and the VM hits NONE.
# MSG_BLOCK is the ordinary message-block start. CLEAR is deferred
# until the next MSG_BLOCK; use both, then the second distinct PRINT.
# WAIT_MSG is reveal-only, followed by actual KEYLIST.WAIT_FORCE.
# Enter release is the native hard-wait receipt, not a native R/PAGE receipt.
code = bytearray(b"\x01" + word(10))
code += command([64, 87], 0, [(20, 0)])
code += command([64, 25], 0, [(10, 32)])
code += command([59], 0, [])
code += command([84], 0, [])
if message_key:
    code += command([64, 21], 0, [])  # Actual SCRIPT.SET_MSG_ASYNC_MODE_ON.
if mode == "--message-auto":
    # Actual temporary SCRIPT auto mode. Native key-wait activity remains
    # visible, but native input observation must offer no manual wait.
    code += command([64, 0], 0, [])
    code += command([64, 60], 0, [(10, 0)])
    code += command([64, 61], 0, [(10, 4096)])
if mode == "--message-audio":
    # Isolated generated non-musical test tone, standard SE filename
    # command, no source game audio. Native audio work must be visible.
    names.append("urgal-text-calibration")
    code += command([45, 5], 0, [(20, 3)])
    audio = root / "wav"
    audio.mkdir(exist_ok=True)
    with wave.open(str(audio / "urgal-text-calibration.wav"), "wb") as wav:
        wav.setnchannels(2)
        wav.setsampwidth(2)
        wav.setframerate(48000)
        pcm = bytearray()
        for frame in range(48000 * 2):
            sample = int(9500 * math.sin(2 * math.pi * 440 * frame / 48000))
            pcm.extend(struct.pack("<hh", sample, sample))
        wav.writeframes(pcm)
code += command([12], 0, [(20, 1)]) + word(0)
if message_key:
    code += command([14], 0, [])  # Native R: reveal, message-key wait, then clear.
else:
    code += command([21], 0, [])
    code += command([24, 1], 0, [])
code += b"\x01" + word(20)
code += command([11], 0, [])
code += command([84], 0, [])
if mode == "--message-font-change":
    code += command([64, 87], 0, [(20, 3)])  # Actual SCRIPT font selection.
code += command([12], 0, [(20, 2)]) + word(1)
if message_key:
    code += command([115], 0, [])  # Native PAGE, independent message-key occurrence.
    code += command([24, 1], 0, [])  # The following independent hard wait.
else:
    code += command([21], 0, [])
    code += command([24, 1], 0, [])
code += b"\x16"
(root / "Scene.pck").write_bytes(pack_scene(code, names))
(root / "Gameexe.ini").write_bytes(b'#SCREEN_SIZE=800,600\r\n#START_SCENE="start",0\r\n#MWND.CNT=1\r\n#MWND.DEFAULT_MWND_NO=0\r\n')
print("Generated normal two-page MWND text lengths", len(names[1]), len(names[2]))
