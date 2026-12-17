import struct
import unittest

from adapters import entis_yosuga_native as adapter


class _Snapshot:
    base = 0x400000
    esp, edi, script = 0x70000, 0x40000, 0x60000
    frames, frame, values, image = 0x20000, 0x20400, 0x30000, 0x2000000
    saved = 0x30400

    def __init__(self):
        self.args = dict(base=self.base, eip=self.base + adapter.POLL_RVA, esp=self.esp, edi=self.edi,
                         exe_sha256=adapter.EXE_SHA256, csx_sha256=adapter.CSX_SHA256)
        self.mem, self.reads = {}, []
        self.words(self.esp, self.base + 0x48615)
        self.words(self.edi, 0x52A1C8)
        self.words(self.edi + 0x0C, self.script)
        self.words(self.edi + 0x30, self.values, 9)
        self.words(self.edi + 0x60, self.frames, 4)
        self.words(self.edi + 0xBC, 0x8B40)
        self.words(self.script + 0x04, self.image, 0xC6EB1A)
        self.words(self.frames + 12, self.frame)
        self.words(self.frame, 0x52CC54)
        self.words(self.frame + 0x3C, 7)
        self.words(self.values + 24, self.saved)
        self.words(self.saved, 0x529DA0, 4)
        self.words(self.saved + 0x1C, 0x2702F)
        self.mem[self.image + 0x8B22] = bytes.fromhex("0802040000000a00000047006500740043006f006d006d0061006e006400")
        self.mem[self.image + 0x27011] = bytes.fromhex("0805020000000a00000047006500740043006f006d006d0061006e006400")

    def words(self, where, *values):
        self.mem[where] = struct.pack("<" + "I" * len(values), *values)

    def read(self, address, width):
        self.reads.append((address, width))
        return self.mem.get(address, b"")[:width]

    def observe(self):
        return adapter.observe_title(self.read, **self.args)


class YosugaNativeTests(unittest.TestCase):
    def test_both_real_callback_branches_with_the_title_return(self):
        for caller in [0x448615, 0x4485D5]:
            with self.subTest(caller=caller):
                s = _Snapshot()
                s.words(s.esp, caller)
                self.assertEqual(s.observe(), {"event": "scene.ready", "t_us": 0, "fields": {"scene": "title"}})
                self.assertEqual(len(s.reads), 15)
                self.assertLessEqual(max(width for _, width in s.reads), 30)

    def test_same_bytecode_wrapper_and_callback_in_other_menus(self):
        # Real alternate callsites. A stale Title-valued lower stack slot
        # must not override the immediate caller.
        for resume in [0xB08E, 0x14C9D, 0x16EE8, 0x29968, 0x37622]:
            with self.subTest(resume=resume):
                s = _Snapshot()
                s.words(s.saved + 0x1C, resume)
                s.words(s.values + 20, s.saved + 0x40)
                s.words(s.saved + 0x5C, 0x2702F)
                self.assertIsNone(s.observe())
                self.assertNotIn((s.values + 20, 4), s.reads)

    def test_wrong_code_site_or_wrong_native_poll_caller_never_reads_context(self):
        s = _Snapshot()
        s.args["eip"] += 1
        self.assertIsNone(s.observe())
        self.assertEqual(s.reads, [])
        s.args["eip"] -= 1
        s.words(s.esp, 0x448FF0)  # actual third xref, not Window.GetCommand
        self.assertIsNone(s.observe())
        self.assertEqual(s.reads, [(s.esp, 4)])

    def test_direct_native_poll_without_a_script_wrapper(self):
        s = _Snapshot()
        s.words(s.edi + 0xBC, 0x601A)
        self.assertIsNone(s.observe())
        self.assertNotIn((s.edi + 0x60, 8), s.reads)

    def test_invalid_samples_are_unavailable_not_a_scene(self):
        for where, value, reason in [
            (0x40000, 0x52A1CC, "unexpected_context_type"),
            (0x4000C, 0, "missing_script_image"),
            (0x20400, 0x52CC58, "unexpected_script_frame"),
            (0x2043C, 10, "unexpected_frame_boundary"),
            (0x2043C, 0, "unexpected_frame_boundary"),
            (0x30018, 0xFFFFFFFC, "unexpected_return_type"),
        ]:
            with self.subTest(reason=reason):
                s = _Snapshot()
                s.words(where, value)
                with self.assertRaisesRegex(adapter.EvidenceUnavailable, reason):
                    s.observe()
        s = _Snapshot()
        s.words(s.edi + 0x60, s.frames, 0xFFFFFFFF)
        with self.assertRaisesRegex(adapter.EvidenceUnavailable, "unexpected_stack_bounds"):
            s.observe()

    def test_current_module_and_script_are_independent_fingerprints(self):
        for field in ["exe_sha256", "csx_sha256", "base"]:
            s = _Snapshot()
            s.args[field] = "unknown"
            with self.assertRaises(adapter.EvidenceUnavailable):
                s.observe()
            self.assertEqual(s.reads, [])

    def test_wrong_actual_image_bytes_are_unavailable(self):
        for rel, reason in [(0x8B22, "unexpected_native_call"), (0x27011, "unexpected_title_call")]:
            s = _Snapshot()
            s.mem[s.image + rel] = bytes(30)
            with self.assertRaisesRegex(adapter.EvidenceUnavailable, reason):
                s.observe()

    def test_short_or_failed_local_read_returns_typed_refusal(self):
        s = _Snapshot()
        del s.mem[s.frame + 0x3C]
        with self.assertRaisesRegex(adapter.EvidenceUnavailable, "short_read"):
            s.observe()
        def fail(*_):
            raise OSError("private path")
        with self.assertRaisesRegex(adapter.EvidenceUnavailable, "^read_failed$"):
            adapter.observe_title(fail, **s.args)


class NewGameTests(unittest.TestCase):
    def sample(self, continuation=0x251EB):
        s = _Snapshot()
        s.words(s.edi + 0xBC, 0x8F83)
        s.words(s.values + 32, s.saved)
        s.words(s.saved + 0x1C, continuation)
        s.mem[s.image + 0x251C9] = bytes.fromhex(
            "0805010000000c0000005300630065006e006100720069006f004c006f006f007000")
        s.mem[s.image + 0x251B4] = bytes.fromhex("02000607000000300030005f005a00300030003000")
        args = {"base": s.base, "eip": s.base + 0x1AA50, "eax": 0x8F83, "ebp": s.edi,
                "exe_sha256": adapter.EXE_SHA256, "csx_sha256": adapter.CSX_SHA256, "t_us": 123}
        return s, args

    def test_new_game_emits_after_the_resolved_transfer(self):
        s, args = self.sample()
        self.assertEqual(adapter.observe_new_game(s.read, **args),
                         {"event": "scene.entered", "t_us": 123, "fields": {"scene": "00_Z000"}})
        self.assertEqual(len(s.reads), 10)
        self.assertLessEqual(max(n for _, n in s.reads), 34)

    def test_every_other_starting_scenario_loop_branch_is_not_new_game(self):
        for caller in (0x2525F, 0x25342, 0x25458, 0x254B6, 0x25514):
            with self.subTest(caller=caller):
                s, args = self.sample(caller)
                # The stale correct value beneath the top of stack must not win.
                s.words(s.values + 28, s.saved + 0x40)
                s.words(s.saved + 0x5C, 0x251EB)
                self.assertIsNone(adapter.observe_new_game(s.read, **args))
                self.assertNotIn((s.values + 28, 4), s.reads)

    def test_wrong_target_and_site_never_read(self):
        for field in ("eip", "eax"):
            s, args = self.sample()
            args[field] += 1
            self.assertIsNone(adapter.observe_new_game(s.read, **args))
            self.assertEqual(s.reads, [])

    def test_unsupported_layout_is_not_a_different_story(self):
        for address in (0x251C9, 0x251B4):
            s, args = self.sample()
            s.mem[s.image + address] = b"\x00" * len(s.mem[s.image + address])
            with self.assertRaisesRegex(adapter.EvidenceUnavailable, "unexpected_new_game_call"):
                adapter.observe_new_game(s.read, **args)
        s, args = self.sample()
        s.words(s.edi + 0xBC, 0x251EB)
        with self.assertRaisesRegex(adapter.EvidenceUnavailable, "uncommitted_script_transfer"):
            adapter.observe_new_game(s.read, **args)


if __name__ == "__main__":
    unittest.main()
