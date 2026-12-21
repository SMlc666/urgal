"""One-off, offline Yosuga native Title source locator. No live game or asset output."""
from dataclasses import dataclass
import hashlib
import json
import os
from pathlib import Path
import re
import struct
import subprocess
import sys
import time

from adapters.entis_yosuga_native import (
    CALLER_RVAS, EXE_SHA256, IMAGE_BASE as BASE, POLL_RVA as POLL,
)

CALLBACK, RETURNS = 0x484A0, tuple(sorted(CALLER_RVAS))
POLL_HEAD = bytes.fromhex("518b4424108b54240c")
MAX_FILE = 8 << 20
WANTED = {
    b"user32.dll": {b"BeginPaint", b"EndPaint"},
    b"kernel32.dll": {b"GetCurrentThreadId", b"WaitForSingleObject", b"ReleaseMutex", b"SetEvent"},
}
QUEUE_IMPORT_FIELDS = (
    ("user32_dispatch", b"DispatchMessage"),
    ("user32_get", b"GetMessage"),
    ("user32_peek", b"PeekMessage"),
)
QUEUE_IMPORTS = {b"user32.dll": {name + variant for _, name in QUEUE_IMPORT_FIELDS
                                for variant in (b"A", b"W")}}
LINE = re.compile(r"^\s*([0-9a-f]+):\s*([a-z.][a-z0-9.]*|<unknown>|\(bad\))\s*(.*?)\s*$", re.I)
REG = r"e(?:ax|bx|cx|dx|si|di)"
MEMBER = re.compile(rf"({REG}),dwordptr\[\s*({REG})(?:\+((?:0x[0-9a-f]+|\d+)))?\]", re.I)
CMP = re.compile(rf"({REG}),(0x[0-9a-f]+|\d+)", re.I)
PAINT_EQ = re.compile(
    rf"({REG}|ebp|dwordptr\[e(?:bp|sp)(?:\+(?:0x[0-9a-f]+|\d+))?\]),(0x[0-9a-f]+|\d+)", re.I,
)

class Refused(Exception):
    pass

def require(truth, code):
    if not truth:
        raise Refused(code)

@dataclass(frozen=True)
class Section:
    start: int
    stop: int
    raw: int
    exec: bool
    decoder_code: bool

class PE:
    def __init__(self, data):
        self.data = data
        require(0x100 <= len(data) <= MAX_FILE and data[:2] == b"MZ", "pe_dos_header_unverified")
        pos = struct.unpack_from("<I", data, 0x3C)[0]
        require(0x40 <= pos <= 0x1000 and pos + 24 <= len(data), "pe_coff_offset_unverified")
        sig, machine, count, _, _, _, optional, _ = struct.unpack_from("<4sHHIIIHH", data, pos)
        off = pos + 24
        require(sig == b"PE\0\0" and machine == 0x14C and 1 <= count <= 24 and
                0x70 <= optional <= 0x200 and off + optional + 40 * count <= len(data),
                "pe_coff_header_unverified")
        require(struct.unpack_from("<H", data, off)[0] == 0x10B and
                struct.unpack_from("<I", data, off + 28)[0] == BASE, "pe_optional_header_unverified")
        extent, header = struct.unpack_from("<II", data, off + 56)
        require(0 < off + optional + 40 * count <= header <= len(data) and header < extent,
                "pe_image_extents_unverified")
        require(extent <= 16 << 20, "pe_image_extent_over_budget")
        self.import_directory = (struct.unpack_from("<II", data, off + 104)
                                 if struct.unpack_from("<I", data, off + 92)[0] >= 2 else (0, 0))
        self.sections = []
        raw_spans, virtual_spans = [], []
        for i in range(count):
            _, virtual, rva, size, raw, _, _, _, _, flags = struct.unpack_from(
                "<8sIIIIIIHHI", data, off + optional + 40 * i)
            require(virtual or size, "pe_section_empty_extent")
            require(rva >= header, "pe_section_start_in_headers")
            require(rva < extent, "pe_section_start_outside_image")
            require(virtual, "pe_section_loaded_extent_missing")
            require(virtual <= extent - rva, "pe_section_loaded_extent_exceeds_image")
            # Raw file alignment does not extend the declared loaded span.
            # A loaded tail with no raw bytes is still part of overlap checks.
            virtual_spans.append((rva, rva + virtual))
            if not size:
                continue
            require(header <= raw < raw + size <= len(data), "pe_section_raw_extent_unverified")
            self.sections.append(Section(rva, rva + min(virtual, size), raw,
                                         bool(flags & 0x20000000), bool(flags & 0x20)))
            raw_spans.append((raw, raw + size))
        for spans, reason in ((virtual_spans, "pe_section_virtual_overlap"),
                              (raw_spans, "pe_section_raw_overlap")):
            ordered = sorted(spans)
            require(all(a[1] <= b[0] for a, b in zip(ordered, ordered[1:])), reason)
        # Both original queue callsites and the poll head must map into one
        # executable raw-backed section. Section names are not identities.
        code = [s for s in self.sections if s.exec and s.start <= CALLBACK < RETURNS[-1] <= s.stop
                and s.start <= POLL < POLL + len(POLL_HEAD) <= s.stop]
        require(len(code) == 1, "pe_queue_code_mapping_unverified")
        self.code = code[0]
        # LLVM's COFF disassembler uses IMAGE_SCN_CNT_CODE for -d.
        require(self.code.decoder_code, "pe_decoder_code_flag_unverified")
        require(self.code.stop - self.code.start <= 4 << 20, "pe_code_scan_extent_over_budget")

    def read(self, rva, size, *, code=False):
        for s in (self.code,) if code else self.sections:
            if s.start <= rva < rva + size <= s.stop:
                begin = s.raw + rva - s.start
                return self.data[begin:begin + size]
        raise Refused("pe_rva_unverified")

    def u32(self, rva):
        return struct.unpack("<I", self.read(rva, 4))[0]

    def asciiz(self, rva):
        s = next((s for s in self.sections if s.start <= rva < s.stop and not s.exec), None)
        require(s is not None, "imports_unverified")
        raw = self.read(rva, min(s.stop - rva, 128))
        value, end, _ = raw.partition(b"\0")
        require(end and value and all(32 <= b <= 126 for b in value), "imports_unverified")
        return value

    def named_imports(self, wanted=WANTED):
        start, size = self.import_directory
        require(start and 20 <= size <= 0x20000, "imports_unverified")
        result = {}
        for i in range(min(96, size // 20)):
            record = struct.unpack("<IIIII", self.read(start + 20 * i, 20))
            if not any(record):
                return result
            table, _, _, dll, iat = record
            require(dll and iat, "imports_unverified")
            names = wanted.get(self.asciiz(dll).lower())
            if names is None:
                continue
            for j in range(768):
                name_rva = self.u32((table or iat) + 4 * j)
                if not name_rva:
                    break
                if name_rva & 0x80000000:
                    continue
                name = self.asciiz(name_rva + 2)
                if name in names:
                    slot = iat + 4 * j
                    require(name not in result.values() and BASE + slot not in result,
                            "imports_unverified")
                    self.read(slot, 4)
                    result[BASE + slot] = name
            else:
                raise Refused("imports_unverified")
        raise Refused("imports_unverified")

def rel_call(pe, rva):
    inst = pe.read(rva, 5, code=True)
    if inst[0] == 0xE8:
        return rva + 5 + struct.unpack_from("<i", inst, 1)[0]
    return None

def import_branch(pe, rva, imports):
    inst = pe.read(rva, 6, code=True)
    if inst[:2] in (b"\xff\x15", b"\xff\x25"):
        return imports.get(struct.unpack_from("<I", inst, 2)[0])
    return None

def known_calls(pe):
    require(pe.read(POLL, len(POLL_HEAD), code=True) == POLL_HEAD and
            all(rel_call(pe, pc - 5) == POLL for pc in RETURNS), "queue_anchor_unverified")

def number(text):
    return int(text, 16 if text.lower().startswith("0x") else 10)

def operands(text):
    return re.sub(r"\s+", "", text.lower()).split("#", 1)[0]

def local_receiver_shape(rows):
    # Only the last recognized local assignment before each call. Identical
    # syntax does not prove the register value, path, or receiver identity.
    def prior(site):
        indexes = [i for i, row in enumerate(rows) if row[0] == site and row[1] == "call"]
        if len(indexes) != 1:
            return None
        i = indexes[0]
        for _, mnemonic, args in reversed(rows[max(0, i - 8):i]):
            if mnemonic == "mov":
                m = MEMBER.fullmatch(args)
                return (m[2], number(m[3]) if m[3] else 0) if m and m[1] == "ecx" else None
            if mnemonic not in ("push", "nop"):
                return None
        return None
    a, b = (prior(pc - 5) for pc in RETURNS)
    return ("same_syntactic_member_operand" if a and a == b
            else "different_syntactic_member_operands" if a and b else "not_resolved")

def branch_target(pe, pc):
    b = pe.read(pc, 6, code=True)
    if b[0] == 0x75:
        return pc + 2 + struct.unpack_from("<b", b, 1)[0]
    if b[:2] == b"\x0f\x85":
        return pc + 6 + struct.unpack_from("<i", b, 2)[0]
    return None

def decode_rows(output, start, stop):
    # Retain only instruction boundaries/mnemonics/operands inside the caller's
    # fixed slice. Never return stdout from the disassembler to the caller.
    rows = []
    for line in output.splitlines():
        match = LINE.fullmatch(line)
        if match:
            address = int(match[1], 16) - BASE
            require(start <= address < stop and (not rows or rows[-1][0] < address),
                    "disassembly_unverified")
            rows.append((address, match[2].lower(), operands(match[3])))
    require(rows and rows[0][0] == start and len(rows) <= stop - start, "disassembly_unverified")
    return rows

def decoder(path):
    until = time.monotonic() + 22
    tool = Path(r"C:\Program Files\LLVM\bin\llvm-objdump.exe")

    def disasm(start, stop):
        budget = min(3, until - time.monotonic())
        require(budget > 0 and 0 < stop - start <= 0x240, "disassembly_budget")
        require(os.name == "nt" and tool.is_file(), "bundled_disassembler_unavailable")
        try:
            # The protected caller keeps a FileShare.Read lease on the
            # verified stage file for all of these ordinary read-only opens.
            output = subprocess.run(
                [str(tool), "-d", "-M", "intel", "--print-imm-hex", "--no-show-raw-insn",
                 f"--start-address=0x{BASE + start:x}", f"--stop-address=0x{BASE + stop:x}", str(path)],
                stdout=subprocess.PIPE, stderr=subprocess.DEVNULL,
                timeout=budget, check=True).stdout
            require(0 < len(output) <= 0x20000, "disassembly_unverified")
            return decode_rows(output.decode("utf-8", "replace"), start, stop)
        except (OSError, subprocess.SubprocessError):
            raise Refused("disassembly_unverified") from None
    return disasm

def paint_topology(pe, disasm, imports):
    desired = (b"BeginPaint", b"EndPaint", b"GetCurrentThreadId")
    require(all(name in imports.values() for name in desired), "paint_named_imports_not_observed")
    bounds = pe.code
    text = pe.read(bounds.start, bounds.stop - bounds.start, code=True)
    thread_iat = next(i for i, n in imports.items() if n == desired[2])
    needle = b"\xff\x15" + struct.pack("<I", thread_iat)
    seeds = [bounds.start + x.start() for x in re.finditer(re.escape(needle), text)]
    require(0 < len(seeds) <= 48, "paint_thread_anchor_unverified")
    results, wrappers, slices = [], {}, {}

    def simple_api(pc):
        # An import call or one straight-line wrapper, never a computed call.
        if (api := import_branch(pe, pc, imports)) is not None:
            return api
        target = rel_call(pe, pc)
        if target is None or not bounds.start <= target < bounds.stop - 0x48:
            return None
        if target in wrappers:
            return wrappers[target]
        # Do not recurse or disassemble every helper called by WindowProc.
        block = pe.read(target, 0x48, code=True)
        wanted_va = {slot for slot, name in imports.items()
                     if name in (*desired[:2], b"WaitForSingleObject", b"ReleaseMutex")}
        if not any(mode + struct.pack("<I", slot) in block for slot in wanted_va
                   for mode in (b"\xff\x15", b"\xff\x25")):
            return None
        require(len(wrappers) < 16, "paint_wrapper_budget")
        selected = None
        for pos, mn, _ in disasm(target, target + 0x48):
            if mn in ("ret", "retl"):
                wrappers[target] = selected
                return selected
            if mn in ("call", "jmp"):
                api = import_branch(pe, pos, imports)
                if not api or selected is not None:
                    break
                if mn == "jmp":
                    wrappers[target] = api
                    return api
                selected = api
            elif mn not in ("mov", "lea", "nop", "push", "pop", "sub", "add"):
                break
        wrappers[target] = None
        return None

    def paint_pair(rows, after):
        matches = []
        for pc, mnemonic, _ in rows:
            if pc > after and mnemonic == "call":
                if (api := simple_api(pc)) in desired[:2]:
                    matches.append((pc, api))
        if [api for _, api in matches] == list(desired[:2]):
            return matches[0][0], matches[1][0]
        return None

    def paired_native_calls(rows):
        # Require the same register in the initial paint/timer tests and
        # the second paint test, not just the presence of two constants.
        tests = {}
        for pc, mnemonic, args in rows:
            if mnemonic == "cmp" and (m := CMP.fullmatch(args)):
                if number(m[2]) in (0xF, 0x113):
                    tests.setdefault(m[1], {}).setdefault(number(m[2]), []).append(pc)
        prelude = [f[1] for entry in tests.values()
                   if len(f := entry.get(0xF, [])) == 2
                   and len(t := entry.get(0x113, [])) == 1 and max(f[0], t[0]) < f[1]]
        if len(prelude) != 1:
            return None
        paint = prelude[0]
        pair = paint_pair(rows, paint)
        return (paint, *pair) if pair else None

    def fallback(rows, paint):
        chosen = next(i for i, row in enumerate(rows) if row[0] == paint)
        if chosen < 4:
            return None
        (pos, move, src), (_, check, test), (jmp, cond, _), (_, move2, tail) = rows[chosen-4:chosen]
        m = MEMBER.fullmatch(src)
        if (move == move2 == "mov" and m and m[1] != m[2] and check == "test"
                and test == f"{m[1]},{m[1]}" and tail == f"{m[1]},{m[2]}"
                and cond in ("jne", "jnz") and branch_target(pe, jmp) == paint):
            return pos
        return None

    def seed_rows(start):
        if start not in slices:
            rows = disasm(start, min(bounds.stop, start + 0x240))
            end = next((i for i, r in enumerate(rows) if r[1] in ("ret", "retl")), len(rows))
            slices[start] = (rows[:end] if rows and rows[0][1] == "call" else [],
                             {pc for pc, _, _ in rows})
        return slices[start][0]

    def signal_guard(rows, pair, decoded):
        # Independent source-shaped *review* locator. Only test already
        # decoded local flow; no additional ranges or decoder invocations.
        begin, end = pair
        by_pc = {pc: (mn, args, rows[i+1][0])
                 for i, (pc, mn, args) in enumerate(rows[:-1])}
        signals = [pc for pc, (mn, _, following) in by_pc.items()
                   if end < pc <= end + 0x30 and mn == "call" and following == pc + 6
                   and text[pc - bounds.start:pc - bounds.start + 2] == b"\xff\x15"
                   and imports.get(struct.unpack_from("<I", text, pc - bounds.start + 2)[0]) == b"SetEvent"]
        if len(signals) != 1:
            return None
        signal = signals[0]

        def edge(pc, following):
            # Compute local branch targets from the existing section buffer,
            # not from a symbol name or a disassembler's immediate formatting.
            op = text[pc - bounds.start:following - bounds.start]
            if len(op) == 2 and 0x70 <= op[0] <= 0x7F:
                return op[0] & 0xF, following + struct.unpack_from("<b", op, 1)[0]
            if len(op) == 6 and op[0] == 0x0F and 0x80 <= op[1] <= 0x8F:
                return op[1] & 0xF, following + struct.unpack_from("<i", op, 2)[0]
            return None

        def reaches(start, stop):
            # Every bounded direct forward branch must reconverge at the
            # next required site. Calls are modeled only as returning locally.
            todo, seen = [start], set()
            while todo:
                pc = todo.pop()
                if pc == stop or pc in seen:
                    continue
                if pc not in by_pc or not start <= pc < stop:
                    return False
                seen.add(pc)
                mn, _, following = by_pc[pc]
                if mn.startswith("j"):
                    branch = edge(pc, following)
                    if not branch or branch[1] <= pc:
                        return False
                    todo.append(branch[1])
                elif mn.startswith(("ret", "iret", "loop", "int", "sys")) or mn in (
                    "callf", "lcall", "ljmp", "ud2", "hlt", "xbegin", "<unknown>", "(bad)", ".byte",
                    "rep", "repe", "repz", "repne", "repnz", "bnd", "notrack",
                ):
                    return False
                todo.append(following)
            return True

        if (begin not in by_pc or end not in by_pc
                or not reaches(by_pc[begin][2], end)
                or not reaches(by_pc[end][2], signal)):
            return None
        guards = []
        for pc, mn, args in rows:
            if pc >= begin:
                break
            m = PAINT_EQ.fullmatch(args)
            if not (m and number(m[2]) == 0xF and
                    (mn == "cmp" or (mn == "sub" and not m[1].startswith("dwordptr")))):
                continue
            cond = by_pc[pc][2]
            if cond not in by_pc:
                continue
            jmp, _, entry = by_pc[cond]
            branch = edge(cond, entry)
            # A real JNE bypasses the entire paint/signaling body, and the
            # equality fall-through locally reaches BeginPaint. This still
            # does not identify the input argument (uMsg) or native owner.
            if (jmp in ("jne", "jnz") and branch and branch[0] == 5
                    and branch[1] > signal and branch[1] in decoded
                    and reaches(rows[0][0], pc) and reaches(entry, begin)):
                guards.append(pc)
        require(len(guards) <= 1, "paint_path_ambiguous")
        return guards[0] if guards else None

    for start in seeds:
        stop = min(bounds.stop, start + 0x240)
        # Keep the original literal and predicate requirements for a candidate.
        if b"\x13\x01\x00\x00" not in pe.read(start, stop - start, code=True):
            continue
        rows = seed_rows(start)
        if triple := paired_native_calls(rows):
            p, b, e = triple
            found = {"thread_call_rva": start, "paint_test_rva": p, "begin_call_rva": b, "end_call_rva": e}
            if (v := fallback(rows, p)) is not None:
                found["view_fallback_load_rva"] = v
            # These may bracket the same native owner, but lexical
            # location/callee APIs do not prove same-mutex acquisition.
            before = [pc for pc, mn, _ in rows if start < pc < (v or p) and mn == "call"
                      and rel_call(pe, pc) is not None and simple_api(pc) == b"WaitForSingleObject"]
            after = [pc for pc, mn, _ in rows if e < pc <= e + 0x30 and mn == "call"
                     and rel_call(pe, pc) is not None and simple_api(pc) == b"ReleaseMutex"]
            if len(before) == len(after) == 1:
                found.update(wait_wrapper_call_rva=before[0], release_wrapper_call_rva=after[0])
            results.append(found)
    if results:
        require(len(results) == 1, "paint_path_ambiguous")
        return results[0]

    # No gate passed. Look for a decoded pair in the same bounded windows
    # independent of the compiler's timer/paint predicate shape. Do not
    # carry a pair across a return, tail jump or instruction padding.
    pair_seen = False
    for start in seeds:
        rows = seed_rows(start)
        end = next((i for i, r in enumerate(rows)
                    if r[1] in ("jmp", "ljmp", "retf", "iret", "iretd", "int3", "ud2")), len(rows))
        rows = rows[:end]
        if (pair := paint_pair(rows, start)) is None:
            continue
        pair_seen = True
        if (guard := signal_guard(rows, pair, slices[start][1])) is None:
            continue
        require(not results, "paint_path_ambiguous")
        found = {"thread_call_rva": start, "paint_test_rva": guard,
                 "begin_call_rva": pair[0], "end_call_rva": pair[1]}
        if (v := fallback(rows, guard)) is not None:
            found["view_fallback_load_rva"] = v
        # The vendor's early paint/timer WaitForSingleObject is an event
        # wait. Do not report it as the later lock or infer mutex identity
        # from a nearby ReleaseMutex here. These stay for manual review.
        results.append(found)
    if results:
        return results[0]
    raise Refused("paint_pair_without_dispatch_stencil" if pair_seen else "paint_pair_not_observed")

def queue_import_receipt(pe):
    # Only regular named USER32 imports in this exact PE; never a caller,
    # owning HWND/thread, shared MSG, or proof of queuing or delivery.
    result = {"queue_dispatch_site": "not_anchored"}
    try:
        names = set(pe.named_imports(QUEUE_IMPORTS).values())
    except Refused:
        result.update({field: "unverified" for field, _ in QUEUE_IMPORT_FIELDS})
        return result
    for field, name in QUEUE_IMPORT_FIELDS:
        ansi = name + b"A" in names
        wide = name + b"W" in names
        if ansi:
            result[field] = "both" if wide else "ansi"
        else:
            result[field] = "unicode" if wide else "none"
    return result


def inspect(data, disasm):
    out = {"status": "unavailable"}
    try:
        pe = PE(data)
        known_calls(pe)
        out["queue"] = "both_calls_verified"
        # Validate the import table before passing a PE to a decoder. LLVM can
        # reject corrupted imports globally even for a bounded code query.
        try:
            imports = pe.named_imports()
        except Refused:
            raise Refused("imports_unverified") from None
        out.update(queue_import_receipt(pe))
        out["queue_ecx"] = local_receiver_shape(disasm(CALLBACK, RETURNS[-1]))
        out["paint"] = paint_topology(pe, disasm, imports)
        out.update(status="manual_review", reason="exact_owner_and_lock_unverified")
    except Refused as exc:
        out["reason"] = str(exc)
    return out

def owned_bytes(path):
    # Accept exactly one staged filename and production hash. Test data can
    # exercise inspect() only; there is no hash, address or signature override.
    require(path.name == "yosuga.exe" and path.resolve(strict=True) == path and path.is_file(),
            "source_path_unverified")
    with path.open("rb") as stream:
        data = stream.read(MAX_FILE + 1)
    require(len(data) <= MAX_FILE and hashlib.sha256(data).hexdigest() == EXE_SHA256,
            "unsupported_original_build")
    return data

def report(root):
    try:
        image_path = Path(root).resolve(strict=True) / "yosuga.exe"
        data = owned_bytes(image_path)
        result = inspect(data, decoder(image_path))
        require(owned_bytes(image_path) == data, "source_changed")
        return result
    except Refused as exc:
        return {"status": "unavailable", "reason": str(exc)}
    except Exception:  # All path, parser and tool text stays local.
        return {"status": "unavailable", "reason": "source_or_decoder_unverified"}

def main(argv):
    result = (report(argv[0]) if len(argv) == 1 else
              {"status": "unavailable", "reason": "exact_stage_directory_required"})
    print(json.dumps(result, separators=(",", ":")))
    return 0 if result["status"] == "manual_review" else 2

if __name__ == "__main__":
    raise SystemExit(main(sys.argv[1:]))
