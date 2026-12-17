"""Title and new-game checkpoint decoder for one original Yosuga build.

No process discovery, memory scanner, launch, debugger control or write. The
caller supplies a stopped-thread sample and exact reads from the process it
launched and authenticated. The offsets are code, not profile inputs.
"""

import struct

EXE_SHA256 = "dcfda53443f02fead45a1bee1ae6998e75c2f499cc046f76548dc85614bf4aaf"
CSX_SHA256 = "157be9eb39cdc2d3cb654096340ca686f4ef48ac7fd7a6255673ba5f0c79afb6"
ADAPTER = "entis_yosuga_native_v1"
FINGERPRINT = "sha256:" + EXE_SHA256
IMAGE_BASE = 0x400000
POLL_RVA = 0x5BCC0
SCENE_ENTRY_RVA = 0x1AA50
CALLER_RVAS = frozenset({0x485D5, 0x48615})
CONTEXT_VTABLE_RVA = 0x12A1C8
FRAME_VTABLE_RVA = 0x12CC54
INTEGER_VTABLE_RVA = 0x129DA0
IMAGE_LENGTH = 0xC6EB1A

_NATIVE_CALL = bytes((8, 2)) + struct.pack("<II", 4, 10) + "GetCommand".encode("utf-16-le")
_TITLE_CALL = bytes((8, 5)) + struct.pack("<II", 2, 10) + "GetCommand".encode("utf-16-le")


_STORY_CALL = bytes((8, 5)) + struct.pack("<II", 1, 12) + "ScenarioLoop".encode("utf-16-le")
_NEW_SCENE_ARG = bytes((2, 0, 6)) + struct.pack("<I", 7) + "00_Z000".encode("utf-16-le")


class EvidenceUnavailable(Exception):
    """Malformed or unsupported observation; the reason contains no addresses."""


def header(available: bool) -> dict:
    return {"schema": 1, "adapter": ADAPTER, "fingerprint": FINGERPRINT,
            "status": "ready" if available else "unavailable"}


def _bounded(address: int, width: int) -> bool:
    return type(address) is int and 0x10000 <= address <= 0x1_0000_0000 - width


def _site(base, eip, rva, exe_sha256, csx_sha256):
    if (exe_sha256, csx_sha256) != (EXE_SHA256, CSX_SHA256):
        raise EvidenceUnavailable("unsupported_build")
    if type(base) is not int or base != IMAGE_BASE:
        raise EvidenceUnavailable("unsupported_module")
    return type(eip) is int and eip == base + rva


def _reads(read):
    def exact(address, count):
        if not _bounded(address, count):
            raise EvidenceUnavailable("invalid_address")
        try:
            data = read(address, count)
        except OSError as exc:
            raise EvidenceUnavailable("read_failed") from exc
        if type(data) is not bytes or len(data) != count:
            raise EvidenceUnavailable("short_read")
        return data

    def words(address, count=1):
        if type(address) is not int or address & 3:
            raise EvidenceUnavailable("unaligned_address")
        return struct.unpack("<" + "I" * count, exact(address, 4 * count))

    return exact, words


def _image(words, context):
    script = words(context + 0x0C)[0]
    if not _bounded(script, 0x0C):
        raise EvidenceUnavailable("missing_script_image")
    image, size = words(script + 0x04, 2)
    if size != IMAGE_LENGTH or not _bounded(image, size):
        raise EvidenceUnavailable("unexpected_script_image")
    return image


def observe_title(read, *, base: int, eip: int, esp: int, edi: int,
                  exe_sha256: str, csx_sha256: str) -> dict | None:
    """Return a fixed row, None for a non-title poll, or EvidenceUnavailable.

    Read only fixed slices from the native poll call chain. A valid native
    poll can originate in another scene even at the exact same script PC.
    The saved immediate caller continuation is a necessary discriminator.
    """
    if not _site(base, eip, POLL_RVA, exe_sha256, csx_sha256):
        return None
    exact, words = _reads(read)
    if words(esp)[0] - base not in CALLER_RVAS:
        return None
    if not _bounded(edi, 0xC8):
        raise EvidenceUnavailable("invalid_context")
    if words(edi)[0] != base + CONTEXT_VTABLE_RVA:
        raise EvidenceUnavailable("unexpected_context_type")
    if words(edi + 0xBC)[0] != 0x8B40:
        return None  # A direct/native-callback poll bypassing the script wrapper.
    image = _image(words, edi)
    if exact(image + 0x8B22, len(_NATIVE_CALL)) != _NATIVE_CALL:
        raise EvidenceUnavailable("unexpected_native_call")

    frames, depth = words(edi + 0x60, 2)
    values, used = words(edi + 0x30, 2)
    if not (1 <= depth <= 128 and 1 <= used <= 4096
            and _bounded(frames, depth * 4) and _bounded(values, used * 4)):
        raise EvidenceUnavailable("unexpected_stack_bounds")
    frame = words(frames + (depth - 1) * 4)[0]
    if not _bounded(frame, 0x40) or words(frame)[0] != base + FRAME_VTABLE_RVA:
        raise EvidenceUnavailable("unexpected_script_frame")
    boundary = words(frame + 0x3C)[0]
    if not 1 <= boundary <= used:
        raise EvidenceUnavailable("unexpected_frame_boundary")
    caller = words(values + (boundary - 1) * 4)[0]
    if not _bounded(caller, 0x20) or words(caller, 2) != (base + INTEGER_VTABLE_RVA, 4):
        raise EvidenceUnavailable("unexpected_return_type")
    if words(caller + 0x1C)[0] != 0x2702F:
        return None  # Existing native poll from e.g. story, options, or selection.
    if exact(image + 0x27011, len(_TITLE_CALL)) != _TITLE_CALL:
        raise EvidenceUnavailable("unexpected_title_call")

    return {"event": "scene.ready", "t_us": 0, "fields": {"scene": "title"}}


def observe_new_game(read, *, base: int, eip: int, eax: int, ebp: int, t_us: int,
                     exe_sha256: str, csx_sha256: str) -> dict | None:
    """Recognize only Starting's new-game transfer, not Continue or re-entry.

    At this site the dispatcher has stored the resolved image PC. Its saved
    immediate continuation is still the top typed value, before Enter
    normally pushes the callee frame.
    """
    if not _site(base, eip, SCENE_ENTRY_RVA, exe_sha256, csx_sha256):
        return None
    if type(eax) is not int or eax != 0x8F83:
        return None
    if type(t_us) is not int or not 0 < t_us < (1 << 63):
        raise EvidenceUnavailable("invalid_route_clock")

    exact, words = _reads(read)
    if not _bounded(ebp, 0xC8):
        raise EvidenceUnavailable("invalid_context")
    if words(ebp)[0] != base + CONTEXT_VTABLE_RVA:
        raise EvidenceUnavailable("unexpected_context_type")
    if words(ebp + 0xBC)[0] != eax:
        raise EvidenceUnavailable("uncommitted_script_transfer")
    values, used = words(ebp + 0x30, 2)
    if not 1 <= used <= 4096 or not _bounded(values, used * 4):
        raise EvidenceUnavailable("unexpected_stack_bounds")
    caller = words(values + (used - 1) * 4)[0]
    if not _bounded(caller, 0x20) or words(caller, 2) != (base + INTEGER_VTABLE_RVA, 4):
        raise EvidenceUnavailable("unexpected_return_type")
    if words(caller + 0x1C)[0] != 0x251EB:
        return None
    image = _image(words, ebp)
    if (exact(image + 0x251C9, len(_STORY_CALL)) != _STORY_CALL
            or exact(image + 0x251B4, len(_NEW_SCENE_ARG)) != _NEW_SCENE_ARG):
        raise EvidenceUnavailable("unexpected_new_game_call")

    return {"event": "scene.entered", "t_us": t_us, "fields": {"scene": "00_Z000"}}
