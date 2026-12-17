"""Read-only first-letter checkpoint for the pinned original Symphonic Rain.

The caller supplies a fixed read from its own authenticated child. No process
discovery, attach, input, image acquisition, or arbitrary profile descriptors.
"""
import struct

EXE_SHA256 = "2acc9a82f7b766919f6416f69665be12a43723286696c76fc9cb13be8b64337f"
ADAPTER = "hy_sr_native_v1"
FINGERPRINT = "sha256:" + EXE_SHA256
IMAGE_BASE = 0x400000
IMAGE_SIZE = 0x251000
SNAPSHOT_RVA = 0x1DFFF4
AVG_SLOT_RVA = 0x187AB8
AVG_VTABLE_RVA = 0x188204
SUBWIN_VTABLE_RVA = 0x1875EC
PANEL_VTABLE_RVA = 0x1C9D20
BUTTON_VTABLE_RVA = 0x1C9E94
_IDENTITY = (1, 0x306B85E3, 134, 0, 0)


class EvidenceUnavailable(ValueError):
    """The authenticated observation could not be acquired."""


def header(available):
    return {"schema": 1, "adapter": ADAPTER, "fingerprint": FINGERPRINT,
            "status": "ready" if available else "unavailable"}


def observe_letter_wait(read, *, base, exe_sha256):
    """Return a normalized row for a settled, active NovelWait or None."""
    if type(base) is not int or base != IMAGE_BASE or exe_sha256 != EXE_SHA256:
        raise EvidenceUnavailable("unsupported_build")

    def exact(address, size):
        data = read(address, size)
        if type(data) is not bytes or len(data) != size:
            raise EvidenceUnavailable("short_native_read")
        return data

    def word(address):
        return struct.unpack("<I", exact(address, 4))[0]

    snap = base + SNAPSHOT_RVA

    def wait():
        return (exact(snap + 0x95C, 4) == b"a01\0"
                and struct.unpack("<IIiBB", exact(snap + 0xDA4, 14)) == _IDENTITY
                and exact(snap, 1) == b"\x01")

    if not wait():
        return None

    def typed(slot, vtable, size):
        obj = word(slot)
        if (obj & 3 or not 0x10000 <= obj <= 0x80000000 - size
                or not (obj + size <= base or obj >= base + IMAGE_SIZE)
                or word(obj) != base + vtable):
            return None
        return obj

    def panel_state():
        avg = typed(base + AVG_SLOT_RVA, AVG_VTABLE_RVA, 0x78)
        if avg is None or exact(avg + 0x54, 1) != b"\x01":
            return None
        sub = typed(avg + 0x74, SUBWIN_VTABLE_RVA, 0x100)
        if sub is None:
            return None
        panel = typed(sub + 0xA8, PANEL_VTABLE_RVA, 0x78)
        marker = typed(sub + 0xFC, BUTTON_VTABLE_RVA, 0x78)
        if (panel is None or marker is None or len({avg, sub, panel, marker}) != 4
                or word(marker + 0x2C) != panel
                or exact(panel + 0x24, 2) != b"\x01\x01"
                or exact(marker + 0x24, 2) != b"\x01\x01"):
            return None
        return avg, sub, panel, marker

    panel = panel_state()
    # A passive poll can overlap a frame update. Accept only a persistent
    # wait with both the same typed controls and cursor around the read.
    if panel is None or not wait() or panel_state() != panel or not wait():
        return None
    return {"event": "dialogue.waiting", "t_us": 0, "fields": {"style": "letter"}}
