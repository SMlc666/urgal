"""Closed technical source facts, not a portable scene or input offer."""
import struct

_SOURCE_START, _SOURCE_END = 0x63a470, 0x63b657
_IMAGE_BASE, _IMAGE_SIZE = 0x400000, 0x4c11000


def read_scheduler_source(image, file_size):
    """Read only the admitted PE headers and exact scheduler .text window.

    Caller retains the already hash/identity-verified read-only executable
    lease. The returned technical bytes stay inside the owned native runner;
    only the independently validated scalar source result can leave it.
    """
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
            return None
        hdr = read(pe, 24)
        count, opt = u16(hdr, 6), u16(hdr, 20)
        if (hdr[:4] != b"PE\0\0" or u16(hdr, 4) != 0x14c
                or not 1 <= count <= 32 or not 0x70 <= opt <= 0x1000):
            return None
        optional = read(pe + 24, opt)
        if (u16(optional, 0) != 0x10b or u32(optional, 28) != _IMAGE_BASE
                or u32(optional, 56) != _IMAGE_SIZE):
            return None
        table_at = pe + 24 + opt
        table_end = table_at + count * 40
        if table_end > 0x10000 or u32(optional, 60) < table_end:
            return None
        sections = read(table_at, count * 40)
        texts = [sections[i:i + 40] for i in range(0, len(sections), 40)
                 if sections[i:i + 8] == b".text\0\0\0"]
        if len(texts) != 1:
            return None
        text = texts[0]
        vsize, rva, raw_size, raw_at = (u32(text, a) for a in (8, 12, 16, 20))
        flags = u32(text, 36)
        start, end = _IMAGE_BASE + rva, _IMAGE_BASE + rva + vsize
        offset = _SOURCE_START - start
        width = _SOURCE_END - _SOURCE_START
        if (not _IMAGE_BASE <= start <= _SOURCE_START < _SOURCE_END <= end <= _IMAGE_BASE + _IMAGE_SIZE
                or flags & 0x60000020 != 0x60000020 or flags & 0x80000000
                or raw_at < u32(optional, 60) or raw_at + raw_size > file_size
                or not 0 <= offset <= raw_size - width):
            return None
        for i in range(0, len(sections), 40):
            other = sections[i:i + 40]
            if other == text:
                continue
            ovsize, orva, osize, oat = (u32(other, a) for a in (8, 12, 16, 20))
            if ((ovsize and orva < rva + vsize and rva < orva + ovsize)
                    or (osize and oat < raw_at + raw_size and raw_at < oat + osize)):
                return None
        raw = read(raw_at + offset, width)
        return {"start": start, "end": end, "code": list(raw)}
    except (OSError, ValueError, struct.error, OverflowError):
        return None


_FIELDS = ("load", "branch", "handler", "site", "target")
_UNAVAILABLE = frozenset(("source_api", "source_section", "source_decode"))
_REASONS = frozenset(("limit", "bounds", "decode", "loop", "condition", "indirect",
                      "call", "call_before", "return", "write", "opcode")) | _UNAVAILABLE


def valid_source(row):
    if type(row) is not dict or row.keys() != {*_FIELDS, "reason", "hit"}:
        return False
    if not all(type(row[k]) is int and (row[k] == 0 or
                0x63a470 <= row[k] < 0x63b657) for k in _FIELDS[:-1]):
        return False
    if type(row["target"]) is not int or not (row["target"] == 0 or
                                              0x400000 <= row["target"] < 0x5011000):
        return False
    return (type(row["reason"]) is str and row["reason"] in _REASONS
            and type(row["hit"]) is bool
            and (row["reason"] not in _UNAVAILABLE or not row["hit"] and not any(row[k] for k in _FIELDS))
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
