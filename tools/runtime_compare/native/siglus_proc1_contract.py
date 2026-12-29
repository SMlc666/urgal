"""Closed technical source facts, not a portable scene or input offer."""
import re
import struct

_SOURCE_START, _SOURCE_END = 0x63a470, 0x63b657
_IMAGE_BASE, _IMAGE_SIZE = 0x400000, 0x4c11000


def read_scheduler_source(image, file_size):
    """Read the admitted PE technical headers and unique scheduler code window.

    Caller retains the already hash/identity-verified read-only executable
    lease. Section names are not identities: require one raw-backed,
    non-overlapping read-only executable code mapping. Native known code
    pins are independently checked against its bytes before decoding.
    """
    def refusal(reason):
        return {"reason": reason}

    def read(at, count):
        if not (0 <= at <= file_size and 0 <= count <= file_size - at):
            raise ValueError("source_bounds")
        image.seek(at)
        raw = image.read(count)
        if len(raw) != count:
            raise ValueError("source_read")
        return raw

    def u16(raw, at):
        return struct.unpack_from("<H", raw, at)[0]

    def u32(raw, at):
        return struct.unpack_from("<I", raw, at)[0]

    try:
        dos = read(0, 64)
        pe = u32(dos, 0x3c)
        if dos[:2] != b"MZ" or not 0x40 <= pe <= 0x1000:
            return refusal("source_header")
        hdr = read(pe, 24)
        count, opt = u16(hdr, 6), u16(hdr, 20)
        if (hdr[:4] != b"PE\0\0" or u16(hdr, 4) != 0x14c
                or not 1 <= count <= 32 or not 0x70 <= opt <= 0x1000):
            return refusal("source_header")
        optional = read(pe + 24, opt)
        if (u16(optional, 0) != 0x10b or u32(optional, 28) != _IMAGE_BASE
                or u32(optional, 56) != _IMAGE_SIZE):
            return refusal("source_image")
        table_at = pe + 24 + opt
        table_end = table_at + count * 40
        headers = u32(optional, 60)
        if table_end > 0x10000 or headers < table_end or headers > file_size:
            return refusal("source_header")
        sections = read(table_at, count * 40)
        metadata = [tuple(u32(sections, i + a) for a in (8, 12, 16, 20, 36))
                    for i in range(0, len(sections), 40)]
    except (OSError, ValueError, struct.error, OverflowError):
        return refusal("source_header")

    # Select by the exact technical VA window first, never by the
    # file's arbitrary section-name bytes or a different section.
    lo, hi = _SOURCE_START - _IMAGE_BASE, _SOURCE_END - _IMAGE_BASE
    candidates = [i for i, (vsize, rva, _, _, _) in enumerate(metadata)
                  if rva <= lo < hi <= rva + vsize]
    if len(candidates) != 1:
        return refusal("source_section")
    selected = candidates[0]
    vsize, rva, raw_size, raw_at, flags = metadata[selected]
    if (rva < headers or rva + vsize > _IMAGE_SIZE
            or flags & 0x60000020 != 0x60000020 or flags & 0x80000000):
        return refusal("source_section")
    offset, width = lo - rva, hi - lo
    if (raw_at < headers or raw_at + raw_size > file_size
            or not 0 <= offset <= raw_size - width):
        return refusal("source_raw")
    for i, (ovsize, orva, osize, oat, _) in enumerate(metadata):
        if i == selected:
            continue
        if ovsize and orva < rva + vsize and rva < orva + ovsize:
            return refusal("source_section")
        if osize and oat < raw_at + raw_size and raw_at < oat + osize:
            return refusal("source_raw")
    try:
        raw = read(raw_at + offset, width)
    except (OSError, ValueError, OverflowError):
        return refusal("source_raw")
    return {"start": _IMAGE_BASE + rva, "end": _IMAGE_BASE + rva + vsize,
            "code": list(raw), "raw": {"offset": raw_at, "size": raw_size}}


_FIELDS = ("load", "branch", "handler", "site", "target")
_UNAVAILABLE = frozenset(("source_api", "source_header", "source_image",
                          "source_section", "source_raw", "source_pin", "source_decode"))
_REASONS = frozenset(("limit", "bounds", "decode", "loop", "condition", "indirect",
                      "call", "call_before", "return", "write", "opcode", "conflict")) | _UNAVAILABLE

# Only the first unresolved pre-type-load scheduler instruction can carry its bounded
# local decoder category. These codes contain no operand values. Mnemonics
# are the pinned x86 decoder's canonical spelling (or "other"); operand
# shapes encode type, width, access, base-register class, addressing mode
# and displacement category, plus at most three shapes/overflow marker.
_SHAPE = r"[rmix][1248abcdx][rwb0x][a-hnx][01sbx][zapslx]"
_OPCODE_DETAIL = re.compile(
    r"opcode_[a-z][a-z0-9_]{0,24}_m([0-3])([0-3][0-9a-f]{2})_o"
    rf"(?:0|{_SHAPE}(?:_{_SHAPE}){{0,2}}|{_SHAPE}_{_SHAPE}_{_SHAPE}_x)")


def _first_opcode_detail(row):
    reason = row["reason"]
    if type(reason) is not str or len(reason) > 62:
        return False
    m = _OPCODE_DETAIL.fullmatch(reason)
    return (m is not None and (m[1] != "0" or m[2] == "000")
            and _SOURCE_START <= row["site"] < _SOURCE_END and not row["hit"]
            and not any(row[k] for k in ("load", "branch", "handler", "target")))



def valid_source(row):
    if type(row) is not dict or row.keys() != {*_FIELDS, "reason", "hit"}:
        return False
    if not all(type(row[k]) is int and (row[k] == 0 or
                0x63a470 <= row[k] < 0x63b657) for k in _FIELDS[:-1]):
        return False
    if type(row["target"]) is not int or not (row["target"] == 0 or
                                              0x400000 <= row["target"] < 0x5011000):
        return False
    return (type(row["reason"]) is str and (row["reason"] in _REASONS or _first_opcode_detail(row))
            and type(row["hit"]) is bool
            and (row["reason"] not in (_UNAVAILABLE | {"conflict"}) or
                 not row["hit"] and not any(row[k] for k in _FIELDS))
            and bool(row["branch"]) == bool(row["handler"])
            and (not row["handler"] or row["load"] != 0)
            and (not row["hit"] or row["handler"] != 0)
            and ((row["reason"] == "call") == bool(row["target"]))
            and (not row["target"] or bool(row["handler"] and row["site"])))


def format_source(row):
    if row is None:
        return "none"
    if not valid_source(row):
        raise ValueError("unverified_proc1_source")
    return "_".join([*(f"{row[k]:x}" for k in _FIELDS),
                      str(int(row["hit"])), row["reason"]])


def valid_source_token(token, proc_type):
    if token == "none":
        return True
    if proc_type != "1":
        return False
    try:
        *words, hit, reason = token.split("_", 6)
        if len(words) != len(_FIELDS) or hit not in ("0", "1"):
            return False
        row = {k: int(v, 16) for k, v in zip(_FIELDS, words)}
        row.update(hit=hit == "1", reason=reason)
        return valid_source(row) and format_source(row) == token
    except (TypeError, ValueError):
        return False
