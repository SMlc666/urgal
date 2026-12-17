"""Private, sample-exact continuity oracle for generated stereo PCM only."""
import struct

RATE = 44100
FRAME = 4
DURATION = 10
# An exact continuous pilot from 0.40 to 5.50 seconds contains both interior markers.
FIRST, LAST = (RATE * n // 100 for n in (40, 550))
MARKS = tuple(RATE * n // 100 for n in (63, 240, 458, 522))
TOKEN_FRAMES = 24


def waveform():
    data = bytearray(RATE * DURATION * FRAME)
    state = 0x6F13D8AB

    def sample():
        nonlocal state
        state ^= (state << 13) & 0xFFFFFFFF
        state ^= state >> 17
        state ^= (state << 5) & 0xFFFFFFFF
        # Nonzero channel-specific integer samples; no host DSP or float rounding.
        value = (state & 0xFFF) - 2048
        return value or 1

    for frame in range(FIRST, LAST):
        struct.pack_into("<hh", data, frame * FRAME, sample(), sample())
    return bytes(data)


def pilot(data, expected, committed):
    if not (0 < committed <= len(data) and committed % FRAME == len(data) % FRAME == 0):
        raise ValueError("pilot_extent")
    origin = None
    for label, mark in zip(("early", "bridge", "late", "tail"), MARKS):
        offset = mark * FRAME
        anchor = expected[offset:offset + TOKEN_FRAMES * FRAME]
        start = data.find(anchor)
        if start < 0:
            # With another 0.28 s of generated pilot still needed after the tail,
            # a missing anchor does not on its own prove a short capture.
            raise ValueError("pilot_" + label + "_absent")
        if start % FRAME or data.find(anchor, start + 1) >= 0:
            raise ValueError("pilot_" + label + "_ambiguous")
        candidate = start - offset
        if origin is None:
            origin = candidate
        elif candidate != origin:
            raise ValueError("pilot_offset_changed")
    first = origin + FIRST * FRAME
    last = origin + LAST * FRAME
    if first < 0 or last > len(data):
        raise ValueError("pilot_retained_short")
    if data[first:last] != expected[FIRST * FRAME:LAST * FRAME]:
        raise ValueError("pilot_payload_changed")
    if last > committed:
        raise ValueError("pilot_queue_prefix_short")
    return tuple(origin + MARKS[i] * FRAME for i in (0, 2))


def self_test():
    pat = waveform()
    prefix = bytes(173 * FRAME)
    cap = prefix + pat + bytes(239 * FRAME)
    pair = pilot(cap, pat, len(cap))
    assert pair == tuple(len(prefix) + MARKS[i] * FRAME for i in (0, 2))
    early_gap = len(prefix) + (MARKS[0] + 10 * TOKEN_FRAMES) * FRAME
    late = len(prefix) + (MARKS[2] + 6 * TOKEN_FRAMES) * FRAME
    short = len(prefix) + (MARKS[3] + 2 * TOKEN_FRAMES) * FRAME
    for control, committed, reason in (
        (cap[:early_gap] + bytes(2 * FRAME) + cap[early_gap:], len(cap), "pilot_offset_changed"),
        (cap[:early_gap] + cap[early_gap + FRAME:], len(cap) - FRAME, "pilot_offset_changed"),
        (cap[:early_gap] + bytes(FRAME) + cap[early_gap + FRAME:], len(cap), "pilot_payload_changed"),
        (cap[:late], late, "pilot_tail_absent"),
        (cap[:short], short, "pilot_retained_short"),
        (cap, short, "pilot_queue_prefix_short"),
        (cap + pat, len(cap), "pilot_early_ambiguous"),
    ):
        try:
            pilot(control, pat, committed)
        except ValueError as err:
            if str(err) == reason:
                continue
            raise
        raise AssertionError(reason)
