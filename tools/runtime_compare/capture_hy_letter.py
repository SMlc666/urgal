"""Capture original Symphonic Rain's first letter after one native Start click."""
import argparse
import json
import struct
import sys

from adapters import hy_sr_native as hy
from native import windows_pe32_capture as win
from native.windows_game_input import tap_owned_client

TITLE_WAIT_RVA = 0x1FEC9
TITLE_HANDLE_RVA = 0x1DC75C
TITLE_SLOT_RVA = 0x18A080
TITLE_VTABLE_RVA = 0x18A4E4


def _title(read, *, base, eip, **_):
    if base != hy.IMAGE_BASE or eip != base + TITLE_WAIT_RVA:
        return None

    def word(addr):
        return struct.unpack("<I", read(addr, 4))[0]

    if word(base + TITLE_HANDLE_RVA) != base + TITLE_SLOT_RVA:
        return None
    form = word(base + TITLE_SLOT_RVA)
    if not 0x10000 <= form <= 0x7FFFFFFF - 0xD8 or form & 3:
        return None
    if word(form) != base + TITLE_VTABLE_RVA:
        return None
    button = word(form + 0x58)
    if not 0x10000 <= button <= 0x7FFFFFFF - 0x78 or button & 3 or word(form + 0xAC) != button:
        return None
    if word(button) != base + hy.BUTTON_VTABLE_RVA or read(button + 0x24, 2) != b"\x01\x01":
        return None
    return {"event": "scene.ready", "t_us": 0, "fields": {"scene": "title"}}


def _letter(read, *, base):
    return hy.observe_letter_wait(read, base=base, exe_sha256=hy.EXE_SHA256)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("game")
    a = parser.parse_args()
    result, reason = win.observe(
        a.game, files=(("SR.exe", hy.EXE_SHA256),), site_rva=TITLE_WAIT_RVA, observe_site=_title,
        follow=win.Follow(None, _letter,
                          lambda pid: tap_owned_client(pid, size=(640, 480), point=(103, 48))))
    ready = isinstance(result, list) and len(result) == 2
    print(json.dumps(hy.header(ready), separators=(",", ":")))
    if not ready:
        print(reason, file=sys.stderr)
        return 2
    # Title proof only admitted Start; the independent Hy route measures
    # exactly the first settled authored letter wait.
    print(json.dumps(result[1], separators=(",", ":")))
    print('{"end":true}')
    return 0


if __name__ == "__main__":
    sys.exit(main())
