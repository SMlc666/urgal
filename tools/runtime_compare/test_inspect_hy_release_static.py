"""Asset-free PE and Intel-decoder rows; no stock game or decoder needed."""
import hashlib
import json
from pathlib import Path
import re
import struct
import unittest
from unittest.mock import Mock, patch

import inspect_hy_release_static as hy


_TEXT, _FILE, _SIZE = 0x1000, 0x600, 0xD9000
_MOVE_REVIEWS = ("ends_at_reference", "elsewhere", "not_observed", "ambiguous", "malformed")
_LOCAL = [
    (b"\x8b\xb3\x60\x03\x00\x00", "mov esi, dword ptr [ebx + 0x360]"),
    (b"\x80\x3e\x02", "cmp byte ptr [esi], 2"),
    (b"\x75\x00", None),
    (b"\x8b\x4e\x04", "mov ecx, dword ptr [esi + 4]"),
    (b"\x8b\x56\x08", "mov edx, dword ptr [esi + 8]"),
    (b"\x83\x83\x60\x03\x00\x00\x18", "add dword ptr [ebx + 0x360], 0x18"),
    (b"\xff\x8b\x88\x03\x00\x00", "dec dword ptr [ebx + 0x388]"),
]


def emit(image, rows, pc, data, asm):
    image[_FILE + pc - _TEXT:_FILE + pc - _TEXT + len(data)] = data
    for inner in range(pc + 1, pc + len(data)):
        rows.pop(inner, None)
    rows[pc] = asm


def fixture(local=False):
    image = bytearray(_FILE + _SIZE)
    image[:2] = b"MZ"
    struct.pack_into("<I", image, 0x3C, 0x200)
    struct.pack_into("<4sHHIIIHH", image, 0x200, b"PE\0\0", 0x14C, 8, 0, 0, 0, 0xE0, 2)
    for rel, fmt, val in ((0, "<H", 0x10B), (16, "<I", 0x1000), (28, "<I", hy._BASE),
                          (56, "<I", hy._IMAGE_SIZE), (60, "<I", hy._HEADERS), (92, "<I", 16)):
        struct.pack_into(fmt, image, 0x218 + rel, val)
    sec = 0x218 + 0xE0
    struct.pack_into("<8sIIIIIIHHI", image, sec, b".text", _SIZE, _TEXT, _SIZE, _FILE, 0, 0, 0, 0, 0x60000020)
    for i in range(1, 8):
        struct.pack_into("<8sIIIIIIHHI", image, sec + i * 40, b".bss", 0x1000, _TEXT + _SIZE + (i - 1) * 0x1000,
                         0, 0, 0, 0, 0, 0, 0xC0000080)
    decoded = {pc: "nop" for pc in range(hy._START, hy._STOP)}
    for pc in decoded:
        image[_FILE + pc - _TEXT] = 0x90

    for pc, dst in (hy._MOVE, hy._RELEASE):
        emit(image, decoded, pc, b"\xe8" + struct.pack("<i", dst - pc - 5), f"call 0x{hy._BASE + dst:x} <.text>")
    if local:
        pc = site(0)
        for data, asm in _LOCAL:
            if asm is None:
                skip = hy._RELEASE[0] + 5
                data = b"\x75" + struct.pack("<b", skip - pc - 2)
                asm = f"jne 0x{hy._BASE + skip:x} <.text>"
            emit(image, decoded, pc, data, asm)
            pc += len(data)
    return image, decoded


def site(i):
    return hy._RELEASE[0] - sum(len(b) for b, _ in _LOCAL[i:])


def wire(rows):
    return "".join(f"{pc + hy._BASE:08x}: {asm}\n" for pc, asm in sorted(rows.items()))


def inspect(disk, rows):
    data = bytes(disk)
    with patch.object(hy, "EXE_SHA256", hashlib.sha256(data).hexdigest()):
        return hy.inspect_worker(data, Mock(return_value=wire(rows)))


class HyReleaseStaticTest(unittest.TestCase):
    def test_verified_calls_do_not_imply_order(self):
        for local, order in ((False, "unverified"), (True, "local_front_and_count_before_call")):
            self.assertEqual(inspect(*fixture(local)), {"status": "static_review",
                "dispatch": "type2_call_site_verified", "record_order": order})

    def test_auth_and_decoder_failure_do_not_leak(self):
        data, _ = fixture()
        decoder = Mock(side_effect=hy._Refused("private/path-or-instruction"))
        self.assertEqual(hy.inspect_worker(bytes(data), decoder),
                         {"status": "unavailable", "reason": "unsupported_original_build"})
        decoder.assert_not_called()
        with patch.object(hy, "EXE_SHA256", hashlib.sha256(data).hexdigest()):
            self.assertEqual(hy.inspect_worker(bytes(data), decoder),
                             {"status": "unavailable", "reason": "decoder_unverified"})
        decoder.assert_called_once_with()

    def test_section_padding_noncode_and_overlaps_do_not_qualify(self):
        sec = 0x218 + 0xE0
        for offset, value, reason in ((sec + 8, hy._STOP - _TEXT - 1, "worker_mapping_unverified"),
                                      (sec + 16, hy._STOP - _TEXT - 1, "worker_mapping_unverified"),
                                      (sec + 36, 0x40000020, "worker_mapping_unverified"),
                                      (sec + 40 + 12, _TEXT + 1, "pe_layout_unverified")):
            data, rows = fixture()
            struct.pack_into("<I", data, offset, value)
            self.assertEqual(inspect(data, rows), {"status": "unavailable", "reason": reason})

    def test_requires_both_raw_and_decoded_direct_calls(self):
        for label, (pc, _) in (("release", hy._RELEASE), ("move", hy._MOVE)):
            for mode in ("raw_opcode", "raw_target", "decoded_site", "decoded_opcode",
                         "decoded_target", "decoded_width"):
                with self.subTest(label=label, mode=mode):
                    data, rows = fixture()
                    if mode == "raw_opcode":
                        data[_FILE + pc - _TEXT] = 0x90
                    elif mode == "raw_target":
                        data[_FILE + pc - _TEXT + 1] ^= 1
                    elif mode == "decoded_site":
                        del rows[pc]
                    elif mode == "decoded_opcode":
                        rows[pc] = rows[pc].replace("call", "jmp", 1)
                    elif mode == "decoded_target":
                        rows[pc] = "call 0x12345"
                    else:
                        del rows[pc + 5]
                    expected = {"status": "unavailable", "reason": f"{label}_{mode}_unverified"}
                    if label == "move" and mode.startswith("raw_"):
                        expected.update(release_review="release_decoded_matched", move_review="move_call_malformed")
                    self.assertEqual(inspect(data, rows), expected)

    def test_release_raw_failure_stops_before_decoder_and_prefers_release(self):
        data, rows = fixture()
        for pc, _ in (hy._MOVE, hy._RELEASE):
            data[_FILE + pc - _TEXT] = 0x90
        decoder = Mock(return_value=wire(rows))
        disk = bytes(data)
        with patch.object(hy, "EXE_SHA256", hashlib.sha256(disk).hexdigest()):
            self.assertEqual(hy.inspect_worker(disk, decoder),
                             {"status": "unavailable", "reason": "release_raw_opcode_unverified"})
        decoder.assert_not_called()

    def test_partial_result_decodes_once_and_never_checks_order(self):
        for move_failure in ("opcode", "target"):
            for mode in ("matched", "site", "neighbor", "opcode", "target", "width", "bad_rows", "decoder_error"):
                with self.subTest(move_failure=move_failure, mode=mode):
                    data, rows = fixture(True)
                    move = _FILE + hy._MOVE[0] - _TEXT
                    if move_failure == "opcode":
                        data[move] = 0x90
                    else:
                        data[move + 1] ^= 1
                    pc, target = hy._RELEASE
                    review = f"release_decoded_{mode}"
                    if mode in ("site", "neighbor"):
                        del rows[pc]
                        if mode == "neighbor":
                            rows[pc + 1] = f"call 0x{hy._BASE + target:x} <.text>"
                        review = "release_decoded_site"
                    elif mode == "opcode":
                        rows[pc] = rows[pc].replace("call", "jmp", 1)
                    elif mode == "target":
                        rows[pc] = "call 0x12345"
                    elif mode == "width":
                        del rows[pc + 5]
                    decoder = Mock(return_value=wire(rows))
                    if mode in ("bad_rows", "decoder_error"):
                        if mode == "bad_rows":
                            decoder.return_value = "private/path_or_fragment"
                        else:
                            decoder.side_effect = RuntimeError("private/path_or_fragment")
                        review = "decoder"
                    disk = bytes(data)
                    expected = {
                        "status": "unavailable",
                        "reason": f"move_raw_{move_failure}_unverified",
                        "release_review": review if mode == "matched" else f"{review}_unverified",
                    }
                    if mode == "matched":
                        expected["move_review"] = "move_call_malformed"
                    with (patch.object(hy, "EXE_SHA256", hashlib.sha256(disk).hexdigest()),
                          patch.object(hy, "_local_front_order") as local_order):
                        self.assertEqual(hy.inspect_worker(disk, decoder), expected)
                    decoder.assert_called_once_with()
                    local_order.assert_not_called()

    def test_partial_move_call_categories_require_a_corroborated_row_and_successor(self):
        reference, target = hy._MOVE
        ending, elsewhere = reference - 5, hy._START + 16

        def call(data, rows, pc, dst=target):
            emit(data, rows, pc, b"\xe8" + struct.pack("<i", dst - pc - 5), f"call 0x{hy._BASE + dst:x}")

        for mode, expected in (
            ("return", "ends_at_reference"), ("other", "elsewhere"), ("none", "not_observed"),
            ("different_target", "not_observed"), ("jump", "not_observed"), ("multiple", "ambiguous"),
            ("embedded_e8", "not_observed"), ("text_only", "malformed"), ("raw_only", "malformed"),
            ("bad_width", "malformed"), ("no_successor", "malformed"), ("match_and_forgery", "malformed"),
        ):
            with self.subTest(mode=mode):
                data, rows = fixture(True)
                for pc in range(reference, reference + 5):
                    emit(data, rows, pc, b"\x90", "nop")
                if mode in ("return", "multiple", "bad_width", "match_and_forgery"):
                    call(data, rows, ending)
                if mode in ("other", "multiple"):
                    call(data, rows, elsewhere)
                elif mode == "different_target":
                    call(data, rows, ending, target + 1)
                elif mode == "jump":
                    emit(data, rows, ending, b"\xe9" + struct.pack("<i", target - reference),
                         f"jmp 0x{hy._BASE + target:x}")
                elif mode == "embedded_e8":
                    # Real seven-byte MOV with an embedded E8 rel32 lookalike
                    # that would end at the reference if scanned out of context.
                    imm = target - reference
                    emit(data, rows, ending - 2, b"\xc7\x40\xe8" + struct.pack("<i", imm),
                         f"mov dword ptr [eax - 0x18], 0x{imm:x}")
                elif mode in ("text_only", "match_and_forgery"):
                    emit(data, rows, elsewhere, b"\x90" * 5, f"call 0x{hy._BASE + target:x}")
                elif mode == "raw_only":
                    call(data, rows, ending)
                    rows[ending] = "nop"
                elif mode == "bad_width":
                    rows[ending + 1] = "nop"
                elif mode == "no_successor":
                    call(data, rows, hy._STOP - 5)
                self.assertEqual(inspect(data, rows), {
                    "status": "unavailable", "reason": "move_raw_opcode_unverified",
                    "release_review": "release_decoded_matched", "move_review": f"move_call_{expected}",
                })

    def test_decoded_phase_prefers_release_without_accepting_neighbor(self):
        data, rows = fixture()
        rows[hy._MOVE[0]] = "jmp 0x12345"
        pc, target = hy._RELEASE
        del rows[pc]
        rows[pc + 1] = f"call 0x{hy._BASE + target:x} <.text>"
        self.assertEqual(inspect(data, rows),
                         {"status": "unavailable", "reason": "release_decoded_site_unverified"})

    def test_workflow_only_emits_allowlisted_release_static_receipts(self):
        workflow = (Path(__file__).resolve().parents[2] / ".github/workflows/native-runtime-profile.yml").read_text()
        branch = workflow.rsplit("            if ($hyTitleReleaseStatic) {", 1)[1].split(
            "            if (!$hyPortSmoke)", 1)[0]
        # Isolate the case-sensitive, scalar-only PS branch. Translate only
        # .NET's named-group and absolute-end spellings for this fixture.
        patterns = [(int(code), re.compile(pat.replace("(?<", "(?P<").replace(r"\z", r"\Z")))
                    for code, pat in re.findall(r"\$staticExit -eq ([02]) -and \$rows\[0\] -cmatch '([^']+)'", branch)]
        self.assertEqual(sorted(code for code, _ in patterns), [0, 2, 2, 2])
        self.assertIn("$rows.Count -eq 1 -and $rows[0] -is [string]", branch)
        self.assertEqual([line.strip() for line in branch.splitlines() if "Write-Output" in line and "HY_RELEASE_STATIC" in line], [
            "Write-Output ('HY_RELEASE_STATIC=' + $Matches.order)",
            "Write-Output ('HY_RELEASE_STATIC=' + $Matches.reason)",
            "Write-Output ('HY_RELEASE_STATIC=' + $Matches.reason + ':' + $Matches.release)",
            "Write-Output ('HY_RELEASE_STATIC=' + $Matches.reason + ':release_decoded_matched:' + $Matches.move)",
            "Write-Output 'HY_RELEASE_STATIC=receipt_unverified'",
        ])

        def derive(code, row):
            matches = [m.groupdict() for expected, pattern in patterns
                       if code == expected and (m := pattern.search(row))]
            self.assertLessEqual(len(matches), 1)
            if not matches:
                return "receipt_unverified"
            names = matches[0]
            if "order" in names:
                return names["order"]
            if "move" in names:
                return names["reason"] + ":release_decoded_matched:" + names["move"]
            return names["reason"] + (":" + names["release"] if "release" in names else "")

        def receipt(**value):
            return json.dumps(value, separators=(",", ":"))

        for reason in ("staged_read_unavailable", "staged_source_changed", "unsupported_original_build",
                       "pe_layout_unverified", "worker_mapping_unverified", "decoder_unverified",
                       "release_raw_opcode_unverified", "release_raw_target_unverified", *(
                       f"{anchor}_decoded_{phase}_unverified" for anchor in ("release", "move")
                       for phase in ("site", "opcode", "target", "width"))):
            row = receipt(status="unavailable", reason=reason)
            self.assertEqual(derive(2, row), reason)
            self.assertEqual(derive(0, row), "receipt_unverified")
        for move in ("move_raw_opcode_unverified", "move_raw_target_unverified"):
            for release in ("decoder_unverified", *(
                    f"release_decoded_{stage}_unverified" for stage in ("site", "opcode", "target", "width"))):
                row = receipt(status="unavailable", reason=move, release_review=release)
                self.assertEqual(derive(2, row), f"{move}:{release}")
                self.assertEqual(derive(0, row), "receipt_unverified")
                self.assertEqual(derive(2, receipt(status="unavailable", reason=move, release_review=release,
                                                   move_review="move_call_elsewhere")), "receipt_unverified")
            for suffix in _MOVE_REVIEWS:
                review = f"move_call_{suffix}"
                row = receipt(status="unavailable", reason=move, release_review="release_decoded_matched",
                              move_review=review)
                self.assertEqual(derive(2, row), f"{move}:release_decoded_matched:{review}")
                self.assertEqual(derive(0, row), "receipt_unverified")
                self.assertEqual(derive(2, row + "\n"), "receipt_unverified")
        for record_order in ("local_front_and_count_before_call", "unverified"):
            row = receipt(status="static_review", dispatch="type2_call_site_verified", record_order=record_order)
            self.assertEqual(derive(0, row), record_order)
            self.assertEqual(derive(2, row), "receipt_unverified")
        for row in (
            receipt(status="unavailable", reason="worker_calls_unverified"),
            receipt(status="unavailable", reason="release_raw_target_unverified-C:/private/source"),
            receipt(status="unavailable", reason="release_raw_target_unverified", address="unknown"),
            receipt(status="unavailable", reason="other_decoded_width_unverified"),
            receipt(status="unavailable", reason="move_decoded_width_unverified") + "\n",
            receipt(status="unavailable", reason="move_raw_opcode_unverified"),
            receipt(status="unavailable", reason="move_raw_opcode_unverified",
                    release_review="release_decoded_matched/C:/private/source"),
            receipt(status="unavailable", reason="move_raw_opcode_unverified",
                    release_review="local_front_and_count_before_call"),
            receipt(status="unavailable", reason="move_raw_opcode_unverified",
                    release_review="release_decoded_matched", address="unknown"),
            receipt(status="unavailable", reason="release_raw_opcode_unverified", release_review="release_decoded_matched"),
            receipt(status="unavailable", reason="move_raw_opcode_unverified", release_review="release_decoded_matched"),
            receipt(status="unavailable", reason="move_raw_opcode_unverified",
                    release_review="release_decoded_matched", move_review="move_call_elsewhere:0xdeadbeef"),
            receipt(status="unavailable", reason="move_raw_opcode_unverified",
                    release_review="release_decoded_matched", move_review="Move_Call_Elsewhere"),
            receipt(status="unavailable", reason="move_raw_opcode_unverified",
                    release_review="release_decoded_matched", move_review="move_call_elsewhere", address="unknown"),
        ):
            self.assertEqual(derive(2, row), "receipt_unverified")
        for order in ("unverified\n", "Unverified", "local_front_and_count_before_call:extra"):
            row = receipt(status="static_review", dispatch="type2_call_site_verified", record_order=order)
            self.assertEqual(derive(0, row), "receipt_unverified")

    def test_ambiguous_shape_stays_unverified_but_call_survives(self):
        changes = ((0, "mov esi, dword ptr [ebx + 0x364]"), (1, "cmp byte ptr [esi], 0"),
                   (3, "mov ebx, dword ptr [esi + 4]"), (4, "mov edx, dword ptr [esi + 12]"),
                   (5, "add dword ptr [ebx + 0x360], 0x10"), (5, "call 0x416a44"),
                   (6, "dec dword ptr [edi + 0x388]"))
        cases = []
        for i, new in changes:
            data, rows = fixture(True)
            rows[site(i)] = new
            cases.append((data, rows))
        for i in (1, 2, 6):
            data, rows = fixture(True)
            data[_FILE + site(i) - _TEXT + 1] ^= 1  # Same text, changed instruction.
            cases.append((data, rows))
        for bypass in (f"jmp 0x{hy._BASE + site(3):x}", "jmp eax"):
            data, rows = fixture(True)
            rows[hy._START] = bypass
            cases.append((data, rows))
        for data, rows in cases:
            self.assertEqual(inspect(data, rows), {"status": "static_review",
                "dispatch": "type2_call_site_verified", "record_order": "unverified"})

    def test_direct_inbound_call_and_fabricated_transfer_rows_refuse_order(self):
        for mode in ("real", "hidden", "text_only", "wrong_target"):
            with self.subTest(mode=mode):
                data, rows = fixture(True)
                pc, dst = hy._START, site(3)
                if mode != "text_only":
                    struct.pack_into("<Bi", data, _FILE + pc - _TEXT, 0xE8, dst - pc - 5)
                for gap in range(pc + 1, pc + 5):
                    del rows[gap]
                target = hy._STOP if mode == "wrong_target" else dst
                rows[pc] = "nop" if mode == "hidden" else f"call 0x{hy._BASE + target:x}"
                self.assertEqual(inspect(data, rows), {"status": "static_review",
                    "dispatch": "type2_call_site_verified", "record_order": "unverified"})

    def test_static_stage_copies_only_authenticated_executable(self):
        from pathlib import Path
        import tempfile
        import zipfile
        import stage_hy_original as stage_mod

        exe = b"independent generated exe bytes"
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            archive = root / "fixture.zip"
            with zipfile.ZipFile(archive, "w") as f:
                f.writestr("game/SR.exe", exe)
                f.writestr("game/SR.ini", b"not the original config")
            entries = lambda f: [([entry.filename.split("/")[1]], entry) for entry in f.infolist()]
            with (patch.object(stage_mod, "ZIP_SIZE", archive.stat().st_size),
                  patch.object(stage_mod, "ZIP_SHA256", hashlib.sha256(archive.read_bytes()).hexdigest()),
                  patch.object(stage_mod, "EXE_SHA256", hashlib.sha256(exe).hexdigest()),
                  patch.object(stage_mod, "files", side_effect=entries)):
                output = root / "static"
                stage_mod.stage(archive, output, native_static_only=True)
                self.assertEqual([p.name for p in output.iterdir()], ["SR.exe"])
                self.assertEqual((output / "SR.exe").read_bytes(), exe)
                with self.assertRaisesRegex(ValueError, "stage_mode"):
                    stage_mod.stage(archive, root / "mixed", adapted=True, native_static_only=True)
                with self.assertRaisesRegex(ValueError, "source_ini"):
                    stage_mod.stage(archive, root / "old")
                self.assertFalse((root / "old").exists())


_MOVE_EPILOGUE = 0xD83FF


def move_rel(pc, dst, opcode=0xE9, size=5):
    return bytes([opcode]) + (dst - pc - size).to_bytes(size - 1, "little", signed=True)


def move_generated():
    disk, decoded = fixture()
    rows = {p: "nop" for p in range(hy._MOVE_START, hy._MOVE_STOP)}
    for p in rows:
        disk[_FILE + p - _TEXT] = 0x90
    p = hy._MOVE_START
    for raw, asm in ((b"\x55", "push ebp"), (b"\x8b\xec", "mov ebp, esp"),
                     (b"\x83\xc4\xf0", "add esp, -0x10"), (b"\x53", "push ebx"),
                     (b"\x56", "push esi"), (b"\x57", "push edi")):
        emit(disk, rows, p, raw, asm); p += len(raw)
    emit(disk, decoded, hy._MOVE_CALLER, move_rel(hy._MOVE_CALLER, hy._MOVE_START, 0xE8), "call 0x4d82e4")
    for pc, name in hy._MOVE_SITES:
        if name.endswith("child"):
            emit(disk, rows, pc - 5, move_rel(pc - 5, hy._MOVE_START, 0xE8), "call 0x4d82e4")
        else:
            emit(disk, rows, pc - 3, b"\xff\x50\x44", "call dword ptr [eax + 0x44]")
        body = {
            "held_child": ((b"\x84\xc0", "test al, al"),),
            "idle_child": ((b"\xc6\x45\xff\x00", "mov byte ptr [ebp - 1], 0"),
                           (b"\x8a\x45\xff", "mov al, byte ptr [ebp - 1]")),
            "held_leaf": ((b"\xb0\x01", "mov al, 1"),),
            "idle_leaf": ((b"\x88\x45\xff", "mov byte ptr [ebp - 1], al"),
                          (b"\x8a\x45\xff", "mov al, byte ptr [ebp - 1]")),
        }[name]
        p = pc
        for raw, asm in body:
            emit(disk, rows, p, raw, asm); p += len(raw)
        if name == "held_child":
            # Test incoming AL; each known branch reaches a known constant.
            emit(disk, rows, p, move_rel(p, p + 9, 0x74, 2), f"je 0x{hy._BASE + p + 9:x}")
            emit(disk, rows, p + 2, b"\xb0\x01", "mov al, 1")
            emit(disk, rows, p + 4, move_rel(p + 4, _MOVE_EPILOGUE), "jmp 0x4d83ff")
            emit(disk, rows, p + 9, b"\xb0\x00", "mov al, 0")
            p += 11
        if p < _MOVE_EPILOGUE:
            width = 2 if _MOVE_EPILOGUE - p < 128 else 5
            if _MOVE_EPILOGUE - p >= width:
                emit(disk, rows, p, move_rel(p, _MOVE_EPILOGUE, 0xEB if width == 2 else 0xE9, width), "jmp 0x4d83ff")
    p = _MOVE_EPILOGUE
    for raw, asm in ((b"\x5f", "pop edi"), (b"\x5e", "pop esi"), (b"\x5b", "pop ebx"),
                     (b"\x8b\xe5", "mov esp, ebp"), (b"\x5d", "pop ebp"), (b"\xc2\x04\x00", "ret 0x4")):
        emit(disk, rows, p, raw, asm); p += len(raw)
    assert p == hy._MOVE_STOP
    return disk, rows


def inspect_move_fixture(data, rows):
    data = bytes(data)
    with patch.object(hy, "EXE_SHA256", hashlib.sha256(data).hexdigest()):
        decoder = Mock(return_value=wire(rows))
        result = hy.inspect_move_return(data, decoder)
        decoder.assert_called_once_with()
        return result


class MoveReturnStaticTests(unittest.TestCase):
    def test_known_and_overapproximated_incoming_return(self):
        self.assertEqual(inspect_move_fixture(*move_generated()), {"held_child": "01u", "idle_child": "000",
                                               "held_leaf": "111", "idle_leaf": "01u"})

    def test_pinned_source_and_exact_direct_root_caller(self):
        data, rows = move_generated()
        decoder = Mock(side_effect=RuntimeError("private"))
        unknown = dict.fromkeys((name for _, name in hy._MOVE_SITES), "uuu")
        self.assertEqual(hy.inspect_move_return(bytes(data), decoder), unknown)
        decoder.assert_not_called()
        with patch.object(hy, "EXE_SHA256", hashlib.sha256(bytes(data)).hexdigest()):
            self.assertEqual(hy.inspect_move_return(bytes(data), decoder), unknown)
        decoder.assert_called_once_with()
        data[_FILE + hy._MOVE_CALLER - _TEXT] = 0x90
        decoder.reset_mock()
        with patch.object(hy, "EXE_SHA256", hashlib.sha256(bytes(data)).hexdigest()):
            self.assertEqual(hy.inspect_move_return(bytes(data), decoder), unknown)
        decoder.assert_not_called()

    def test_call_sites_are_exact_in_raw_and_decoded_rows(self):
        for raw, asm in ((b"\xff\x50\x48", "call dword ptr [eax + 0x44]"),
                         (b"\xff\x51\x44", "call dword ptr [eax + 0x44]"),
                         (b"\xff\x50\x44", "call dword ptr [ecx + 0x44]")):
            data, rows = move_generated()
            emit(data, rows, 0xD83F5, raw, asm)
            result = inspect_move_fixture(data, rows)
            self.assertEqual(result["idle_leaf"], "uuu")
            self.assertEqual(result["held_leaf"], "111")
        data, rows = move_generated()
        emit(data, rows, 0xD8373 - 5, move_rel(0xD8373 - 5, hy._MOVE_START + 1, 0xE8), "call 0x4d82e4")
        self.assertEqual(inspect_move_fixture(data, rows)["held_child"], "uuu")

    def test_uncertain_or_nonreturning_tails_do_not_establish_a_boolean(self):
        for raw, asm in ((b"\xc2\x04\x00", "ret 0x4"), (b"\xeb\xfe", "jmp 0x4d8333"),
                         (b"\xb0\x02", "mov al, 2"), (b"\x8a\x45\xff", "mov al, byte ptr [ebp - 1]"),
                         (b"\x88\x03", "mov byte ptr [ebx], al"), (b"\x8b\xe8", "mov ebp, eax"),
                         (b"\xe8\x00\x00\x00\x00", "call 0x4d8338"),
                         (b"\xeb\x00", "jmp 0x4d83ff")):
            data, rows = move_generated()
            emit(data, rows, 0xD8333, raw, asm)
            self.assertEqual(inspect_move_fixture(data, rows)["held_leaf"], "uuu", asm)
        data, rows = move_generated()
        # A direct branch to the middle of the authentic teardown cannot be
        # counted as the routine's normal return to its direct caller.
        emit(data, rows, 0xD8333, move_rel(0xD8333, _MOVE_EPILOGUE + 1), "jmp 0x4d8400")
        self.assertEqual(inspect_move_fixture(data, rows)["held_leaf"], "uuu")

    def test_later_documented_leaf_call_clobbers_prior_values(self):
        data, rows = move_generated()
        # The real known idle leaf returns from the same root routine.
        # A normal subsequent call can only contribute wholly unknown
        # registers/locals. An explicit post-call 1 is still a proof.
        emit(data, rows, 0xD8373, move_rel(0xD8373, 0xD83F5), "jmp 0x4d83f5")
        emit(data, rows, 0xD8378, b"\x90", "nop")
        self.assertEqual(inspect_move_fixture(data, rows)["held_child"], "uuu")
        emit(data, rows, 0xD83F8, b"\xb0\x01", "mov al, 1")
        emit(data, rows, 0xD83FA, move_rel(0xD83FA, _MOVE_EPILOGUE), "jmp 0x4d83ff")
        self.assertEqual(inspect_move_fixture(data, rows)["held_child"], "111")

    def test_existing_owner_static_branch_only_emits_four_finite_facts(self):
        workflow = (Path(__file__).resolve().parents[2] / ".github/workflows/native-runtime-profile.yml").read_text()
        branch = workflow.rsplit("            if ($hyTitleReleaseStatic) {", 1)[1].split("            if (!$hyPortSmoke)", 1)[0]
        self.assertEqual(branch.count("--move-return"), 1)
        self.assertLess(branch.index("[IO.FileShare]::Read"), branch.index("--move-return"))
        self.assertLess(branch.index("--move-return"), branch.index("$source.Dispose()"))
        self.assertIn("$moveReturnRows.Count -eq 1 -and $moveReturnRows[0] -is [string] -and $moveReturnExit -eq 0", branch)
        pattern = re.compile(re.search(r"\$moveReturnRows\[0\] -cmatch '([^']+)'", branch)[1].replace(r"\z", r"\Z"))
        valid = json.dumps(inspect_move_fixture(*move_generated()), separators=(",", ":"))
        self.assertIsNotNone(pattern.fullmatch(valid))
        unknown = json.dumps(dict.fromkeys((name for _, name in hy._MOVE_SITES), "uuu"), separators=(",", ":"))
        self.assertIsNotNone(pattern.fullmatch(unknown))
        for invalid in (valid + "\n", valid + "raw", valid.replace("01u", "0101"),
                        valid.replace("01u", "0x4"), valid.replace("01u", "01U"),
                        valid.replace("01u", "0a1"), valid.replace("held_child", "instruction"),
                        valid[:-1] + ',"private":"bytes"}', valid.replace('"idle_child":"000",', '')):
            self.assertIsNone(pattern.fullmatch(invalid), invalid)
        self.assertEqual([line.strip() for line in branch.splitlines() if "Write-Output" in line and "MOVE_RETURN" in line],
                         ["Write-Output ('HY_MOVE_RETURN_STATIC=' + $moveReturnReceipt)"])
        self.assertNotIn("Write-Output $moveReturnRows", branch)

    def test_register_alias_and_overlapping_stack_locals_are_not_falsely_preserved(self):
        for raw, asm in ((b"\x66\x31\xc0", "xor ax, ax"), (b"\xb4\x01", "mov ah, 1")):
            data, rows = move_generated()
            emit(data, rows, 0xD8333, raw, asm)
            result = inspect_move_fixture(data, rows)
            # An unmodelled AX write refuses; AH must not become AL=1.
            self.assertNotEqual(result["held_leaf"], "111")
        data, rows = move_generated()
        # dword write at [ebp-4] destroys tracked byte [ebp-1]; unknown
        # upper bytes may not retain the earlier AL.
        p = 0xD8333
        for raw, asm in ((b"\x88\x45\xff", "mov byte ptr [ebp - 1], al"),
                         (b"\x89\x55\xfc", "mov dword ptr [ebp - 4], edx"),
                         (b"\x8a\x45\xff", "mov al, byte ptr [ebp - 1]"),
                         (move_rel(p + 9, _MOVE_EPILOGUE), "jmp 0x4d83ff")):
            emit(data, rows, p, raw, asm); p += len(raw)
        self.assertEqual(inspect_move_fixture(data, rows)["held_leaf"], "uuu")
