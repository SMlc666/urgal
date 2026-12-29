"""Pinned normal Move return dataflow, not a decoded instruction export.

Only classify the low byte returned *after* the four documented call sites.
Other register/local/flag values start unknown. An unmodelled instruction,
non-forward edge or non-singleton return is not a proof. The selected route,
hover, actual control ownership and queue closure are deliberately outside
this static question. No caller-supplied ranges and no instruction output.
"""
import hashlib
import re

from native.hy_sr_dispatch import EXE_SHA256
from inspect_hy_release_static import _BASE, _HEADERS, _MAX_FILE, _mapped_sections, _ROW, _TARGET

_START, _STOP = 0xD82E4, 0xD8408
_CALLER = 0x16D68
# Direct recursively selected node and direct VMT+44h calls, respectively.
_SITES = ((0xD8373, "held_child"), (0xD83DA, "idle_child"),
          (0xD8333, "held_leaf"), (0xD83F8, "idle_leaf"))
_PROLOGUE = b"\x55\x8b\xec\x83\xc4\xf0\x53\x56\x57"


def _rel(raw, pc):
    if len(raw) == 2 and (raw[0] == 0xEB or 0x70 <= raw[0] <= 0x7F):
        return pc + 2 + int.from_bytes(raw[1:], "little", signed=True)
    if len(raw) == 5 and raw[0] in (0xE8, 0xE9):
        return pc + 5 + int.from_bytes(raw[1:], "little", signed=True)
    if len(raw) == 6 and raw[0] == 0x0F and 0x80 <= raw[1] <= 0x8F:
        return pc + 6 + int.from_bytes(raw[2:], "little", signed=True)
    return None


def _target(arg):
    m = _TARGET.fullmatch(arg)
    return int(m[1], 16) - _BASE if m else None


def _code_rows(raw, decoded):
    if type(decoded) is not str or not 0 < len(decoded) <= 0x20000:
        return None
    rows = []
    for line in decoded.splitlines():
        if m := _ROW.fullmatch(line):
            pc = int(m[1], 16) - _BASE
            if not _START <= pc < _STOP or rows and not 0 < pc - rows[-1][0] <= 15:
                return None
            rows.append((pc, m[2].lower(), m[3].lower()))
    if not rows or rows[0][0] != _START or not 0 < _STOP - rows[-1][0] <= 15:
        return None
    return {pc: (nxt, op, arg, raw[pc - _START:nxt - _START])
            for (pc, op, arg), nxt in zip(rows, [p for p, _, _ in rows[1:]] + [_STOP])}


def _site_verified(rows, pc):
    preds = [(p, op, arg, raw) for p, (nxt, op, arg, raw) in rows.items() if nxt == pc]
    if len(preds) != 1 or pc not in rows:
        return False
    p, op, arg, raw = preds[0]
    if op != "call":
        return False
    if pc in (0xD8373, 0xD83DA):
        return raw[:1] == b"\xe8" and _rel(raw, p) == _START and _target(arg) == _START
    # Exact 3-byte call through [reg+44h], not a direct or different slot.
    if not (len(raw) == 3 and raw[0] == 0xFF and raw[1] & 0xF8 == 0x50
            and raw[1] & 7 != 4 and raw[2] == 0x44):
        return False
    reg = ("eax", "ecx", "edx", "ebx", "esp", "ebp", "esi", "edi")[raw[1] & 7]
    return re.fullmatch(rf"dword ptr \[{reg} \+ (?:0x44|68)\]", arg) is not None


def _modrm(raw, at=1):
    """Return the canonical GP register or plain EBP-local operand only."""
    if at >= len(raw):
        return None
    b = raw[at]; at += 1
    mod, src, rm = b >> 6, (b >> 3) & 7, b & 7
    if mod == 3:
        return src, ("r", rm), at
    # Only the stable 16-byte frame established at the pinned entry. A
    # different addressing mode might alias it, so never follow its writes.
    if rm != 5 or mod not in (1, 2):
        return None
    width = 1 if mod == 1 else 4
    if at + width > len(raw):
        return None
    off = int.from_bytes(raw[at:at + width], "little", signed=True)
    if not -16 <= off < 0:
        return None
    return src, ("m", off), at + width


def _return_value(rows, pc, incoming):
    # AL (and the other low bytes) only. Upper bytes stay unknown. For
    # dword writes the tracked low byte is exact but upper locals are lost.
    regs = [None] * 12
    regs[0] = incoming
    todo = [(pc, tuple(regs), (None,) * 16, None, True)]
    visited, returns = set(), set()
    while todo:
        entry = todo.pop()
        if entry in visited:
            continue
        visited.add(entry)
        if len(visited) > 1024:
            return "u"
        pc, reg, loc, z, frame = entry
        row = rows.get(pc)
        if row is None:
            return "u"
        nxt, op, arg, raw = row
        if not raw:
            return "u"
        reg, loc = list(reg), list(loc)
        b = raw[0]
        def idx(n, width):
            return n if width == 4 or n < 4 else n + 4
        def get(a, width):
            if a[0] == "r":
                return reg[idx(a[1], width)]
            return loc[a[1] + 16] if frame and -16 <= a[1] <= -width else None
        def put(a, width, value):
            nonlocal frame
            if a[0] == "r":
                n = a[1]; reg[idx(n, width)] = value
                if width == 4 and n < 4:
                    reg[n + 8] = None
                # No stack/frame-pointer mutation outside the admitted
                # epilogue. Do not interpret an unrelated RET as ours.
                return width != 4 or n not in (4, 5)
            if not frame or not -16 <= a[1] <= -width:
                return False
            i = a[1] + 16
            loc[i:i + width] = [value] + [None] * (width - 1)
            return True
        def enqueue(dst):
            if not pc < dst < _STOP or dst not in rows:
                return False
            todo.append((dst, tuple(reg), tuple(loc), z, frame))
            return True
        R = lambda n: ("r", n)
        # Admit only the complete pinned-prologue epilogue, as a single
        # terminal path. A jump into its middle, bad stack adjustment or
        # isolated RET is not proof of a normal return to the caller.
        epilogue = ((b"\x5f", "pop", "edi"), (b"\x5e", "pop", "esi"),
                    (b"\x5b", "pop", "ebx"), (b"\x8b\xe5", "mov", "esp, ebp"),
                    (b"\x5d", "pop", "ebp"), (b"\xc2\x04\x00", "ret", "4"))
        cursor = pc
        for expected, mnemonic, operand in epilogue:
            tail = rows.get(cursor)
            if tail is None or tail[3] != expected or tail[1] != mnemonic or (
                    tail[2] != operand and not (mnemonic == "ret" and tail[2] == "0x4")):
                break
            cursor = tail[0]
        else:
            if not frame: return "u"
            returns.add(reg[0]); continue
        if op in ("jmp", "je", "jz", "jne", "jnz") or op.startswith("j"):
            dst = _rel(raw, pc)
            if dst != _target(arg) or dst is None:
                return "u"
            cc = (b & 15) if 0x70 <= b <= 0x7F else (raw[1] & 15) if b == 0x0F else None
            if b in (0xEB, 0xE9) and op == "jmp":
                if not enqueue(dst): return "u"
                continue
            if cc is None or op == "jmp" or (cc == 4) != (op in ("je", "jz")) or (cc == 5) != (op in ("jne", "jnz")):
                return "u"
            take = z if cc == 4 else not z if cc == 5 and z is not None else None
            if (take is not False and not enqueue(dst)) or (take is not True and not enqueue(nxt)):
                return "u"
            continue
        if op == "call" and nxt in dict(_SITES) and _site_verified(rows, nxt):
            # A later documented ordinary recursive/leaf call may return
            # through this tail. Assume no register, flag or local value
            # survived it; only classify a result independently restored
            # by the subsequent raw instructions. Never follow its body.
            reg, loc, z = [None] * 12, [None] * 16, None
        elif op == "nop" and raw == b"\x90":
            pass
        elif op == "movzx" and raw[:2] == b"\x0f\xb6":
            m = _modrm(raw, 2)
            if m is None or m[2] != len(raw) or not put(R(m[0]), 4, get(m[1], 1)): return "u"
        elif op == "mov" and 0xB0 <= b <= 0xBF:
            width = 1 if b < 0xB8 else 4
            if len(raw) != 1 + width or not put(R(b & 7), width, raw[1]): return "u"
        elif op in ("mov", "xor", "test", "cmp") and b in (0x88, 0x89, 0x8A, 0x8B, 0x30, 0x31, 0x32, 0x33, 0x84, 0x85, 0x38, 0x39, 0x3A, 0x3B):
            m = _modrm(raw)
            expected = "mov" if b >= 0x88 else "test" if b >= 0x84 else "cmp" if b >= 0x38 else "xor"
            if m is None or m[2] != len(raw) or op != expected: return "u"
            n, a, _ = m
            width = 4 if b & 1 else 1
            dest, src = (R(n), a) if b & 2 else (a, R(n))
            x, y = get(dest, width), get(src, width)
            if op == "mov":
                if not put(dest, width, y): return "u"
            elif op == "xor":
                v = 0 if dest == src else x ^ y if x is not None and y is not None else None
                if not put(dest, width, v): return "u"
                z = True if dest == src else None if v is None or width == 4 and v == 0 else v == 0
            elif op == "test":
                v = x & y if x is not None and y is not None else None
                z = None if v is None or width == 4 and v == 0 else v == 0
            else:
                z = True if dest == src else None if x is None or y is None or width == 4 and x == y else x == y
        elif op in ("mov", "cmp") and b in (0xC6, 0xC7, 0x80, 0x81, 0x83):
            m = _modrm(raw)
            if m is None: return "u"
            n, a, at = m
            width = 1 if b in (0xC6, 0x80) else 4
            imm_width = 1 if b == 0x83 else width
            if at + imm_width != len(raw): return "u"
            v = raw[at]
            if op == "mov" and b in (0xC6, 0xC7) and n == 0:
                if not put(a, width, v): return "u"
            elif op == "cmp" and b in (0x80, 0x81, 0x83) and n == 7:
                x = get(a, width)
                z = None if x is None or width == 4 and x == v else x == v
            else: return "u"
        elif op == "cmp" and b == 0x3C and len(raw) == 2:
            z = None if reg[0] is None else reg[0] == raw[1]
        else:
            return "u"
        if not enqueue(nxt): return "u"
    return str(next(iter(returns))) if returns in ({0}, {1}) else "u"


def classify_return_dataflow(raw, decoded):
    unknown = {name: "uuu" for _, name in _SITES}
    if type(raw) is not bytes or len(raw) != _STOP - _START or not raw.startswith(_PROLOGUE):
        return unknown
    rows = _code_rows(raw, decoded)
    if rows is None:
        return unknown
    return {name: "".join(_return_value(rows, pc, a) for a in (0, 1, None))
            if _site_verified(rows, pc) else "uuu" for pc, name in _SITES}


def inspect_move_return(image, decode_fixed_move):
    """Caller holds the existing pinned Windows immutable source lease."""
    unknown = {name: "uuu" for _, name in _SITES}
    if (type(image) is not bytes or not _HEADERS <= len(image) <= _MAX_FILE
            or hashlib.sha256(image).hexdigest() != EXE_SHA256):
        return unknown
    try:
        maps = _mapped_sections(image)
        code = [offset - rva for rva, end, offset, flags in maps
                if flags & 0x60000020 == 0x60000020 and rva <= _CALLER and _STOP <= end]
        if len(code) != 1:
            return unknown
        base = code[0]
        caller = image[base + _CALLER:base + _CALLER + 5]
        if caller[:1] != b"\xe8" or _rel(caller, _CALLER) != _START:
            return unknown
        return classify_return_dataflow(image[base + _START:base + _STOP], decode_fixed_move())
    except Exception:
        # The fixed decoder can fail; no private decoder text or source
        # details leave the existing inspector.
        return unknown
