"""Pinned SR title metadata and documented rhythm landmarks, no process launch.

This is a diagnostic of compiler metadata, never a live action catalog or a
row/paint join. All source addresses, strings and bytes remain local.
"""
import hashlib
import re
import struct

from native.hy_sr_dispatch import EXE_SHA256
from inspect_hy_release_static import _BASE, _HEADERS, _MAX_FILE, _mapped_sections, _need, _Refused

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
    # tree. Only the root class is parsed; no duplicate full DFM loader.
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
    # The fixture's root starts immediately after TPF0. Other filer
    # variants are unverified, not guessed as a full membership match.
    name = b"TTitleMenu"
    _need(data[:4] == b"TPF0" and data[4:5] == bytes([len(name)])
          and data[5:5 + len(name)] == name, "dfm_identity_unverified")
    i = 5 + len(name)
    _need(i < len(data) and 1 <= data[i] <= 64 and i + 1 + data[i] <= len(data)
          and _ID.fullmatch(data[i + 1:i + 1 + data[i]]), "dfm_identity_unverified")


def _title(pe):
    name, instance_size = pe.vmt(_TITLE)
    _need(name == "ttitlemenu" and instance_size >= 0xB0, "vmt_unverified")
    fields, methods = _title_fields(pe, instance_size), _title_methods(pe)
    _dfm_identity(pe)
    return {"field_count": len(fields), "method_count": len(methods),
            "root_method_names": len(set(methods) & _ROOT_NAMES), "dfm_binding": "unverified"}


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
