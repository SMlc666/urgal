"""Generated PE-only proof of the bounded Move return classifier."""
import hashlib
import json
from pathlib import Path
import re
import unittest
from unittest.mock import Mock, patch

import inspect_hy_move_return_static as move
from test_inspect_hy_release_static import fixture, emit, wire, _FILE, _TEXT


_EPILOGUE = 0xD83FF


def rel(pc, dst, opcode=0xE9, size=5):
    return bytes([opcode]) + (dst - pc - size).to_bytes(size - 1, "little", signed=True)


def generated():
    disk, decoded = fixture()
    rows = {p: "nop" for p in range(move._START, move._STOP)}
    for p in rows:
        disk[_FILE + p - _TEXT] = 0x90
    p = move._START
    for raw, asm in ((b"\x55", "push ebp"), (b"\x8b\xec", "mov ebp, esp"),
                     (b"\x83\xc4\xf0", "add esp, -0x10"), (b"\x53", "push ebx"),
                     (b"\x56", "push esi"), (b"\x57", "push edi")):
        emit(disk, rows, p, raw, asm); p += len(raw)
    emit(disk, decoded, move._CALLER, rel(move._CALLER, move._START, 0xE8), "call 0x4d82e4")
    for pc, name in move._SITES:
        if name.endswith("child"):
            emit(disk, rows, pc - 5, rel(pc - 5, move._START, 0xE8), "call 0x4d82e4")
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
            emit(disk, rows, p, rel(p, p + 9, 0x74, 2), f"je 0x{move._BASE + p + 9:x}")
            emit(disk, rows, p + 2, b"\xb0\x01", "mov al, 1")
            emit(disk, rows, p + 4, rel(p + 4, _EPILOGUE), "jmp 0x4d83ff")
            emit(disk, rows, p + 9, b"\xb0\x00", "mov al, 0")
            p += 11
        if p < _EPILOGUE:
            width = 2 if _EPILOGUE - p < 128 else 5
            if _EPILOGUE - p >= width:
                emit(disk, rows, p, rel(p, _EPILOGUE, 0xEB if width == 2 else 0xE9, width), "jmp 0x4d83ff")
    p = _EPILOGUE
    for raw, asm in ((b"\x5f", "pop edi"), (b"\x5e", "pop esi"), (b"\x5b", "pop ebx"),
                     (b"\x8b\xe5", "mov esp, ebp"), (b"\x5d", "pop ebp"), (b"\xc2\x04\x00", "ret 0x4")):
        emit(disk, rows, p, raw, asm); p += len(raw)
    assert p == move._STOP
    return disk, rows


def inspect(data, rows):
    data = bytes(data)
    with patch.object(move, "EXE_SHA256", hashlib.sha256(data).hexdigest()):
        decoder = Mock(return_value=wire(rows))
        result = move.inspect_move_return(data, decoder)
        decoder.assert_called_once_with()
        return result


class MoveReturnStaticTests(unittest.TestCase):
    def test_known_and_overapproximated_incoming_return(self):
        self.assertEqual(inspect(*generated()), {"held_child": "01u", "idle_child": "000",
                                               "held_leaf": "111", "idle_leaf": "01u"})

    def test_pinned_source_and_exact_direct_root_caller(self):
        data, rows = generated()
        decoder = Mock(side_effect=RuntimeError("private"))
        unknown = dict.fromkeys((name for _, name in move._SITES), "uuu")
        self.assertEqual(move.inspect_move_return(bytes(data), decoder), unknown)
        decoder.assert_not_called()
        with patch.object(move, "EXE_SHA256", hashlib.sha256(bytes(data)).hexdigest()):
            self.assertEqual(move.inspect_move_return(bytes(data), decoder), unknown)
        decoder.assert_called_once_with()
        data[_FILE + move._CALLER - _TEXT] = 0x90
        decoder.reset_mock()
        with patch.object(move, "EXE_SHA256", hashlib.sha256(bytes(data)).hexdigest()):
            self.assertEqual(move.inspect_move_return(bytes(data), decoder), unknown)
        decoder.assert_not_called()

    def test_call_sites_are_exact_in_raw_and_decoded_rows(self):
        for raw, asm in ((b"\xff\x50\x48", "call dword ptr [eax + 0x44]"),
                         (b"\xff\x51\x44", "call dword ptr [eax + 0x44]"),
                         (b"\xff\x50\x44", "call dword ptr [ecx + 0x44]")):
            data, rows = generated()
            emit(data, rows, 0xD83F5, raw, asm)
            result = inspect(data, rows)
            self.assertEqual(result["idle_leaf"], "uuu")
            self.assertEqual(result["held_leaf"], "111")
        data, rows = generated()
        emit(data, rows, 0xD8373 - 5, rel(0xD8373 - 5, move._START + 1, 0xE8), "call 0x4d82e4")
        self.assertEqual(inspect(data, rows)["held_child"], "uuu")

    def test_uncertain_or_nonreturning_tails_do_not_establish_a_boolean(self):
        for raw, asm in ((b"\xc2\x04\x00", "ret 0x4"), (b"\xeb\xfe", "jmp 0x4d8333"),
                         (b"\xb0\x02", "mov al, 2"), (b"\x8a\x45\xff", "mov al, byte ptr [ebp - 1]"),
                         (b"\x88\x03", "mov byte ptr [ebx], al"), (b"\x8b\xe8", "mov ebp, eax"),
                         (b"\xe8\x00\x00\x00\x00", "call 0x4d8338"),
                         (b"\xeb\x00", "jmp 0x4d83ff")):
            data, rows = generated()
            emit(data, rows, 0xD8333, raw, asm)
            self.assertEqual(inspect(data, rows)["held_leaf"], "uuu", asm)
        data, rows = generated()
        # A direct branch to the middle of the authentic teardown cannot be
        # counted as the routine's normal return to its direct caller.
        emit(data, rows, 0xD8333, rel(0xD8333, _EPILOGUE + 1), "jmp 0x4d8400")
        self.assertEqual(inspect(data, rows)["held_leaf"], "uuu")

    def test_later_documented_leaf_call_clobbers_prior_values(self):
        data, rows = generated()
        # The real known idle leaf returns from the same root routine.
        # A normal subsequent call can only contribute wholly unknown
        # registers/locals. An explicit post-call 1 is still a proof.
        emit(data, rows, 0xD8373, rel(0xD8373, 0xD83F5), "jmp 0x4d83f5")
        emit(data, rows, 0xD8378, b"\x90", "nop")
        self.assertEqual(inspect(data, rows)["held_child"], "uuu")
        emit(data, rows, 0xD83F8, b"\xb0\x01", "mov al, 1")
        emit(data, rows, 0xD83FA, rel(0xD83FA, _EPILOGUE), "jmp 0x4d83ff")
        self.assertEqual(inspect(data, rows)["held_child"], "111")

    def test_existing_owner_static_branch_only_emits_four_finite_facts(self):
        workflow = (Path(__file__).resolve().parents[2] / ".github/workflows/native-runtime-profile.yml").read_text()
        branch = workflow.rsplit("            if ($hyTitleReleaseStatic) {", 1)[1].split("            if (!$hyPortSmoke)", 1)[0]
        self.assertEqual(branch.count("--move-return"), 1)
        self.assertLess(branch.index("[IO.FileShare]::Read"), branch.index("--move-return"))
        self.assertLess(branch.index("--move-return"), branch.index("$source.Dispose()"))
        self.assertIn("$moveReturnRows.Count -eq 1 -and $moveReturnRows[0] -is [string] -and $moveReturnExit -eq 0", branch)
        pattern = re.compile(re.search(r"\$moveReturnRows\[0\] -cmatch '([^']+)'", branch)[1].replace(r"\z", r"\Z"))
        valid = json.dumps(inspect(*generated()), separators=(",", ":"))
        self.assertIsNotNone(pattern.fullmatch(valid))
        unknown = json.dumps(dict.fromkeys((name for _, name in move._SITES), "uuu"), separators=(",", ":"))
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
            data, rows = generated()
            emit(data, rows, 0xD8333, raw, asm)
            result = inspect(data, rows)
            # An unmodelled AX write refuses; AH must not become AL=1.
            self.assertNotEqual(result["held_leaf"], "111")
        data, rows = generated()
        # dword write at [ebp-4] destroys tracked byte [ebp-1]; unknown
        # upper bytes may not retain the earlier AL.
        p = 0xD8333
        for raw, asm in ((b"\x88\x45\xff", "mov byte ptr [ebp - 1], al"),
                         (b"\x89\x55\xfc", "mov dword ptr [ebp - 4], edx"),
                         (b"\x8a\x45\xff", "mov al, byte ptr [ebp - 1]"),
                         (rel(p + 9, _EPILOGUE), "jmp 0x4d83ff")):
            emit(data, rows, p, raw, asm); p += len(raw)
        self.assertEqual(inspect(data, rows)["held_leaf"], "uuu")


if __name__ == "__main__":
    unittest.main()
