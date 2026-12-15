"""Asset-free fake-memory cases for the native Windows original witness."""
import ctypes as ct
import hashlib
import struct
import unittest
from unittest.mock import Mock, patch

import windows_original_state as win


def pe_fixture():
    """Generate a small templated image layout, not the actual executable."""
    image = bytearray(0x225000)
    image[:2] = b"MZ"
    struct.pack_into("<I", image, 0x3C, 0x200)
    struct.pack_into("<4sHHIIIHH", image, 0x200, b"PE\0\0", 0x14C, 8, 0, 0, 0, 0xE0, 0x30E)
    opt = 0x218
    struct.pack_into("<H", image, opt, 0x10B)
    struct.pack_into("<I", image, opt + 16, 0x1000)
    struct.pack_into("<I", image, opt + 28, win.native.PE_BASE)
    struct.pack_into("<II", image, opt + 56, win._IMAGE_SIZE, 0x600)
    struct.pack_into("<I", image, opt + 92, 16)
    entries = (
        (b".text", 0x17C000, 0x1000, 0x17B400, 0x600, 0x60000020),
        (b".data", 0x87000, 0x17D000, 0x5FC00, 0x17BA00, 0xC0000040),
        (b".tls", 0x1000, 0x204000, 0x200, 0x1DB600, 0xC0000040),
        (b".rdata", 0x1000, 0x205000, 0x200, 0x1DB800, 0x50000040),
        (b".idata", 0x3000, 0x206000, 0x2E00, 0x1DBA00, 0x40000040),
        (b".edata", 0x10000, 0x209000, 0xF600, 0x1DE800, 0x40000040),
        (b".rsrc", 0x24000, 0x219000, 0x23800, 0x1EDE00, 0x40000040),
        (b".reloc", 0x14000, 0x23D000, 0x13A00, 0x211600, 0x50000040),
    )
    for i, (name, vsize, rva, raw_size, raw, flags) in enumerate(entries):
        win._SECTION.pack_into(image, opt + 0xE0 + i * win._SECTION.size, name, vsize, rva,
                               raw_size, raw, 0, 0, 0, 0, flags)
    struct.pack_into("<II", image, opt + 96 + 5 * 8, 0x23D000, 24)
    for i, (source, target) in enumerate(win._REFS):
        struct.pack_into("<I", image, source - 0x17D000 + 0x17BA00, win.native.PE_BASE + target)
        struct.pack_into("<IIHH", image, 0x211600 + i * 12, source & ~0xFFF, 12,
                         0x3000 | (source & 0xFFF), 0)
    return bytes(image)


def parse_fake(image):
    with patch.object(win, "EXE_SHA", hashlib.sha256(image).hexdigest()):
        return win._pristine_probes(image)


class FakeApi:
    def __init__(self):
        self.base = 0x7310000
        self.birth = win._Identity(37, 98, r"C:\owned\SR.exe", 0x14C, 0x8664)
        self.current = self.birth
        self.module = win._Module(37, self.base, win._IMAGE_SIZE, r"\\?\C:\owned\SR.exe")
        self.active = True
        self.probes = parse_fake(pe_fixture())
        self.memory = {self.base + rva: want for rva, want in self.probes}
        self.memory.update({self.base + rva: (self.base + target).to_bytes(4, "little")
                            for rva, target in win._REFS})
        self.calls = []
        self.snap = self.base + win.native.SNAP - win.native.PE_BASE
        self.wait()

    def wait(self, *, alias=b"a01\0", anchor=1, crc=0x306B85E3, pc=134, live=1, a=0, b=0):
        self.memory.update({self.snap + 0x95C: alias,
                            self.snap + 0xDA4: anchor.to_bytes(4, "little"),
                            self.snap + 0xDA8: crc.to_bytes(4, "little"),
                            self.snap + 0xDAC: pc.to_bytes(4, "little", signed=True),
                            self.snap: bytes([live]), self.snap + 0xDB0: bytes([a]),
                            self.snap + 0xDB1: bytes([b])})

    def read_identity(self, handle):
        if handle != 77:
            raise AssertionError("not the retained read-only handle")
        return self.current

    identity = read_identity

    def alive(self, handle):
        if handle != 77:
            raise AssertionError("not the retained read-only handle")
        return self.active

    def main_module(self, pid):
        if pid != 37:
            raise AssertionError("not the directly launched PID")
        return self.module

    def image_read(self, handle, base, addr, size):
        if (handle != 77 or base != self.base or (addr - base, size) not in win._READS):
            raise AssertionError("non-owned or out-of-scope memory request")
        self.calls.append((addr, size))
        value = self.memory[addr]
        return next(value) if hasattr(value, "__next__") else value

    def target(self):
        return win._OwnedOriginal(self, 77, self.birth, self.probes)


class WindowsStateTests(unittest.TestCase):
    def test_pinned_shape_and_highlow_pointer_metadata_not_assumed(self):
        data = pe_fixture()
        probes = parse_fake(data)
        self.assertEqual(tuple((offset, len(raw)) for offset, raw in probes),
                         ((0, 0x600), *win._CODE))
        with self.assertRaisesRegex(win.StateError, "^native_win_exe_pin_mismatch$"):
            win._pristine_probes(data)
        for offset, val in ((0x218, 0x20B), (0x200 + 22, 0x32E),
                            (0x211600 + 8, 0x2000), (0x211600 + 4, 7)):
            malformed = bytearray(data)
            struct.pack_into("<H", malformed, offset, val)
            with self.subTest(offset=offset), self.assertRaisesRegex(win.StateError, "^native_win_pe_unverified$"):
                parse_fake(malformed)

    def test_rebased_bracket_and_exact_initial_a01_wait(self):
        api = FakeApi()
        guard = Mock(side_effect=lambda pid: pid == api.birth.pid)
        vm = api.target().bind(guard)
        return_private = Mock(return_value=object())
        self.assertIs(vm.bracket_exact_frame(return_private), return_private.return_value)
        return_private.assert_called_once()
        self.assertEqual(guard.call_args.args, (37,))
        self.assertEqual(api.calls[0], (api.base, 0x600))
        self.assertTrue(all(addr >= api.base and size <= 0x600 for addr, size in api.calls))
        self.assertNotIn((0x7FFE0320, 4), api.calls)  # no Wine clock assumptions

        failures = (
            ({"alias": b"b01\0"}, win.native.WaitSample.ALIAS_NOT_OBSERVED),
            ({"anchor": 0}, win.native.WaitSample.IDENTITY_NOT_CONFIRMED),
            ({"crc": 0}, win.native.WaitSample.IDENTITY_NOT_CONFIRMED),
            ({"pc": -1}, win.native.WaitSample.EARLIER_PC),
            ({"pc": 135}, win.native.WaitSample.LATER_PC),
            ({"live": 0}, win.native.WaitSample.WAIT_STATE_MISMATCH),
            ({"a": 1}, win.native.WaitSample.WAIT_STATE_MISMATCH),
            ({"b": 1}, win.native.WaitSample.WAIT_STATE_MISMATCH),
        )
        for altered, expected in failures:
            with self.subTest(altered=altered):
                api.wait(**altered)
                self.assertIs(vm(), expected)
                capture = Mock()
                self.assertIsNone(vm.bracket_exact_frame(capture))
                capture.assert_not_called()

    def test_wrong_role_process_module_or_mapped_image_has_no_positive_vm_read(self):
        invalid_checks = (
            ("native_win_role_unverified", lambda f: None, lambda p: False),
            ("native_win_process_unverified", lambda f: setattr(f, "active", False), lambda p: True),
            ("native_win_process_unverified", lambda f: setattr(
                f, "current", win._Identity(37, 99, f.birth.path, 0x14C, 0x8664)), lambda p: True),
            ("native_win_module_unverified", lambda f: setattr(
                f, "module", win._Module(37, f.base + 1, win._IMAGE_SIZE, f.birth.path)), lambda p: True),
            ("native_win_module_unverified", lambda f: setattr(
                f, "module", win._Module(99, f.base, win._IMAGE_SIZE, f.birth.path)), lambda p: True),
            ("native_win_module_unverified", lambda f: setattr(
                f, "module", win._Module(37, f.base, win._IMAGE_SIZE, r"C:\other\SR.exe")), lambda p: True),
            ("native_win_mapped_image_unverified", lambda f: f.memory.__setitem__(
                f.base, bytes(0x600)), lambda p: True),
        )
        for code, mutation, guard in invalid_checks:
            with self.subTest(code=code):
                api = FakeApi()
                mutation(api)
                with self.assertRaisesRegex(win.StateError, "^" + code + "$"):
                    api.target().bind(guard)
                self.assertFalse({addr - api.base for addr, _ in api.calls} &
                                 {rva for rva, _ in win._WAIT})

    def test_reference_short_unstable_and_expired_reads_fail_closed(self):
        api = FakeApi()
        target = api.target()
        vm = target.bind(lambda _: True)
        first_rva, expected = win._REFS[0]
        api.memory[api.base + first_rva] = (win.native.PE_BASE + expected).to_bytes(4, "little")
        with self.assertRaisesRegex(win.StateError, "^native_win_global_reference_unverified$"):
            vm()
        api.memory[api.base + first_rva] = (api.base + expected).to_bytes(4, "little")
        api.memory[api.snap + 0xDB0] = b""
        with self.assertRaisesRegex(win.StateError, "^native_win_read_unavailable$"):
            vm()
        api.wait()
        api.memory[api.snap + 0xDAC] = iter([b"\x86\0\0\0", b"\x87\0\0\0"])
        with self.assertRaisesRegex(win.StateError, "^native_win_wait_unstable$"):
            vm()
        api.wait()
        api.current = win._Identity(37, 97, api.birth.path, 0x14C, 0x8664)
        with self.assertRaisesRegex(win.StateError, "^native_win_process_unverified$"):
            vm()
        target._retire()
        with self.assertRaisesRegex(win.StateError, "^native_win_process_unverified$"):
            vm()

    def test_capture_not_returned_across_lost_wait_or_lost_role(self):
        api = FakeApi()
        ready = [True]
        vm = api.target().bind(lambda _: ready[0])

        def changed_pc():
            api.wait(pc=135)
            return object()

        self.assertIsNone(vm.bracket_exact_frame(changed_pc))
        api.wait()

        def unrelated():
            ready[0] = False
            return object()

        with self.assertRaisesRegex(win.StateError, "^native_win_role_unverified$"):
            vm.bracket_exact_frame(unrelated)

    def test_backend_consults_image_allocation_and_reads_exactly_the_allowlisted_slice(self):
        api = win._Windows.__new__(win._Windows)
        base = 0x7310000
        addr = base + win._CODE[0][0]
        fields = {"start": addr, "allocation_base": base, "length": 0x1000,
                  "state": 0x1000, "protection": 0x20, "kind": 0x1000000}

        def describe(_handle, _at, record, size):
            region = ct.cast(record, ct.POINTER(win._Memory)).contents
            for key, value in fields.items():
                setattr(region, key, value)
            return size

        def memory(_handle, _at, data, size, received):
            ct.memset(data, 0xAB, size)
            ct.cast(received, ct.POINTER(win._SZ)).contents.value = size
            return 1

        api.VirtualQueryEx = Mock(side_effect=describe)
        api.ReadProcessMemory = Mock(side_effect=memory)
        self.assertEqual(api.image_read(77, base, addr, 12), b"\xab" * 12)
        for attr, bad in (("kind", 0x20000), ("allocation_base", base + 0x10000),
                          ("protection", 0x120), ("state", 0x2000), ("length", 8)):
            saved, fields[attr] = fields[attr], bad
            api.ReadProcessMemory.reset_mock()
            with self.subTest(attr=attr), self.assertRaisesRegex(win.StateError, "^native_win_mapped_image_unverified$"):
                api.image_read(77, base, addr, 12)
            api.ReadProcessMemory.assert_not_called()
            fields[attr] = saved
        api.VirtualQueryEx.reset_mock()
        with self.assertRaisesRegex(win.StateError, "^native_win_read_scope_rejected$"):
            api.image_read(77, base, addr + 1, 12)
        api.VirtualQueryEx.assert_not_called()


if __name__ == "__main__":
    unittest.main()
