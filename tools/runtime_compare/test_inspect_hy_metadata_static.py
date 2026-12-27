"""Generated PE/TPF0 identity and RTTI metadata, no stock file or process."""
import hashlib
import io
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


def ident(value):
    return b"\x07" + short(value)


def component(kind, name, properties=(), children=()):
    return (short(kind) + short(name)
            + b"".join(short(key) + value for key, value in properties)
            + b"\0" + b"".join(children) + b"\0")


def set_dfm(image, root, raw):
    write(image, root+0xC4, "<I", len(raw))
    image[meta._DFM_RAW:meta._DFM_RAW+len(raw)] = raw


def bound_fixture(nested=False, extra=False):
    image, _, method_pos, root = fixture()
    # No name-suffix heuristic: several invented aliases explicitly bind
    # root published methods with unrelated component names.
    pairs = [
        ("BtnStart", "BtnStartClick"), ("AliasLoad", "BtnLoadClick"),
        ("AliasAlbum", "BtnAlbumClick"), ("BtnMusic", "BtnMusicClick"),
        ("BtnFreePlay", "BtnFreePlayClick"), ("AliasRank", "BtnRankingClick"),
        ("AliasNet", "BtnNetRankingClick"), ("AliasConfig", "BtnConfigClick"),
        ("AliasExit", "BtnExitClick"),
    ]
    fields = dict(meta._FIELDS, unknownfixture=(0x80, meta._BUTTON))
    aliases = ("AliasLoad", "AliasAlbum", "AliasRank", "AliasNet", "AliasConfig", "AliasExit")
    for i, name in enumerate(aliases):
        fields[name.lower()] = ((0x6C,0x70,0x74,0x78,0x7C,0x84)[i], meta._BUTTON)
    if extra:
        pairs.append(("ExtraControl", "ExtraClick"))
        fields["extracontrol"] = (0x88, meta._BUTTON)
        at = method_pos["btnmusicclick"]
        at += struct.unpack_from("<H", image, offset(at))[0]
        data = struct.pack("<I", 0x440030) + short("ExtraClick")
        put(image, at, struct.pack("<H", 2+len(data)) + data)
        put(image, 0x440030, b"\xc3")
        write(image, _METHOD_TABLE, "<H", 10)
    write(image, meta._FIELD_TABLE, "<HI", len(fields), _CLASS_TABLE)
    pos = meta._FIELD_TABLE+6
    field_pos = {}
    for name, (off, cls) in fields.items():
        field_pos[name] = pos
        data = struct.pack("<IH", off, int(cls == meta._BUTTON)) + short(name)
        put(image, pos, data)
        pos += len(data)
    buttons = tuple(component("THyRGBBtn", name,
        (("OnClick", ident(callback)), ("Parent", ident("TitleMenu"))))
        for name, callback in pairs)
    # Fake component/callback strings inside payloads must never be interpreted.
    unrelated = component("THyRGBText", "Decorative", (
        ("Parent", ident("TitleMenu")),
        ("Data", b"\x0a"+struct.pack("<I",len(buttons[0]))+buttons[0]),
        ("Items", b"\x01\x02\x05\x06"+short("OnClick")+b"\0"),
        ("SetItems", b"\x0b"+short("OnClick")+b"\0"),
        ("Collection", b"\x0e\x02\x00\x01"+short("OnClick")+ident("NotAMethod")+b"\0\0"),
    ))
    panels = (component("THyRGBPanel", "TitleMenuPanel",
                        children=(component("THyRGBPanel", "TitleMenu", (("Parent", ident("TitleMenuPanel")),),
                                            children=buttons+(unrelated,)),))
              if nested else None)
    children = ((panels,) if nested else
                (component("THyRGBPanel", "TitleMenuPanel"),
                 component("THyRGBPanel", "TitleMenu", (("Parent", ident("TitleMenuPanel")),)))+
                buttons+(unrelated,))
    raw = b"TPF0"+component("TTitleMenu", "Fixture", children=children)
    set_dfm(image, root, raw)
    return image, field_pos, root, raw


def inspect(image):
    data = bytes(image)
    with patch.object(meta, "EXE_SHA256", hashlib.sha256(data).hexdigest()):
        return meta.inspect_metadata(data)


class RhythmPaintCodeTests(unittest.TestCase):
    @staticmethod
    def generated():
        image = fixture()[0]
        direct = {0x440317: 0x4CD314, 0x4414B8: 0x43F108, 0x43EE40: 0x43F128,
                  0x4DA7D0: 0x4CCB54, 0x4DA7E0: 0x4CC9A8, 0x4DA7F0: 0x43F108}
        for start, stop in meta._PAINT_SPANS.values():
            put(image, start, b"\x90" * (stop-start))
        for site, target in direct.items():
            put(image, site, b"\xe8" + struct.pack("<i", target-site-5))

        def decode(start, stop):
            rows, pc = [], start
            while pc < stop:
                if pc in direct:
                    rows.append(f"{pc:x}: call 0x{direct[pc]:x}")
                    pc += 5
                else:
                    rows.append(f"{pc:x}: nop")
                    pc += 1
            return "\n".join(rows)
        return bytes(image), direct, decode

    class Reader(io.BytesIO):
        def __init__(self, image):
            super().__init__(image)
            self.reads = []
        def read(self, n=-1):
            self.reads.append((self.tell(), n))
            return super().read(n)

    def test_only_headers_and_fixed_code_read_no_resource_or_raw_output(self):
        image, direct, decode = self.generated()
        reader = self.Reader(image)
        result = meta.inspect_rhythm_paint_code(reader, len(image), decode)
        expected_reads = [(0,meta._HEADERS)] + [(offset(a),16) for a in meta._PAINT_ENTRIES.values()]
        expected_reads += [(offset(a),b-a) for a,b in meta._PAINT_SPANS.values()]
        self.assertEqual(reader.reads, expected_reads)  # Never read RTTI/DFM/.rsrc.
        self.assertEqual(result["status"], "static_review")
        self.assertEqual(result["paint"], "unverified")
        self.assertEqual(result["entry_sha256"], {name: hashlib.sha256(
            image[offset(a):offset(a)+16]).hexdigest() for name,a in meta._PAINT_ENTRIES.items()})
        def fingerprint(address):
            return hashlib.sha256(image[offset(address):offset(address)+16]).hexdigest()
        self.assertEqual(result["bg_copy"], {"site":0x440317,"return":0x44031C,"target":0x4CD314,
                         "site_sha256":fingerprint(0x440317),"return_sha256":fingerprint(0x44031C),
                         "callee_abi":"copy_xy_rect_stack4"})
        self.assertEqual(result["natural_clef"], {"site":0x4414B8,"return":0x4414BD,
                         "target":0x43F108,"site_sha256":fingerprint(0x4414B8),
                         "return_sha256":fingerprint(0x4414BD),"callee_abi":"unverified"})
        self.assertEqual(result["clef_tick"]["target"], 0x43F128)
        self.assertEqual([r["callee_abi"] for r in result["panel_direct_calls"]],
                         ["keyed_xy_rect_stack4","overlay_xy_rect_stack8","unverified"])
        self.assertNotIn("nop",json.dumps(result))
        self.assertNotIn("TPF0",json.dumps(result))

    def test_wrong_decoder_call_or_noncode_target_is_independent_unknown(self):
        image, direct, decode = self.generated()
        bg = meta._PAINT_SPANS["bg"]
        faults = (
            lambda a,b: decode(a,b).replace("call 0x4cd314","call 0x4cc9a8") if (a,b)==bg else decode(a,b),
            lambda a,b: decode(a,b).replace("44031c: nop","44031d: nop") if (a,b)==bg else decode(a,b),
            lambda a,b: "" if (a,b)==bg else decode(a,b),
        )
        for decoder in faults:
            with self.subTest(decoder=decoder):
                result = meta.inspect_rhythm_paint_code(self.Reader(image),len(image),decoder)
                self.assertIsNone(result["bg_copy"])
                self.assertEqual(result["natural_clef"]["target"],0x43F108)
                self.assertEqual(result["paint"],"unverified")
        # A decoded direct call to an actual data section is not a code site.
        raw=bytearray(image); bad=meta._BASE+_RTTI
        put(raw,0x440317,b"\xe8"+struct.pack("<i",bad-0x44031C))
        result=meta.inspect_rhythm_paint_code(self.Reader(bytes(raw)),len(raw),
               lambda a,b:decode(a,b).replace("call 0x4cd314",f"call 0x{bad:x}"))
        self.assertIsNone(result["bg_copy"])
        self.assertEqual(result["natural_clef"]["target"],0x43F108)

    def test_unknown_entry_mapping_never_reads_noncode_resource(self):
        image=bytearray(self.generated()[0])
        # Remove executable flag from the generated .text section.
        struct.pack_into("<I",image,0x218+0xE0+36,0x40000040)
        reader=self.Reader(bytes(image))
        self.assertEqual(meta.inspect_rhythm_paint_code(reader,len(image),lambda *_:self.fail("decoded noncode")),
                         {"status":"unavailable"})
        self.assertEqual(reader.reads,[(0,meta._HEADERS)])


class MetadataTests(unittest.TestCase):
    def test_full_static_structure_still_not_live_or_dfm_binding(self):
        for indirect in (False, True):
            result = inspect(fixture(indirect)[0])
            self.assertEqual(result, {"status": "static_review", "title": {
                "field_count": 6, "method_count": 9, "root_method_names": 9, "dfm_binding": "unverified",
                "dfm_binding_reason": "dfm_reference_unverified"},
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

    def test_explicit_declared_root_bindings_not_name_suffix_or_lexical_parent(self):
        for nested in (False, True):
            for extra in (False, True):
                image, _, _, raw = bound_fixture(nested, extra)
                result = inspect(image)
                self.assertEqual(result["title"], {
                    "field_count": 12+int(extra), "method_count": 9+int(extra),
                    "root_method_names": 9, "dfm_binding": "static_bound",
                    "dfm_extra_root_controls": int(extra)})
                self.assertEqual(result["row_paint_join"], "unverified")
                pe = meta.Image(bytes(image))
                fields, methods = meta._title_fields(pe, 0xD0), meta._title_methods(pe)
                bound, extras = meta._title_button_bindings(raw, fields, methods)
                self.assertEqual(bound["aliasload"], (0x6C, methods["btnloadclick"]))
                self.assertEqual(len(bound), 9+int(extra))
                self.assertEqual(extras, int(extra))

    def test_unverified_binding_preserves_independent_tables_and_calls(self):
        for mode, reason in (
            ("wrong_type", "dfm_reference_unverified"),
            ("duplicate_property", "dfm_projection_duplicate_property_unverified"),
            ("duplicate_component", "dfm_projection_duplicate_component_unverified"),
            ("unknown_value", "dfm_projection_value_tag_unverified"),
            ("malformed_identifier", "dfm_projection_identifier_unverified"),
            ("bad_collection", "dfm_projection_collection_item_unverified"),
            ("truncated", "dfm_projection_truncated_unverified"),
            ("trailing", "dfm_projection_trailing_unverified"),
            ("prefix", "dfm_projection_component_prefix_unverified"),
            ("parent_cycle", "dfm_parent_unverified"),
            ("unresolved_parent", "dfm_parent_unverified"),
            ("missing_parent", "dfm_root_scope_unverified"),
            ("wrong_parent", "dfm_root_scope_unverified"),
            ("wrong_class", "dfm_root_scope_unverified"),
            ("wrong_field", "dfm_field_unverified"),
            ("unknown_method", "dfm_method_unverified"),
            ("duplicate_method", "dfm_method_unverified"),
            ("extra_nonbutton", "dfm_root_scope_unverified"),
        ):
            image, fields, root, raw = bound_fixture(nested=True)
            click = short("OnClick")+ident("BtnLoadClick")
            parent = short("Parent")+ident("TitleMenu")
            alias = component("THyRGBBtn", "AliasLoad",
                              (("OnClick", ident("BtnLoadClick")), ("Parent", ident("TitleMenu"))))
            match mode:
                case "wrong_type":
                    raw = raw.replace(click, short("OnClick")+b"\x06"+short("BtnLoadClick"), 1)
                case "duplicate_property":
                    raw = raw.replace(click, click+short("onclick")+ident("BtnLoadClick"), 1)
                case "duplicate_component":
                    raw = raw.replace(alias, alias+alias, 1)
                case "unknown_value":
                    raw = raw.replace(click, click+short("Other")+b"\xff", 1)
                case "malformed_identifier":
                    raw = raw.replace(click, click+short("Other!")+b"\x08", 1)
                case "bad_collection":
                    raw = raw.replace(click, click+short("Other")+b"\x0e\x06\0", 1)
                case "truncated":
                    raw = raw[:-1]
                case "trailing":
                    raw += b"\0"
                case "prefix":
                    raw = raw.replace(alias, b"\xf1"+alias, 1)
                case "parent_cycle":
                    raw = raw.replace(short("Parent")+ident("TitleMenuPanel"), parent, 1)
                case "unresolved_parent":
                    raw = raw.replace(alias, alias.replace(parent, short("Parent")+ident("Missing")), 1)
                case "missing_parent":
                    raw = raw.replace(alias, alias.replace(parent, b""), 1)
                case "wrong_parent":
                    raw = raw.replace(alias, alias.replace(parent, short("Parent")+ident("TitleMenuPanel")), 1)
                case "wrong_class":
                    raw = raw.replace(alias, alias.replace(short("THyRGBBtn"), short("THyRGBPanel"), 1), 1)
                case "wrong_field":
                    write(image, fields["aliasload"]+4, "<H", 0)
                case "unknown_method":
                    raw = raw.replace(click, short("OnClick")+ident("MissingClick"), 1)
                case "duplicate_method":
                    raw = raw.replace(click, short("OnClick")+ident("BtnMusicClick"), 1)
                case "extra_nonbutton":
                    raw = raw.replace(alias, alias + component("THyRGBPanel", "Extra",
                        (("Parent", ident("TitleMenu")), ("OnClick", ident("MissingClick")))), 1)
            set_dfm(image, root, raw)
            result = inspect(image)
            expected = {
                "field_count": 12, "method_count": 9, "root_method_names": 9,
                "dfm_binding": "unverified", "dfm_binding_reason": reason}
            if mode == "duplicate_component":
                expected["dfm_duplicate_ambiguities"] = {
                    "groups": 1, "published_field": 1, "root_identity": 0,
                    "parent_target": 0, "lexical_container": 0, "same_placement": 1,
                    "callback": 1, "possible_root_reachability": 1, "path_unverified": 0}
            self.assertEqual(result["title"], expected, mode)
            self.assertTrue(result["perform_call"], mode)
            self.assertEqual(result["staff_calls"], 3, mode)
            self.assertEqual(result["row_paint_join"], "unverified", mode)

    def test_duplicate_unreferenced_nested_leaves_do_not_hide_bindings(self):
        for other_spelling in ("Spare", "sPaRe"):
            with self.subTest(other_spelling=other_spelling):
                image, _, root, raw = bound_fixture(nested=True, extra=True)
                expected = inspect(image)
                left = component("THyRGBPanel", "ScopeA",
                                 children=(component("THyRGBText", "Spare"),))
                right = component("THyRGBPanel", "ScopeB",
                                  children=(component("THyRGBNum", other_spelling),))
                raw = raw[:-1] + left + right + b"\0"
                set_dfm(image, root, raw)
                self.assertEqual(inspect(image), expected)
                name, records = meta._DfmProjection(raw).project()
                self.assertEqual(name, "fixture")
                self.assertEqual([(node, ancestors[-1]) for ident_name, node, ancestors in records
                                  if ident_name == "spare"],
                                 [(("thyrgbtext", None, None), "scopea"),
                                  (("thyrgbnum", None, None), "scopeb")])

    def test_duplicate_semantic_or_possible_root_identity_remains_unverified(self):
        def leaf(name="Spare", props=(), children=()):
            return component("THyRGBText", name, props, children)

        def holder(name, child, props=()):
            return component("THyRGBPanel", name, props, children=(child,))

        spare = leaf()
        other = holder("ScopeB", leaf("sPaRe"))
        known = component("THyRGBBtn", "AliasLoad",
                          (("OnClick", ident("BtnLoadClick")), ("Parent", ident("TitleMenu"))))
        root_parent = (("Parent", ident("TitleMenu")),)
        for mode in ("published", "root", "panel", "referenced", "callback", "root_parent",
                     "root_chain", "lexical_root", "lexical_chain", "lexical_container", "same_container",
                     "cycle", "missing"):
            with self.subTest(mode=mode):
                image, _, root, raw = bound_fixture(nested=True)
                old = inspect(image)
                suffix = other
                expected = "dfm_projection_duplicate_component_unverified"
                match mode:
                    case "published":
                        suffix = holder("ScopeA", leaf("aliasLOAD"))
                    case "root":
                        suffix = holder("ScopeA", leaf("fIXTURE"))
                    case "panel":
                        suffix = holder("ScopeA", leaf("TITLEMENU"))
                    case "referenced":
                        suffix += holder("ScopeA", spare)
                        suffix += leaf("Reference", (("Parent", ident("Spare")),))
                    case "callback":
                        suffix += holder("ScopeA", leaf(props=(("OnClick", ident("UnknownClick")),)))
                    case "root_parent":
                        suffix += holder("ScopeA", leaf(props=root_parent))
                    case "root_chain":
                        suffix += holder("ScopeA", leaf(props=(("Parent", ident("Intermediate")),)))
                        suffix += component("THyRGBPanel", "Intermediate", root_parent)
                    case "lexical_root":
                        raw = raw.replace(known, known + spare, 1)
                    case "lexical_chain":
                        suffix += holder("ScopeA", spare, root_parent)
                    case "lexical_container":
                        suffix += holder("ScopeA", leaf(children=(leaf("Nested"),)))
                    case "same_container":
                        suffix = component("THyRGBPanel", "ScopeA", children=(spare, leaf("sPaRe")))
                    case "cycle":
                        suffix += holder("ScopeA", leaf(props=(("Parent", ident("Cycle")),)))
                        suffix += component("THyRGBPanel", "Cycle", (("Parent", ident("Cycle")),))
                        expected = "dfm_parent_unverified"
                    case "missing":
                        suffix += holder("ScopeA", leaf(props=(("Parent", ident("Absent")),)))
                        expected = "dfm_parent_unverified"
                set_dfm(image, root, raw[:-1] + suffix + b"\0")
                result = inspect(image)
                self.assertEqual(result["title"]["dfm_binding"], "unverified")
                self.assertEqual(result["title"]["dfm_binding_reason"], expected)
                if expected == "dfm_parent_unverified":
                    self.assertNotIn("dfm_duplicate_ambiguities", result["title"])
                else:
                    counts = result["title"]["dfm_duplicate_ambiguities"]
                    self.assertTrue(all(type(n) is int and 0 <= n <= counts["groups"]
                                        for n in counts.values()))
                for key in ("field_count", "method_count", "root_method_names"):
                    self.assertEqual(result["title"][key], old["title"][key])
                self.assertEqual({k:v for k,v in result.items() if k != "title"},
                                 {k:v for k,v in old.items() if k != "title"})

    def test_all_duplicate_ambiguities_are_aggregated_after_full_projection(self):
        def leaf(name, props=()):
            return component("THyRGBText", name, props)

        def holder(name, *children):
            return component("THyRGBPanel", name, children=children)

        def parent(name):
            return (("Parent", ident(name)),)

        image, _, root, raw = bound_fixture(nested=True)
        suffix = b"".join((
            holder("ScopeAlias", leaf("AliasLoad")),
            holder("ScopePanel", leaf("TITLEMENU")),
            holder("ScopeShareA", component("THyRGBPanel", "Shared",
                children=(leaf("Reference", parent("Shared")), leaf("Below")))),
            holder("ScopeShareB", component("THyRGBPanel", "sHaReD")),
            holder("ScopeBelowB", leaf("below")),
            holder("ScopeSame", leaf("Same"), leaf("sAME", (("OnClick", ident("Other")),))),
            holder("ScopeReachA", leaf("Reach", parent("TitleMenu"))),
            holder("ScopeReachB", leaf("reach")),
            holder("ScopeCycleA", leaf("CycleLeaf", parent("Cycle"))),
            holder("ScopeCycleB", leaf("cycleleaf")),
            component("THyRGBPanel", "Cycle", parent("Cycle")),
            holder("ScopeMissingA", leaf("MissingLeaf", parent("Absent"))),
            holder("ScopeMissingB", leaf("missingleaf")),
        ))
        complete = raw[:-1] + suffix + b"\0"
        set_dfm(image, root, complete)
        got = inspect(image)
        self.assertEqual(got["title"], {
            "field_count": 12, "method_count": 9, "root_method_names": 9,
            "dfm_binding": "unverified", "dfm_binding_reason": "dfm_projection_duplicate_component_unverified",
            "dfm_duplicate_ambiguities": {
                "groups": 8, "published_field": 2, "root_identity": 1,
                "parent_target": 2, "lexical_container": 2, "same_placement": 1,
                "callback": 2, "possible_root_reachability": 3, "path_unverified": 5}})
        self.assertEqual(got["row_paint_join"], "unverified")
        self.assertEqual(got["staff_calls"], 3)
        # A later grammar failure invalidates the whole projection, so no
        # duplicate census from the structurally incomplete prefix can escape.
        set_dfm(image, root, complete + b"\0")
        malformed = inspect(image)["title"]
        self.assertEqual(malformed["dfm_binding_reason"], "dfm_projection_trailing_unverified")
        self.assertNotIn("dfm_duplicate_ambiguities", malformed)

    def test_duplicate_aggregate_counts_the_bounded_maximum(self):
        image, _, _, root = fixture()
        children = [component("THyRGBText", "Fixture")]
        for i in range(63):
            children.extend((component("THyRGBText", "Group" + str(i)),) * 2)
        raw = b"TPF0" + component("TTitleMenu", "Fixture", children=children)
        set_dfm(image, root, raw)
        title = inspect(image)["title"]
        self.assertEqual(title["dfm_binding_reason"], "dfm_projection_duplicate_component_unverified")
        self.assertEqual(title["dfm_duplicate_ambiguities"], {
            "groups": 64, "published_field": 0, "root_identity": 1,
            "parent_target": 0, "lexical_container": 1, "same_placement": 63,
            "callback": 0, "possible_root_reachability": 0, "path_unverified": 64})
        # Every repeated declaration counts towards the existing node budget.
        children.append(component("THyRGBText", "TooMany"))
        set_dfm(image, root, b"TPF0" + component("TTitleMenu", "Fixture", children=children))
        title = inspect(image)["title"]
        self.assertEqual(title["dfm_binding_reason"], "dfm_projection_bounds_unverified")
        self.assertNotIn("dfm_duplicate_ambiguities", title)

    def test_projection_never_accepts_truncated_or_deep_payload(self):
        raw = bound_fixture()[3]
        for n in range(len(raw)):
            with self.assertRaises(meta._Refused, msg=str(n)):
                meta._DfmProjection(raw[:n]).project()
        # Actual bounds do not depend on a name search or recursion error.
        deep = b"TPF0"+component("TTitleMenu", "Fixture",
                         (("Data", b"\x01"*32 + b"\0"*32),))
        with self.assertRaisesRegex(meta._Refused, "^dfm_projection_bounds_unverified$"):
            meta._DfmProjection(deep).project()
        long_set = b"TPF0"+component("TTitleMenu", "Fixture",
                             (("Data", b"\x0b"+short("X")*8200+b"\0"),))
        with self.assertRaisesRegex(meta._Refused, "^dfm_projection_bounds_unverified$"):
            meta._DfmProjection(long_set).project()
        with self.assertRaisesRegex(meta._Refused, "^dfm_projection_header_unverified$"):
            meta._DfmProjection(b"BAD!" + raw[4:]).project()
        with self.assertRaisesRegex(meta._Refused, "^dfm_projection_truncated_unverified$"):
            meta._DfmProjection(raw[:-1]).project()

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
        bound = inspect(bound_fixture(extra=True)[0])
        self.assertTrue(admitted(0, bound))
        self.assertFalse(admitted(0, {**bound, "title": {**bound["title"], "dfm_extra_root_controls": 128}}))
        for reason in ("truncated", "identifier", "component_prefix", "duplicate_property",
                       "value_tag", "collection_item", "bounds", "trailing", "header"):
            self.assertTrue(admitted(0, {**result, "title": {**result["title"],
                "dfm_binding_reason": "dfm_projection_" + reason + "_unverified"}}), reason)
        duplicate_image, _, duplicate_root, duplicate_raw = bound_fixture()
        set_dfm(duplicate_image, duplicate_root, duplicate_raw[:-1] +
                component("THyRGBText", "AliasLoad") + b"\0")
        duplicate = inspect(duplicate_image)
        self.assertTrue(admitted(0, duplicate))
        self.assertFalse(admitted(2, duplicate))
        title = duplicate["title"]
        counts = title["dfm_duplicate_ambiguities"]
        for bad in ({"groups": 0}, {"groups": 65}, {"callback": 65},
                    {"path_unverified": "raw/path"}, {"name": "spare"}, {"parent_target": -1}):
            self.assertFalse(admitted(0, {**duplicate, "title": {**title,
                "dfm_duplicate_ambiguities": {**counts, **bad}}}))
        self.assertFalse(admitted(0, {**duplicate, "title": {
            k: v for k, v in title.items() if k != "dfm_duplicate_ambiguities"}}))
        self.assertFalse(admitted(0, {**result, "title": {**result["title"],
            "dfm_duplicate_ambiguities": counts}}))
        self.assertFalse(admitted(0, {**bound, "title": {**bound["title"],
            "dfm_duplicate_ambiguities": counts}}))
        for bad in ("raw/path", "dfm_projection_unverified", "dfm_projection_private_unverified"):
            self.assertFalse(admitted(0, {**result, "title": {**result["title"], "dfm_binding_reason": bad}}))
        self.assertFalse(admitted(0, {**bound, "title": {**bound["title"], "dfm_binding": "live"}}))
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
