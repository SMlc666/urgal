"""Read-only QA of one fixed, pinned Hy/SR release worker slice."""
import hashlib
import re
import struct

from native.hy_sr_dispatch import EXE_SHA256

# Public Hy layout and the adjacent documented move and release sites.
_BASE, _IMAGE_SIZE, _HEADERS, _MAX_FILE = 0x400000, 0x251000, 0x600, 3_000_000
_START, _STOP = 0x16B80, 0x16DC0
_MOVE, _RELEASE = (0x16D55, 0xD82E4), (0x16DAA, 0xD8800)
_COFF = struct.Struct("<4sHHIIIHH")
_SECTION = struct.Struct("<8sIIIIIIHHI")
_ROW = re.compile(r"^\s*([0-9a-f]{1,8}):\s*([a-z][a-z0-9.]*|<unknown>|\(bad\))\s*(.*?)\s*$", re.I)
_TARGET = re.compile(r"^(0x[0-9a-f]{1,8})(?:\s*<[^>\r\n]{1,160}>)?$")
_REG = r"(?:eax|ecx|edx|ebx|ebp|esi|edi)"
_REGS = ("eax", "ecx", "edx", "ebx", "esp", "ebp", "esi", "edi")


class _Refused(Exception):
    pass


def _need(condition, reason):
    if not condition:
        raise _Refused(reason)


def _mapped_sections(image, *, file_size=None):
    invalid = "pe_layout_unverified"
    bound = len(image) if file_size is None else file_size
    _need(type(bound) is int and _HEADERS <= len(image) <= bound <= _MAX_FILE, invalid)
    _need(image[:2] == b"MZ" and struct.unpack_from("<I", image, 0x3C)[0] == 0x200, invalid)
    sig, machine, count, _, _, _, opt, flags = _COFF.unpack_from(image, 0x200)
    _need(sig == b"PE\0\0" and machine == 0x14C and count == 8 and opt == 0xE0
          and not flags & 0x21, invalid)
    p = 0x200 + _COFF.size
    _need(struct.unpack_from("<H", image, p)[0] == 0x10B
          and struct.unpack_from("<I", image, p + 16)[0] == 0x1000
          and struct.unpack_from("<I", image, p + 28)[0] == _BASE
          and struct.unpack_from("<II", image, p + 56) == (_IMAGE_SIZE, _HEADERS)
          and struct.unpack_from("<I", image, p + 92)[0] == 16, invalid)
    raw, loaded, sections = [], [], []
    for i in range(count):
        _, virtual, rva, size, offset, _, _, _, _, flags = _SECTION.unpack_from(image, p + opt + i * 40)
        _need(virtual and _HEADERS <= rva < rva + virtual <= _IMAGE_SIZE, invalid)
        loaded.append((rva, rva + virtual))
        if not size:
            continue
        _need(_HEADERS <= offset < offset + size <= bound, invalid)
        raw.append((offset, offset + size))
        end = rva + min(virtual, size)
        sections.append((rva, end, offset, flags))
    for spans in (sorted(raw), sorted(loaded)):
        _need(all(a[1] <= b[0] for a, b in zip(spans, spans[1:])), invalid)
    return sections


def _code_slice(image):
    code = [offset + _START - rva for rva, end, offset, flags in _mapped_sections(image)
            if (flags & 0x60000020 == 0x60000020 and rva <= _START < _STOP <= end
                and all(rva <= dst < end for _, dst in (_MOVE, _RELEASE)))]
    _need(len(code) == 1, "worker_mapping_unverified")
    return image[code[0]:code[0] + _STOP - _START]


def _require_raw_call(raw, label, pc, dst):
    i = pc - _START
    _need(raw[i:i + 1] == b"\xe8", f"{label}_raw_opcode_unverified")
    _need(pc + 5 + struct.unpack_from("<i", raw, i + 1)[0] == dst, f"{label}_raw_target_unverified")


def _decode_worker_rows(decode_fixed_worker):
    try:
        decoded = decode_fixed_worker()
    except Exception:
        raise _Refused("decoder_unverified") from None
    return _rows(decoded)


def _rows(output):
    _need(type(output) is str and 0 < len(output) <= 0x20000, "decoder_unverified")
    rows = []
    for line in output.splitlines():
        if match := _ROW.fullmatch(line):
            pc = int(match[1], 16) - _BASE
            _need(_START <= pc < _STOP and (not rows or 0 < pc - rows[-1][0] <= 15), "decoder_unverified")
            rows.append((pc, match[2].lower(), match[3].lower()))
    _need(rows and rows[0][0] == _START, "decoder_unverified")
    return rows


def _target(text):
    m = _TARGET.fullmatch(text)
    return int(m[1], 16) - _BASE if m else None


def _require_decoded_call(rows, label, pc, dst):
    for i, (address, op, operand) in enumerate(rows):
        if address == pc:
            _need(op == "call", f"{label}_decoded_opcode_unverified")
            _need(_target(operand) == dst, f"{label}_decoded_target_unverified")
            _need(i + 1 < len(rows) and rows[i + 1][0] == pc + 5, f"{label}_decoded_width_unverified")
            return
    raise _Refused(f"{label}_decoded_site_unverified")


def _jne(raw, pc):
    i = pc - _START
    if raw[i:i + 1] == b"\x75" and i + 2 <= len(raw):
        return 2, pc + 2 + struct.unpack_from("<b", raw, i + 1)[0]
    if raw[i:i + 2] == b"\x0f\x85" and i + 6 <= len(raw):
        return 6, pc + 6 + struct.unpack_from("<i", raw, i + 2)[0]
    return 0, None


def _relative_transfer(raw, pc):
    """Check only the near branches/calls needed to reject alternate entries."""
    i = pc - _START
    op = raw[i]
    if op in (0xE8, 0xE9):
        width, operand = 5, 1
    elif op == 0x0F and i + 1 < len(raw) and 0x80 <= raw[i + 1] <= 0x8F:
        width, operand = 6, 2
    elif op == 0xEB or 0x70 <= op <= 0x7F or 0xE0 <= op <= 0xE3:
        width, operand = 2, 1
    else:
        return None
    if i + width > len(raw):
        return None
    dst = pc + width + int.from_bytes(raw[i + operand:i + width], "little", signed=True)
    return width, dst, op == 0xE8


def _review_move_call(rows, raw):
    """Classify only observed direct calls; never substitute a move anchor."""
    reference, target = _MOVE
    endings = []
    for i, (pc, op, operand) in enumerate(rows):
        # An E8 within another instruction is not a decoded row. Treat a
        # disagreement in either direction at a row as malformed evidence.
        offset = pc - _START
        raw_move = raw[offset:offset + 1] == b"\xe8" and _relative_transfer(raw, pc) == (5, target, True)
        decoded_move = op == "call" and _target(operand) == target
        if not (raw_move or decoded_move):
            continue
        end = pc + 5
        if not (raw_move and decoded_move and i + 1 < len(rows) and rows[i + 1][0] == end):
            return "move_call_malformed"
        endings.append(end)
    if not endings:
        return "move_call_not_observed"
    if len(endings) != 1:
        return "move_call_ambiguous"
    return "move_call_ends_at_reference" if endings[0] == reference else "move_call_elsewhere"


def _mem(op, field, base, disp):
    # Encode only one canonical no-index spelling per local operand.
    mode, rest = ((0, b"") if not disp and base != "ebp" else (1, bytes([disp]))
                  if disp <= 127 else (2, struct.pack("<i", disp)))
    return bytes([op, (mode << 6) | (field << 3) | _REGS.index(base)]) + rest


def _local_front_order(rows, raw):
    # This is a local fall-through fact, not a general x86 flow/alias analysis,
    # or an inference about the worker ABI, its lock, or producer record identity.
    idx = next(i for i, r in enumerate(rows) if r[0] == _RELEASE[0])
    if idx < 7:
        return "unverified"
    block = [(pc, op, re.sub(r"\s+", "", text)) for pc, op, text in rows[idx - 7:idx]]
    front, kind, branch, x, y, write_a, write_b = block
    regs = re.fullmatch(rf"({_REG}),dwordptr\[({_REG})\+(?:0x360|864)\]", front[2])
    if front[1] != "mov" or not regs or regs[1] == regs[2]:
        return "unverified"
    slot, queue = regs.groups()
    if kind[1] != "cmp" or not re.fullmatch(rf"byteptr\[{slot}\],(?:0x2|2)", kind[2]):
        return "unverified"
    length, skip = _jne(raw, branch[0])
    if (branch[1] not in ("jne", "jnz") or not length or x[0] != branch[0] + length
            or _target(branch[2]) != skip or skip < _RELEASE[0] + 5 or skip not in {r[0] for r in rows}):
        return "unverified"
    rx = re.fullmatch(rf"({_REG}),dwordptr\[{slot}\+(?:0x4|4)\]", x[2])
    ry = re.fullmatch(rf"({_REG}),dwordptr\[{slot}\+(?:0x8|8)\]", y[2])
    if x[1] != "mov" or y[1] != "mov" or not rx or not ry or len({slot, queue, rx[1], ry[1]}) != 4:
        return "unverified"
    f = rf"dwordptr\[{queue}\+(?:0x360|864)\],(?:0x18|24)"
    n = rf"dwordptr\[{queue}\+(?:0x388|904)\]"
    writes = (write_a, write_b)
    roles = [("front" if op == "add" and re.fullmatch(f, arg) else
              "count" if op == "dec" and re.fullmatch(n, arg)
              or op == "sub" and re.fullmatch(n + r",(?:0x1|1)", arg) else "")
             for _, op, arg in writes]
    if set(roles) != {"front", "count"}:
        return "unverified"
    expected = [_mem(0x8B, _REGS.index(slot), queue, 0x360), _mem(0x80, 7, slot, 0) + b"\x02",
                raw[branch[0] - _START:branch[0] - _START + length],
                _mem(0x8B, _REGS.index(rx[1]), slot, 4), _mem(0x8B, _REGS.index(ry[1]), slot, 8)]
    for _, op, _ in writes:
        expected.append(_mem(0x83, 0, queue, 0x360) + b"\x18" if op == "add" else
                        _mem(0xFF, 1, queue, 0x388) if op == "dec" else _mem(0x83, 5, queue, 0x388) + b"\x01")
    boundaries = [row[0] for row in block] + [_RELEASE[0]]
    if any(raw[a - _START:b - _START] != spelling
           for a, b, spelling in zip(boundaries, boundaries[1:], expected)):
        return "unverified"
    # This only checks transfers visible from the decoded worker window,
    # not all callers to this code. Require raw/text agreement before treating
    # any visible direct branch/call as skipping the local interior.
    successors = [r[0] for r in rows[1:]] + [_STOP]
    for (pc, op, arg), next_pc in zip(rows, successors):
        if front[0] <= pc <= _RELEASE[0]:
            continue
        is_call = op in ("call", "lcall", "callf")
        described = is_call or op.startswith(("j", "ljmp", "loop"))
        edge = _relative_transfer(raw, pc)
        if not described and edge is None:
            continue
        if not described or edge is None:
            return "unverified"
        width, dst, raw_call = edge
        if (pc + width != next_pc or raw_call != is_call or _target(arg) != dst
                or front[0] < dst <= _RELEASE[0]):
            return "unverified"
    return "local_front_and_count_before_call"


def inspect_worker(image, decode_fixed_worker):
    """Verify the caller's authenticated, immutably leased SR.exe.

    The trusted callback decodes only this fixed worker window of that same
    file, using Intel LLVM text without raw columns. No path or range arrives
    from a profile; this library neither opens files nor starts the decoder.
    """
    if (type(image) is not bytes or not _HEADERS <= len(image) <= _MAX_FILE
            or hashlib.sha256(image).hexdigest() != EXE_SHA256):
        return {"status": "unavailable", "reason": "unsupported_original_build"}
    try:
        raw = _code_slice(image)
        _require_raw_call(raw, "release", *_RELEASE)
        move_raw_refusal = None
        try:
            _require_raw_call(raw, "move", *_MOVE)
        except _Refused as exc:
            move_raw_refusal = str(exc)
        try:
            rows = _decode_worker_rows(decode_fixed_worker)
            _require_decoded_call(rows, "release", *_RELEASE)
        except _Refused as exc:
            if move_raw_refusal is None:
                raise
            release_review = str(exc)
        else:
            release_review = "release_decoded_matched"
        if move_raw_refusal is not None:
            # The exact release observation cannot repair the move anchor
            # or admit either the paired call proof or the local-order check.
            result = {"status": "unavailable", "reason": move_raw_refusal, "release_review": release_review}
            if release_review == "release_decoded_matched":
                result["move_review"] = _review_move_call(rows, raw)
            return result
        _require_decoded_call(rows, "move", *_MOVE)
    except _Refused as exc:
        return {"status": "unavailable", "reason": str(exc)}
    return {"status": "static_review", "dispatch": "type2_call_site_verified",
            "record_order": _local_front_order(rows, raw)}



# Fixed normal Move return classification. Only classify the low byte after
# the four documented call sites. Other registers/locals/flags start unknown.
# An unmodelled instruction, non-forward edge, or non-singleton return is
# not proof; selected route/hover/WAIT/queue closure are outside this static
# question. No caller-supplied ranges and no instruction output.
_MOVE_START, _MOVE_STOP = 0xD82E4, 0xD8408
_MOVE_CALLER = 0x16D68
# Direct recursively selected node and direct VMT+44h calls, respectively.
_MOVE_SITES = ((0xD8373, "held_child"), (0xD83DA, "idle_child"),
          (0xD8333, "held_leaf"), (0xD83F8, "idle_leaf"))
_MOVE_PROLOGUE = b"\x55\x8b\xec\x83\xc4\xf0\x53\x56\x57"


def _move_rel(raw, pc):
    if len(raw) == 2 and (raw[0] == 0xEB or 0x70 <= raw[0] <= 0x7F):
        return pc + 2 + int.from_bytes(raw[1:], "little", signed=True)
    if len(raw) == 5 and raw[0] in (0xE8, 0xE9):
        return pc + 5 + int.from_bytes(raw[1:], "little", signed=True)
    if len(raw) == 6 and raw[0] == 0x0F and 0x80 <= raw[1] <= 0x8F:
        return pc + 6 + int.from_bytes(raw[2:], "little", signed=True)
    return None


def _move_rows(raw, decoded):
    if type(decoded) is not str or not 0 < len(decoded) <= 0x20000:
        return None
    rows = []
    for line in decoded.splitlines():
        if m := _ROW.fullmatch(line):
            pc = int(m[1], 16) - _BASE
            if not _MOVE_START <= pc < _MOVE_STOP or rows and not 0 < pc - rows[-1][0] <= 15:
                return None
            rows.append((pc, m[2].lower(), m[3].lower()))
    if not rows or rows[0][0] != _MOVE_START or not 0 < _MOVE_STOP - rows[-1][0] <= 15:
        return None
    return {pc: (nxt, op, arg, raw[pc - _MOVE_START:nxt - _MOVE_START])
            for (pc, op, arg), nxt in zip(rows, [p for p, _, _ in rows[1:]] + [_MOVE_STOP])}


def _move_site_verified(rows, pc):
    preds = [(p, op, arg, raw) for p, (nxt, op, arg, raw) in rows.items() if nxt == pc]
    if len(preds) != 1 or pc not in rows:
        return False
    p, op, arg, raw = preds[0]
    if op != "call":
        return False
    if pc in (0xD8373, 0xD83DA):
        return raw[:1] == b"\xe8" and _move_rel(raw, p) == _MOVE_START and _target(arg) == _MOVE_START
    # Exact 3-byte call through [reg+44h], not a direct or different slot.
    if not (len(raw) == 3 and raw[0] == 0xFF and raw[1] & 0xF8 == 0x50
            and raw[1] & 7 != 4 and raw[2] == 0x44):
        return False
    reg = ("eax", "ecx", "edx", "ebx", "esp", "ebp", "esi", "edi")[raw[1] & 7]
    return re.fullmatch(rf"dword ptr \[{reg} \+ (?:0x44|68)\]", arg) is not None


def _move_modrm(raw, at=1):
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


def _move_return_value(rows, pc, incoming):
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
            if not pc < dst < _MOVE_STOP or dst not in rows:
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
            dst = _move_rel(raw, pc)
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
        if op == "call" and nxt in dict(_MOVE_SITES) and _move_site_verified(rows, nxt):
            # A later documented ordinary recursive/leaf call may return
            # through this tail. Assume no register, flag or local value
            # survived it; only classify a result independently restored
            # by the subsequent raw instructions. Never follow its body.
            reg, loc, z = [None] * 12, [None] * 16, None
        elif op == "nop" and raw == b"\x90":
            pass
        elif op == "movzx" and raw[:2] == b"\x0f\xb6":
            m = _move_modrm(raw, 2)
            if m is None or m[2] != len(raw) or not put(R(m[0]), 4, get(m[1], 1)): return "u"
        elif op == "mov" and 0xB0 <= b <= 0xBF:
            width = 1 if b < 0xB8 else 4
            if len(raw) != 1 + width or not put(R(b & 7), width, raw[1]): return "u"
        elif op in ("mov", "xor", "test", "cmp") and b in (0x88, 0x89, 0x8A, 0x8B, 0x30, 0x31, 0x32, 0x33, 0x84, 0x85, 0x38, 0x39, 0x3A, 0x3B):
            m = _move_modrm(raw)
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
            m = _move_modrm(raw)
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


def classify_move_return_dataflow(raw, decoded):
    unknown = {name: "uuu" for _, name in _MOVE_SITES}
    if type(raw) is not bytes or len(raw) != _MOVE_STOP - _MOVE_START or not raw.startswith(_MOVE_PROLOGUE):
        return unknown
    rows = _move_rows(raw, decoded)
    if rows is None:
        return unknown
    return {name: "".join(_move_return_value(rows, pc, a) for a in (0, 1, None))
            if _move_site_verified(rows, pc) else "uuu" for pc, name in _MOVE_SITES}


def inspect_move_return(image, decode_fixed_move):
    """Caller holds the existing pinned Windows immutable source lease."""
    unknown = {name: "uuu" for _, name in _MOVE_SITES}
    if (type(image) is not bytes or not _HEADERS <= len(image) <= _MAX_FILE
            or hashlib.sha256(image).hexdigest() != EXE_SHA256):
        return unknown
    try:
        maps = _mapped_sections(image)
        code = [offset - rva for rva, end, offset, flags in maps
                if flags & 0x60000020 == 0x60000020 and rva <= _MOVE_CALLER and _MOVE_STOP <= end]
        if len(code) != 1:
            return unknown
        base = code[0]
        caller = image[base + _MOVE_CALLER:base + _MOVE_CALLER + 5]
        if caller[:1] != b"\xe8" or _move_rel(caller, _MOVE_CALLER) != _MOVE_START:
            return unknown
        return classify_move_return_dataflow(image[base + _MOVE_START:base + _MOVE_STOP], decode_fixed_move())
    except Exception:
        # The fixed decoder can fail; no private decoder text or source
        # details leave the existing inspector.
        return unknown



def main(argv=None):
    """One fixed decode; the protected caller holds a Windows read-only lease."""
    import json
    import os
    from pathlib import Path
    import subprocess
    import sys

    args = sys.argv[1:] if argv is None else argv
    # Internal fixed query of the same owner-only static profile, with the
    # same immutable file lease. No new workflow input, caller range, or
    # executable/text output. Keep historical worker verdict independent.
    move_mode = len(args) == 2 and args[0] == "--move-return"
    if move_mode:
        args = args[1:]
        unknown_move = {name: "uuu" for _, name in _MOVE_SITES}
        result = unknown_move
    else:
        result = {"status": "unavailable", "reason": "staged_read_unavailable"}
    if len(args) == 1 and os.name == "nt":
        try:
            root = Path(args[0]).absolute()
            path = root / "SR.exe"
            if root.resolve(strict=True) == root and path.resolve(strict=True) == path and path.is_file():
                with path.open("rb") as stream:
                    image = stream.read(_MAX_FILE + 1)

                def decode_fixed(start, stop):
                    tool = Path(r"C:\Program Files\LLVM\bin\llvm-objdump.exe")
                    if not tool.is_file():
                        raise OSError()
                    decoded = subprocess.run(
                        [str(tool), "-d", "-M", "intel", "--print-imm-hex", "--no-show-raw-insn",
                         f"--start-address=0x{_BASE + start:x}",
                         f"--stop-address=0x{_BASE + stop:x}", str(path)],
                        stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, check=True, timeout=3,
                    ).stdout
                    if len(decoded) > 0x20000:
                        raise ValueError()
                    return decoded.decode("utf-8", "strict")

                result = (inspect_move_return(image, lambda: decode_fixed(_MOVE_START, _MOVE_STOP))
                          if move_mode else inspect_worker(image, lambda: decode_fixed(_START, _STOP)))
                with path.open("rb") as stream:
                    if stream.read(_MAX_FILE + 1) != image:
                        result = unknown_move if move_mode else {"status": "unavailable", "reason": "staged_source_changed"}
        except (OSError, ValueError):
            result = unknown_move if move_mode else {"status": "unavailable", "reason": "staged_read_unavailable"}
    print(json.dumps(result, separators=(",", ":")))
    return (0 if any(value != "uuu" for value in result.values()) else 2) if move_mode else (
        0 if result["status"] == "static_review" else 2)


if __name__ == "__main__":
    raise SystemExit(main())
