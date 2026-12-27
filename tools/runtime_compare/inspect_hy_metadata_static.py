"""Pinned SR title metadata and documented rhythm landmarks, no process launch.

This is a diagnostic of compiler metadata, never a live action catalog or a
row/paint join. Metadata names/bytes remain local. The independent code-only
review emits only its fixed technical addresses, fingerprints and ABI labels.
"""
from collections import Counter
import hashlib
import re
import struct

from native.hy_sr_dispatch import EXE_SHA256
from inspect_hy_release_static import _BASE, _HEADERS, _MAX_FILE, _mapped_sections, _need, _Refused, _ROW, _TARGET

# Repository HY_UI_PUMP_WIRE.md and HY_ENGINE_EVIDENCE_DOSSIER.md anchors.
_TITLE = 0x58A4E4
_FIELD_TABLE, _DFM_RAW = 0x58A520, 0x20FD7C
_PANEL, _BUTTON = 0x5C9D20, 0x5C9E94
_FIELDS = {
    "titlemenupanel": (0x50, _PANEL), "titlemenu": (0x54, _PANEL),
    "btnstart": (0x58, _BUTTON), "btnmusic": (0x64, _BUTTON),
    "btnfreeplay": (0x68, _BUTTON),
}
_METHODS = {
    "btnstartclick": 0x442EA8, "btnfreeplayclick": 0x443070,
    "btnrankingclick": 0x4430D8, "btnnetrankingclick": 0x443140,
    "btnconfigclick": 0x4431A8, "btnexitclick": 0x443210,
}
_ROOT_NAMES = set(_METHODS) | {"btnloadclick", "btnalbumclick", "btnmusicclick"}
_ID = re.compile(rb"[A-Za-z_][A-Za-z_0-9]{0,63}\Z")
# Existing publicly documented direct calls, not candidate hook addresses.
_CALLS = (
    (0x43E9C3, 0x441200),  # Perform
    (0x441746, 0x4D6344),  # candidate invalidation before record writes
    (0x43F325, 0x4CCB54),  # note/stem blit
    (0x43F451, 0x4CC9A8), (0x43F53D, 0x4CC9A8),  # letter paths
    (0x41AC9F, 0x4AEA48),  # existing final handoff
)


class Image:
    def __init__(self, data):
        self.data = data
        self.sections = _mapped_sections(data)

    def offset(self, address, size, code=False):
        rva = address - _BASE
        for lo, hi, raw, flags in self.sections:
            if lo <= rva < rva + size <= hi and (not code or flags & 0x60000020 == 0x60000020):
                return raw + rva - lo
        raise _Refused("mapping_unverified")

    def read(self, address, size, code=False):
        offset = self.offset(address, size, code)
        return self.data[offset:offset + size]

    def u16(self, address):
        return struct.unpack("<H", self.read(address, 2))[0]

    def u32(self, address):
        return struct.unpack("<I", self.read(address, 4))[0]

    def name(self, address):
        n = self.read(address, 1)[0]
        _need(1 <= n <= 64, "name_unverified")
        raw = self.read(address + 1, n)
        _need(_ID.fullmatch(raw), "name_unverified")
        return raw.decode("ascii").lower(), n + 1

    def vmt(self, address):
        # Older Delphi 4-era layout, validated by self pointer, name and size;
        # the pinned field/method anchors below establish whether SR uses it.
        _need(self.u32(address - 0x4C) == address, "vmt_unverified")
        name, _ = self.name(self.u32(address - 0x2C))
        size = self.u32(address - 0x28)
        _need(4 <= size <= 0x10000, "vmt_unverified")
        return name, size

    def direct_call(self, address, target):
        try:
            data = self.read(address, 5, code=True)
            self.read(target, 1, code=True)
            return data[0] == 0xE8 and address + 5 + struct.unpack_from("<i", data, 1)[0] == target
        except _Refused:
            return False

    def count_landmark(self, address, clear):
        # Only literal fixed-site x86 spellings with disp32 [reg+1C00].
        # A register-based clear must have the adjacent self-XOR. These are
        # instruction shape checks, not receiver-register/liveness proof.
        try:
            raw = self.read(address, 10, code=True)
            op, modrm = raw[:2]
            if modrm & 0xC0 != 0x80 or modrm & 7 == 4 or struct.unpack_from("<I", raw, 2)[0] != 0x1C00:
                return False
            field = (modrm >> 3) & 7
            if clear:
                if op == 0xC7:
                    return field == 0 and raw[6:10] == b"\0" * 4
                if op == 0x89:
                    prev = self.read(address - 2, 2, code=True)
                    return prev[0] in (0x31, 0x33) and prev[1] == 0xC0 + 9 * field
                return False
            return field == 0 and (op == 0xFF or op == 0x83 and raw[6] == 1
                                   or op == 0x81 and raw[6:10] == b"\x01\0\0\0")
        except _Refused:
            return False


# Source review for the existing ordinary Musicu callbacks. These are all
# previously documented function/branch boundaries, never search addresses.
# See HY_RHYTHM_WIRE.md and HY_MUSICU_BACKDROP_EVIDENCE.md.
_PAINT_ENTRIES = {
    "bg_draw": 0x44028C, "clef_reaction": 0x43F108, "clef_update": 0x43F128,
    "clef_backing": 0x43EE74, "panel_draw": 0x4DA13C,
}
_PAINT_SPANS = {
    "bg": (0x44028C, 0x44032C), "natural": (0x4414B2, 0x4414F2),
    "tick_gate": (0x43EE37, 0x43EE74), "panel": (0x4DA7C5, 0x4DA828),
}
# Only already observed callee layouts from hy_sr_canvas.js. Knowing
# a target identifies this ABI, not the new caller's actual arguments.
_BLIT_ABI = {0x4CD314: "copy_xy_rect_stack4", 0x4CCB54: "keyed_xy_rect_stack4",
             0x4CC9A8: "overlay_xy_rect_stack8"}


class _CodeImage:
    """Header and executable code only; the stage owner authenticated the file."""
    offset = Image.offset

    def __init__(self, stream, size):
        self.stream = stream
        _need(type(size) is int and _HEADERS <= size <= _MAX_FILE, "pe_layout_unverified")
        stream.seek(0)
        header = stream.read(_HEADERS)
        _need(len(header) == _HEADERS, "pe_layout_unverified")
        self.sections = _mapped_sections(header, file_size=size)

    def read(self, address, size):
        _need(0 < size <= 0x240, "mapping_unverified")
        self.stream.seek(self.offset(address, size, code=True))
        raw = self.stream.read(size)
        _need(len(raw) == size, "mapping_unverified")
        return raw


def _paint_direct_calls(pe, start, stop, decode):
    """Decoded instruction boundaries cross-check each actual relative E8."""
    try:
        raw = pe.read(start, stop - start)
        output = decode(start, stop)
        _need(type(output) is str and 0 < len(output) <= 0x10000, "decoder_unverified")
        rows = []
        for line in output.splitlines():
            match = _ROW.fullmatch(line)
            if not match:
                continue
            pc, op, operand = int(match[1], 16), match[2].lower(), match[3].lower()
            _need(start <= pc < stop and (not rows or 0 < pc - rows[-1][0] <= 15)
                  and op not in ("<unknown>", "(bad)"), "decoder_unverified")
            rows.append((pc, op, operand))
        _need(rows and rows[0][0] == start and len(rows) <= stop-start, "decoder_unverified")
        result = []
        for i, (pc, op, operand) in enumerate(rows):
            offset = pc-start
            match = _TARGET.fullmatch(operand) if op == "call" else None
            if raw[offset] != 0xE8 and match is None:
                continue  # No direct near call established here.
            _need(raw[offset] == 0xE8 and match is not None and offset+5 <= len(raw)
                  and i+1 < len(rows) and rows[i+1][0] == pc+5, "decoder_unverified")
            target = pc+5+struct.unpack_from("<i", raw, offset+1)[0]
            _need(target == int(match[1], 16), "decoder_unverified")
            pe.offset(target, 1, code=True)
            def fingerprint(at):
                # Both are within this already read fixed code slice. A
                # short tail cannot establish a usable boundary anchor.
                return hashlib.sha256(raw[at:at+16]).hexdigest() if at+16 <= len(raw) else None
            result.append({"site": pc, "return": pc+5, "target": target,
                           "site_sha256": fingerprint(offset), "return_sha256": fingerprint(offset+5),
                           "callee_abi": _BLIT_ABI.get(target, "unverified")})
        _need(len(result) <= 8, "decoder_unverified")
        return result
    except (OSError, ValueError, TypeError, _Refused):
        return None


def inspect_rhythm_paint_code(stream, size, decode):
    """Small source-only receipt; never emit bytes, decoder text or media."""
    try:
        pe = _CodeImage(stream, size)
        heads = {name: hashlib.sha256(pe.read(address, 16)).hexdigest()
                 for name, address in _PAINT_ENTRIES.items()}
    except (OSError, ValueError, struct.error, _Refused):
        return {"status": "unavailable"}
    calls = {name: _paint_direct_calls(pe, *span, decode) for name, span in _PAINT_SPANS.items()}

    def unique(group, field, value):
        rows = [row for row in calls[group] or () if row[field] == value]
        return rows[0] if len(rows) == 1 else None
    return {"status": "static_review", "entry_sha256": heads,
            "bg_copy": unique("bg", "site", 0x440317),
            "natural_clef": unique("natural", "target", 0x43F108),
            "clef_tick": unique("tick_gate", "target", 0x43F128),
            "panel_direct_calls": calls["panel"], "paint": "unverified"}


def rhythm_paint_decoder(path):
    """Reuse the installed Windows LLVM decoder, only the four short spans."""
    import os
    from pathlib import Path
    import subprocess
    tool = Path(r"C:\Program Files\LLVM\bin\llvm-objdump.exe")

    def decode(start, stop):
        _need(os.name == "nt" and tool.is_file() and (start, stop) in _PAINT_SPANS.values(),
              "decoder_unverified")
        try:
            output = subprocess.run([str(tool), "-d", "-M", "intel", "--print-imm-hex", "--no-show-raw-insn",
                                     f"--start-address=0x{start:x}", f"--stop-address=0x{stop:x}", str(path)],
                                    stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, check=True, timeout=3).stdout
            _need(0 < len(output) <= 0x10000, "decoder_unverified")
            return output.decode("utf-8", "strict")
        except (OSError, ValueError, subprocess.SubprocessError):
            raise _Refused("decoder_unverified") from None
    return decode


def _title_fields(pe, instance_size):
    table = pe.u32(_TITLE - 0x38)
    _need(table == _FIELD_TABLE, "field_table_unverified")
    count, classes = pe.u16(table), pe.u32(table + 2)
    class_count = pe.u16(classes)
    _need(1 <= count <= 128 and 1 <= class_count <= 32, "field_table_unverified")
    refs = [pe.u32(classes + 2 + i * 4) for i in range(class_count)]
    pe.read(classes, 2 + 4 * class_count)
    fields, offsets, pos = {}, set(), table + 6
    for _ in range(count):
        offset, index = pe.u32(pos), pe.u16(pos + 4)
        name, width = pe.name(pos + 6)
        _need(name not in fields and offset not in offsets and 0 < offset <= instance_size - 4
              and offset % 4 == 0 and index < class_count, "field_table_unverified")
        fields[name], pos = (offset, index), pos + 6 + width
        offsets.add(offset)
    pe.read(table, pos - table)

    # Older compiler/runtime versions use a class reference or a reference
    # slot. Only one full-table interpretation may satisfy the already
    # documented name, offset, and exact class VMT anchors.
    def resolved(indirect):
        try:
            pointers = [pe.u32(ref) if indirect else ref for ref in refs]
            _need(len(set(pointers)) == len(pointers), "field_classes_unverified")
            names = [pe.vmt(pointer)[0] for pointer in pointers]
            mapped = {name: (offset, pointers[index]) for name, (offset, index) in fields.items()}
            _need(all(mapped.get(name) == binding for name, binding in _FIELDS.items())
                  and names[pointers.index(_PANEL)] == "thyrgbpanel"
                  and names[pointers.index(_BUTTON)] == "thyrgbbtn", "field_anchors_unverified")
            return mapped
        except (_Refused, ValueError):
            return None
    layouts = [m for m in (resolved(False), resolved(True)) if m is not None]
    _need(len(layouts) == 1, "field_anchors_unverified")
    return layouts[0]


def _title_methods(pe):
    start = pe.u32(_TITLE - 0x34)
    count = pe.u16(start)
    _need(1 <= count <= 128, "method_table_unverified")
    methods, addresses, pos = {}, set(), start + 2
    for _ in range(count):
        size, address = pe.u16(pos), pe.u32(pos + 2)
        name, width = pe.name(pos + 6)
        _need(6 + width <= size <= 512 and name not in methods
              and address not in addresses, "method_table_unverified")
        pe.read(pos, size)
        pe.read(address, 1, code=True)
        methods[name], pos = address, pos + size
        addresses.add(address)
    pe.read(start, pos - start)
    _need(all(methods.get(name) == address for name, address in _METHODS.items()), "method_anchors_unverified")
    return methods


def _dfm_identity(pe):
    # Verify the exact public resource-file landmark using the PE RCDATA
    # tree, then return only that checked resource for a narrow projection.
    rva, span = struct.unpack_from("<II", pe.data, 0x218 + 112)
    _need(0 < span <= 0x200000, "dfm_resource_unverified")
    root = _BASE + rva
    pe.read(root, span)
    def resource(off, size):
        _need(0 <= off < off + size <= span, "dfm_resource_unverified")
        return pe.read(root + off, size)
    def entries(off, limit):
        header = resource(off, 16)
        named, ids = struct.unpack_from("<HH", header, 12)
        _need(0 < named + ids <= limit, "dfm_resource_unverified")
        return list(struct.iter_unpack("<II", resource(off + 16, (named + ids) * 8)))
    types = [dst for kind, dst in entries(0, 128) if kind == 10]
    _need(len(types) == 1 and types[0] & 0x80000000, "dfm_resource_unverified")
    seen, matches = {0, types[0] & 0x7fffffff}, []
    for _, name in entries(types[0] & 0x7fffffff, 128):
        _need(name & 0x80000000 and (name & 0x7fffffff) not in seen, "dfm_resource_unverified")
        folder = name & 0x7fffffff
        seen.add(folder)
        for _, leaf in entries(folder, 32):
            _need(not leaf & 0x80000000 and leaf not in seen, "dfm_resource_unverified")
            seen.add(leaf)
            data_rva, size, _, _ = struct.unpack("<IIII", resource(leaf, 16))
            if 8 <= size <= 0x80000 and pe.offset(_BASE + data_rva, size) == _DFM_RAW:
                matches.append(pe.read(_BASE + data_rva, size))
    _need(len(matches) == 1, "dfm_resource_unverified")
    data = matches[0]
    # The pinned form's root starts immediately after TPF0. Other filer
    # variants are unverified, not guessed as a full membership match.
    name = b"TTitleMenu"
    _need(data[:4] == b"TPF0" and data[4:5] == bytes([len(name)])
          and data[5:5 + len(name)] == name, "dfm_identity_unverified")
    i = 5 + len(name)
    _need(i < len(data) and 1 <= data[i] <= 64 and i + 1 + data[i] <= len(data)
          and _ID.fullmatch(data[i + 1:i + 1 + data[i]]), "dfm_identity_unverified")
    return data


class _DfmProjection:
    # Bounded structural cursor, following HyDfmLoader's existing TPF0
    # grammar. Decode only component names/classes and the two identifier
    # references needed for published callbacks; no visual tree.
    _props = re.compile(rb"[A-Za-z_][A-Za-z_0-9]{0,63}(?:\.[A-Za-z_][A-Za-z_0-9]{0,63}){0,3}\Z")
    _widths = {2: 1, 3: 2, 4: 4, 5: 10, 15: 4, 16: 8, 17: 8, 19: 8}

    def __init__(self, data):
        self.data, self.pos, self.values, self.nodes = data, 4, 0, []

    def take(self, n):
        _need(0 <= n <= len(self.data) - self.pos, "dfm_projection_truncated_unverified")
        old, self.pos = self.pos, self.pos + n
        return self.data[old:self.pos]

    def peek(self):
        _need(self.pos < len(self.data), "dfm_projection_truncated_unverified")
        return self.data[self.pos]

    def byte(self):
        return self.take(1)[0]

    def short(self):
        return self.take(self.byte())

    def identifier(self, pattern=_ID):
        raw = self.short()
        _need(pattern.fullmatch(raw), "dfm_projection_identifier_unverified")
        return raw.decode("ascii").lower()

    def reference(self):
        # Delphi TReader.ReadIdent uses vaIdent, not arbitrary vaString.
        tag = self.byte()
        _need(tag in (7, 13), "dfm_reference_unverified")
        return self.identifier() if tag == 7 else None

    def bounded_value(self, depth):
        self.values += 1
        _need(depth <= 24 and self.values <= 8192, "dfm_projection_bounds_unverified")

    def value(self, depth):
        self.bounded_value(depth)
        tag = self.byte()
        if tag in self._widths:
            self.take(self._widths[tag])
        elif tag in (0, 8, 9, 13):
            return
        elif tag in (6, 7):
            self.short()
        elif tag in (10, 12, 18):
            size = struct.unpack("<I", self.take(4))[0]
            self.take(size * (2 if tag == 18 else 1))
        elif tag in (1, 11, 14):
            while self.peek():
                if tag == 1:
                    self.value(depth + 1)
                else:
                    self.bounded_value(depth + 1)
                    if tag == 11:
                        self.short()
                    else:
                        if self.peek() in (2, 3, 4):
                            self.value(depth + 1)
                        _need(self.byte() == 1, "dfm_projection_collection_item_unverified")
                        self.properties(depth + 1, project=False)
            self.byte()
        else:
            # Unknown filer variants must not be scanned for a name.
            raise _Refused("dfm_projection_value_tag_unverified")

    def properties(self, depth, *, project):
        _need(depth <= 24, "dfm_projection_bounds_unverified")
        names, refs = set(), {}
        while self.peek():
            name = self.identifier(self._props)
            _need(name not in names, "dfm_projection_duplicate_property_unverified")
            _need(len(names) < 256, "dfm_projection_bounds_unverified")
            names.add(name)
            if project and name in ("parent", "onclick"):
                refs[name] = self.reference()
            else:
                self.value(depth + 1)
        self.byte()
        return refs

    def component(self, depth, ancestors=()):
        _need(depth <= 24 and len(self.nodes) < 128, "dfm_projection_bounds_unverified")
        # Inherited/inline/position-prefix forms need validated ancestor
        # semantics; ordinary streams have no filer flags prefix. A byte in
        # this range cannot be a supported class identifier length anyway.
        _need(self.peek() & 0xf0 != 0xf0, "dfm_projection_component_prefix_unverified")
        kind, name = self.identifier(), self.identifier()
        refs = self.properties(0, project=True)
        # Retain all declarations, even when an unrelated nested name repeats.
        # Lexical ancestry is not proof of Delphi Owner or runtime Parent.
        self.nodes.append((name, (kind, refs.get("parent"), refs.get("onclick")), ancestors))
        while self.peek():
            self.component(depth + 1, ancestors + (name,))
        self.byte()
        return name

    def project(self):
        _need(self.data[:4] == b"TPF0", "dfm_projection_header_unverified")
        root = self.component(0)
        _need(self.pos == len(self.data), "dfm_projection_trailing_unverified")
        return root, self.nodes


class _DuplicateAmbiguity(_Refused):
    def __init__(self, summary):
        super().__init__("dfm_projection_duplicate_component_unverified")
        self.summary = summary


def _duplicate_ambiguities(root, components, fields, scopes, duplicates):
    # Only called after complete structural projection and a binding refusal.
    # Counts overlap: each duplicate name group contributes at most once per
    # category; no name or value is exported. At most 128 nodes / 64 groups.
    unique = {name: node for name, node, _ in components if name not in duplicates}
    sites = Counter((name, ancestors) for name, _, ancestors in components if name in duplicates)
    categories = {
        "published_field": duplicates & fields.keys(),
        "root_identity": duplicates & ({root} | scopes),
        "parent_target": duplicates & {node[1] for _, node, _ in components},
        "lexical_container": duplicates.intersection(a for _, _, ancestry in components for a in ancestry),
        "same_placement": {name for (name, _), count in sites.items() if count > 1},
        "callback": {name for name, node, _ in components if name in duplicates and node[2] is not None},
        "possible_root_reachability": set(),
        "path_unverified": set(),
    }

    def path_state(name, parent):
        seen, possible = {name}, name in scopes
        # Traverse only unique names. Cycles, absent or ambiguous targets end
        # the bounded walk; a partial chain is not evidence of absence.
        while parent is not None:
            possible |= parent in scopes
            if parent in seen or parent not in unique:
                return possible, True
            seen.add(parent)
            parent = unique[parent][1]
        return possible, False

    paths = {name: path_state(name, node[1]) for name, node in unique.items()}
    for name, (_, parent, _), ancestors in components:
        if name not in duplicates:
            continue
        possible, unresolved = path_state(name, parent)
        for ancestor in ancestors:
            ancestor_possible, ancestor_unresolved = paths.get(ancestor, (ancestor in scopes, True))
            possible |= ancestor_possible
            unresolved |= ancestor_unresolved
        if possible:
            categories["possible_root_reachability"].add(name)
        if unresolved:
            categories["path_unverified"].add(name)
    return {"groups": len(duplicates), **{key: len(names) for key, names in categories.items()}}


def _title_button_bindings(data, fields, methods):
    # Local authored direct root button declarations, never live actions.
    root, components = _DfmProjection(data).project()
    scopes = {"titlemenupanel", "titlemenu"}
    counts = Counter(name for name, _, _ in components)
    duplicates = {name for name, count in counts.items() if count != 1}
    # A published field, explicit Parent target, root identity or lexical
    # container cannot be resolved through ambiguous names. Only unique
    # declarations enter this lookup; no duplicate is overwritten or hidden.
    required = {root} | scopes | set(fields)
    for _, (_, parent, _), ancestors in components:
        if parent is not None:
            required.add(parent)
        required.update(ancestors)
    def refuse_duplicates():
        raise _DuplicateAmbiguity(_duplicate_ambiguities(root, components, fields, scopes, duplicates))

    if duplicates & required:
        refuse_duplicates()
    nodes = {name: node for name, node, _ in components if name not in duplicates}
    outer, inner = nodes.get("titlemenupanel"), nodes.get("titlemenu")
    _need(nodes[root][0] == "ttitlemenu" and outer and inner
          and outer[0] == inner[0] == "thyrgbpanel" and inner[1] == "titlemenupanel"
          and outer[1] in (None, root), "dfm_parent_unverified")
    # Explicit Parent identifiers must resolve without cycles. The lexical
    # streaming containment alone is not a runtime Parent reference.
    def parent_chain(name, parent):
        seen = {name}
        while parent is not None:
            _need(parent in nodes and parent not in seen, "dfm_parent_unverified")
            seen.add(parent)
            parent = nodes[parent][1]
        return seen

    paths = {name: parent_chain(name, node[1]) for name, node in nodes.items()}
    duplicate_sites = set()
    for name, (_, parent, callback), ancestors in components:
        if name in duplicates:
            # Only isolated leaves with no callback and no potential path to
            # the reviewed root may repeat. Even lexical containment can
            # suggest possible reachability, though it cannot prove Owner.
            if not ((name, ancestors) not in duplicate_sites and callback is None
                    and not scopes & parent_chain(name, parent)
                    and not any(scopes & paths[ancestor] for ancestor in ancestors)):
                refuse_duplicates()
            duplicate_sites.add((name, ancestors))

    known, used, bound = set(methods) & _ROOT_NAMES, set(), {}
    for name, (kind, parent, callback), _ in components:
        if callback in known:
            _need(parent == "titlemenu" and kind == "thyrgbbtn", "dfm_root_scope_unverified")
        if parent != "titlemenu":
            continue
        if kind != "thyrgbbtn":
            _need(callback is None, "dfm_root_scope_unverified")
            continue
        _need(name in fields and fields[name][1] == _BUTTON, "dfm_field_unverified")
        _need(callback in methods and callback not in used, "dfm_method_unverified")
        used.add(callback)
        bound[name] = (fields[name][0], methods[callback])
    _need(known <= used, "dfm_root_scope_unverified")
    return bound, len(used - known)


def _title(pe):
    name, instance_size = pe.vmt(_TITLE)
    _need(name == "ttitlemenu" and instance_size >= 0xB0, "vmt_unverified")
    fields, methods = _title_fields(pe, instance_size), _title_methods(pe)
    data = _dfm_identity(pe)
    title = {"field_count": len(fields), "method_count": len(methods),
             "root_method_names": len(set(methods) & _ROOT_NAMES)}
    try:
        _, extras = _title_button_bindings(data, fields, methods)
        title.update(dfm_binding="static_bound", dfm_extra_root_controls=extras)
    except _Refused as exc:
        title.update(dfm_binding="unverified", dfm_binding_reason=str(exc))
        if isinstance(exc, _DuplicateAmbiguity):
            title["dfm_duplicate_ambiguities"] = exc.summary
    return title


def inspect_metadata(image):
    if (type(image) is not bytes or not _HEADERS <= len(image) <= _MAX_FILE
            or hashlib.sha256(image).hexdigest() != EXE_SHA256):
        return {"status": "unavailable", "reason": "unsupported_original_build"}
    try:
        pe = Image(image)
    except _Refused as exc:
        return {"status": "unavailable", "reason": str(exc)}
    # Partial independent facts; no count is interpreted as live visibility,
    # no direct call is interpreted as a per-row list/paint association.
    try:
        title = _title(pe)
    except _Refused as exc:
        title = {"reason": str(exc)}
    calls = tuple(pe.direct_call(*site) for site in _CALLS)
    return {"status": "static_review", "title": title,
            "perform_call": calls[0], "invalidation_call": calls[1],
            "staff_calls": sum(calls[2:5]), "handoff_call": calls[5],
            "list_clear_shape": pe.count_landmark(0x441661, True),
            "list_increment_shape": pe.count_landmark(0x441792, False), "row_paint_join": "unverified"}


def main(argv=None):
    import json
    import os
    from pathlib import Path
    import sys
    args = sys.argv[1:] if argv is None else argv
    result = {"status": "unavailable", "reason": "staged_read_unavailable"}
    if len(args) == 1 and os.name == "nt":
        try:
            root = Path(args[0]).absolute()
            path = root / "SR.exe"
            if root.resolve(strict=True) == root and path.resolve(strict=True) == path and path.is_file():
                with path.open("rb") as stream:
                    image = stream.read(_MAX_FILE + 1)
                result = inspect_metadata(image)
                with path.open("rb") as stream:
                    if stream.read(_MAX_FILE + 1) != image:
                        result = {"status": "unavailable", "reason": "staged_source_changed"}
        except (OSError, ValueError):
            result = {"status": "unavailable", "reason": "staged_read_unavailable"}
    print(json.dumps(result, separators=(",", ":")))
    return 0 if result["status"] == "static_review" else 2


if __name__ == "__main__":
    raise SystemExit(main())
