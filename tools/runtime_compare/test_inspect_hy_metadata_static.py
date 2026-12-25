"""Generated PE/TPF0 identity and RTTI metadata, no stock file or process."""
import hashlib
import json
from pathlib import Path
import re
import struct
import unittest
from unittest.mock import patch

import inspect_hy_metadata_static as meta


_TEXT, _RTTI, _RSRC = 0x1000, 0x180000, 0x220000
_TEXT_RAW, _RTTI_RAW, _RSRC_RAW = 0x600, 0xE0600, 0x20F000
_METHOD_TABLE, _CLASS_TABLE = 0x58B000, 0x58C000


def short(name):
    name = name.encode("ascii")
    return bytes([len(name)]) + name


def offset(va):
    rva = va - meta._BASE
    if rva >= _RSRC:
        return _RSRC_RAW + rva - _RSRC
    if rva >= _RTTI:
        return _RTTI_RAW + rva - _RTTI
    return _TEXT_RAW + rva - _TEXT


def put(image, va, data):
    i = offset(va)
    image[i:i + len(data)] = data


def write(image, va, fmt, *data):
    put(image, va, struct.pack(fmt, *data))


def fixture(indirect=False):
    image = bytearray(_RSRC_RAW + 0x3000)
    image[:2] = b"MZ"
    struct.pack_into("<I", image, 0x3C, 0x200)
    struct.pack_into("<4sHHIIIHH", image, 0x200, b"PE\0\0", 0x14C, 8, 0, 0, 0, 0xE0, 2)
    for rel, fmt, val in ((0, "<H", 0x10B), (16, "<I", 0x1000), (28, "<I", meta._BASE),
                          (56, "<I", 0x251000), (60, "<I", meta._HEADERS), (92, "<I", 16),
                          (112, "<I", _RSRC), (116, "<I", 0x3000)):
        struct.pack_into(fmt, image, 0x218 + rel, val)
    table = 0x218 + 0xE0
    sections = [(b".text", 0xE0000, _TEXT, 0xE0000, _TEXT_RAW, 0x60000020),
                (b".rtti", 0x50000, _RTTI, 0x50000, _RTTI_RAW, 0x40000040),
                (b".rsrc", 0x3000, _RSRC, 0x3000, _RSRC_RAW, 0x40000040)]
    sections += [(b".bss", 0x1000, 0x230000+i*0x1000, 0, 0, 0xC0000080) for i in range(5)]
    for i, (name, virtual, rva, raw_size, raw, flags) in enumerate(sections):
        struct.pack_into("<8sIIIIIIHHI", image, table+i*40, name, virtual, rva, raw_size, raw, 0, 0, 0, 0, flags)

    for address, name, size, name_address in (
        (meta._TITLE, "TTitleMenu", 0xD0, 0x59F000),
        (meta._PANEL, "THyRGBPanel", 0x100, 0x59F100),
        (meta._BUTTON, "THyRGBBtn", 0x150, 0x59F200),
    ):
        write(image, address-0x4C, "<I", address)
        write(image, address-0x2C, "<II", name_address, size)
        put(image, name_address, short(name))
    write(image, meta._TITLE-0x38, "<II", meta._FIELD_TABLE, _METHOD_TABLE)
    refs = [meta._PANEL, meta._BUTTON]
    if indirect:
        for i, pointer in enumerate(refs):
            write(image, 0x58D000+i*4, "<I", pointer)
        refs = [0x58D000, 0x58D004]
    write(image, _CLASS_TABLE, "<HII", 2, *refs)
    fields = [(name, off, int(kind == meta._BUTTON)) for name, (off, kind) in meta._FIELDS.items()]
    fields += [("unknownfixture", 0x80, 1)]
    write(image, meta._FIELD_TABLE, "<HI", len(fields), _CLASS_TABLE)
    field_pos = {}
    pos = meta._FIELD_TABLE + 6
    for name, off, index in fields:
        field_pos[name] = pos
        data = struct.pack("<IH", off, index) + short(name)
        put(image, pos, data)
        pos += len(data)
    methods = dict(meta._METHODS)
    methods.update(btnloadclick=0x440000, btnalbumclick=0x440010, btnmusicclick=0x440020)
    method_pos = {}
    write(image, _METHOD_TABLE, "<H", len(methods))
    pos = _METHOD_TABLE + 2
    for name, address in methods.items():
        method_pos[name] = pos
        item = struct.pack("<I", address) + short(name)
        put(image, pos, struct.pack("<H", 2+len(item)) + item)
        put(image, address, b"\xc3")
        pos += 2+len(item)
    for source, target in meta._CALLS:
        put(image, source, b"\xe8" + struct.pack("<i", target-source-5))
        put(image, target, b"\xc3")

    put(image, 0x441661, b"\xc7\x83" + struct.pack("<II", 0x1C00, 0))
    put(image, 0x441792, b"\xff\x83" + struct.pack("<I", 0x1C00))

    # Generated RCDATA directory and minimal valid TPF0 tree. A callback
    # name inside this fixture is deliberately NOT proof of DFM binding.
    root = meta._BASE + _RSRC
    for p, key, next in ((0, 10, 0x80000040), (0x40, 1, 0x80000080), (0x80, 0x409, 0xC0)):
        write(image, root+p+12, "<HHII", 0, 1, key, next)
    raw = b"TPF0" + short("TTitleMenu") + short("Fixture") + b"\0" + short("THyRGBBtn") + short("BtnStart")
    raw += short("OnClick") + b"\x06" + short("BtnStartClick") + b"\0\0\0"
    dfm_rva = _RSRC + meta._DFM_RAW - _RSRC_RAW
    write(image, root + 0xC0, "<IIII", dfm_rva, len(raw), 0, 0)
    put(image, meta._BASE + dfm_rva, raw)
    return image, field_pos, method_pos, root


def inspect(image):
    data = bytes(image)
    with patch.object(meta, "EXE_SHA256", hashlib.sha256(data).hexdigest()):
        return meta.inspect_metadata(data)


class MetadataTests(unittest.TestCase):
    def test_full_static_structure_still_not_live_or_dfm_binding(self):
        for indirect in (False, True):
            result = inspect(fixture(indirect)[0])
            self.assertEqual(result, {"status": "static_review", "title": {
                "field_count": 6, "method_count": 9, "root_method_names": 9, "dfm_binding": "unverified"},
                "perform_call": True, "invalidation_call": True, "staff_calls": 3,
                "handoff_call": True, "list_clear_shape": True, "list_increment_shape": True,
                "row_paint_join": "unverified"})

    def test_digest_first_and_pe_overlap(self):
        image = fixture()[0]
        self.assertEqual(meta.inspect_metadata(bytes(image)),
                         {"status": "unavailable", "reason": "unsupported_original_build"})
        struct.pack_into("<I", image, 0x218 + 0xE0 + 40 + 12, _TEXT + 4)
        self.assertEqual(inspect(image), {"status": "unavailable", "reason": "pe_layout_unverified"})

    def test_field_and_class_guards(self):
        for mode in ("vmt", "fieldptr", "count", "offset", "index", "class_self", "class_swap",
                     "duplicate", "name", "mixed_indirection", "short_bound"):
            image, field, _, _ = fixture(mode == "mixed_indirection")
            if mode == "vmt":
                write(image, meta._TITLE - 0x4C, "<I", 0)
            elif mode == "fieldptr":
                write(image, meta._TITLE - 0x38, "<I", meta._FIELD_TABLE+1)
            elif mode == "count":
                write(image, meta._FIELD_TABLE, "<H", 129)
            elif mode == "offset":
                write(image, field["btnstart"], "<I", 0xD0)
            elif mode == "index":
                write(image, field["btnstart"]+4, "<H", 2)
            elif mode == "class_self":
                write(image, meta._BUTTON-0x4C, "<I", 0)
            elif mode == "class_swap":
                write(image, field["btnstart"]+4, "<H", 0)
            elif mode == "duplicate":
                write(image, field["btnfreeplay"], "<I", 0x58)
            elif mode == "name":
                put(image, field["btnstart"]+6, b"\x00")
            elif mode == "mixed_indirection":
                write(image, _CLASS_TABLE+2, "<I", meta._PANEL)
            else:
                write(image, meta._FIELD_TABLE+2, "<I", meta._BASE + _RTTI + 0x50000 - 2)
            got = inspect(image)
            self.assertIn("reason", got["title"], mode)
            self.assertTrue(got["perform_call"], mode)
            self.assertEqual(got["row_paint_join"], "unverified")

    def test_method_records_and_known_callback(self):
        for mode in ("count", "length", "code", "known_target", "duplicate", "name"):
            image, _, method, _ = fixture()
            p = method["btnstartclick"]
            if mode == "count":
                write(image, _METHOD_TABLE, "<H", 129)
            elif mode == "length":
                write(image, p, "<H", 6)
            elif mode == "code":
                write(image, p+2, "<I", meta._TITLE)
            elif mode == "known_target":
                write(image, p+2, "<I", 0x440050)
            elif mode == "duplicate":
                write(image, p+2, "<I", meta._METHODS["btnfreeplayclick"])
            else:
                put(image, p+6, b"\xff")
            got = inspect(image)
            self.assertIn("reason", got["title"], mode)
            self.assertTrue(got["handoff_call"], mode)

    def test_dfm_identity_negative_not_a_parser(self):
        for mode in ("no_rcdata", "wrong_magic", "wrong_class", "short_root", "orphan", "duplicate"):
            image, _, _, root = fixture()
            if mode == "no_rcdata":
                write(image, root+16, "<I", 6)
            elif mode == "wrong_magic":
                image[meta._DFM_RAW] ^= 1
            elif mode == "wrong_class":
                image[meta._DFM_RAW+5] ^= 1
            elif mode == "short_root":
                write(image, root+0xC4, "<I", 16)
            elif mode == "orphan":
                write(image, root+0xC0, "<I", _RSRC+0x100)
            else:
                write(image, root+0x80+14, "<H", 2)
                write(image, root+0x80+24, "<II", 0x410, 0xC0)
            got = inspect(image)
            self.assertIn("reason", got["title"], mode)
            self.assertEqual(got["staff_calls"], 3, mode)
        # Root identity is not enough to prove a single component binding.
        image = fixture()[0]
        i = image.find(b"BtnStartClick", meta._DFM_RAW)
        image[i] ^= 1
        self.assertEqual(inspect(image)["title"]["dfm_binding"], "unverified")

    def test_list_shape_is_not_row_or_unit_proof(self):
        for clear in (b"\xc7\x83" + struct.pack("<II", 0x1C00, 1),
                      b"\xc7\x83" + struct.pack("<II", 0x1C04, 0),
                      b"\xc7\x8b" + struct.pack("<II", 0x1C00, 0)):
            image = fixture()[0]
            put(image, 0x441661, clear)
            self.assertFalse(inspect(image)["list_clear_shape"])
        for increment in (b"\xff\x8b" + struct.pack("<I", 0x1C00),
                          b"\x83\x83" + struct.pack("<I", 0x1C00) + b"\x02",
                          b"\xff\x83" + struct.pack("<I", 0x1C04)):
            image = fixture()[0]
            put(image, 0x441792, increment)
            self.assertFalse(inspect(image)["list_increment_shape"])
        image = fixture()[0]
        put(image, 0x44165F, b"\x31\xc0\x89\x83" + struct.pack("<I", 0x1C00))
        put(image, 0x441792, b"\x83\x83" + struct.pack("<I", 0x1C00) + b"\x01")
        got = inspect(image)
        self.assertTrue(got["list_clear_shape"])
        self.assertTrue(got["list_increment_shape"])
        self.assertEqual(got["row_paint_join"], "unverified")
        put(image, 0x44165F, b"\x31\xc9")
        self.assertFalse(inspect(image)["list_clear_shape"])

    def test_existing_workflow_only_emits_admitted_metadata_scalars(self):
        workflow = (Path(__file__).resolve().parents[2] / ".github/workflows/native-runtime-profile.yml").read_text()
        branch = workflow.rsplit("            if ($hyTitleReleaseStatic) {", 1)[1].split(
            "            if (!$hyPortSmoke)", 1)[0]
        self.assertIn("inspect_hy_metadata_static.py", branch)
        self.assertIn("$metadataRows.Count -eq 1", branch)
        self.assertLess(branch.index("[IO.File]::Open"), branch.index("inspect_hy_metadata_static.py"))
        self.assertLess(branch.index("inspect_hy_metadata_static.py"), branch.index("$source.Dispose()"))
        self.assertEqual(branch.count("Write-Output ('HY_METADATA_STATIC=' + $metadataReceipt)"), 1)
        patterns = [(int(code), re.compile(pat.replace(r"\z", r"\Z")))
                    for code, pat in re.findall(r"\$metadataExit -eq ([02]) -and \$metadataRows\[0\] -cmatch '([^']+)'", branch)]
        self.assertEqual([code for code, _ in patterns], [0, 2])

        def admitted(code, row):
            text = json.dumps(row, separators=(",", ":"))
            return any(code == allowed and pattern.fullmatch(text) for allowed, pattern in patterns)

        result = inspect(fixture()[0])
        self.assertTrue(admitted(0, result))
        self.assertFalse(admitted(2, result))
        image = fixture()[0]
        write(image, meta._TITLE-0x4C, "<I", 0)
        self.assertTrue(admitted(0, inspect(image)))
        self.assertTrue(admitted(2, {"status":"unavailable","reason":"staged_source_changed"}))
        for extra in ({"raw":"private/path"}, {"staff_calls":4}, {"row_paint_join":"pass"},
                      {"title":{"reason":"garbage"}}, {"title":{"field_count":129,"method_count":9,
                       "root_method_names":9,"dfm_binding":"unverified"}}):
            self.assertFalse(admitted(0, {**result, **extra}))

    def test_exact_raw_call_target_and_non_code_refuse_independently(self):
        for index, (source, _) in enumerate(meta._CALLS):
            for corrupt in (0, 1):
                image = fixture()[0]
                image[offset(source)+corrupt] ^= 1
                got = inspect(image)
                self.assertEqual(got["title"]["root_method_names"], 9)
                self.assertEqual(got["perform_call"], index != 0)
                self.assertEqual(got["invalidation_call"], index != 1)
                self.assertEqual(got["staff_calls"], 2 if 2 <= index <= 4 else 3)
                self.assertEqual(got["handoff_call"], index != 5)
                self.assertEqual(got["row_paint_join"], "unverified")


if __name__ == "__main__":
    unittest.main()
