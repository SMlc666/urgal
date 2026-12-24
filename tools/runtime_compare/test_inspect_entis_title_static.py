"""Generated Windows x86 static locator controls; nothing is executed."""
import contextlib
import hashlib
import io
import json
import os
from pathlib import Path
import struct
import subprocess
import sys
import tempfile
from time import monotonic
from types import SimpleNamespace
import unittest
from unittest.mock import MagicMock, patch
import zipfile

import inspect_entis_title_static as locator
from inspect_entis_title_static import (
    BASE, POLL, POLL_HEAD, RETURNS, Refused, decode_rows, decoder, inspect, main, owned_bytes,
)
import stage_entis_original as staging

TABI = {b"BeginPaint": 0x62200, b"EndPaint": 0x62204, b"GetCurrentThreadId": 0x62220,
        b"WaitForSingleObject": 0x62224, b"ReleaseMutex": 0x62228, b"SetEvent": 0x6222C}
TEXT_RVA, TEXT_RAW = 0x48000, 0x400
DATA_RVA, DATA_RAW = 0x62000, 0x18400

def fixture(*, windows=(0x51000,), queue_mutation=None, view=True, repeated=True,
            begin=True, end=True, split_timer=False, change_ecx=False, source_import_mutation=False,
            code_label=b".text", zero_fill=False, timer=True, paint_reversed=False, paint_gap=b"",
            user32_names=(), foreign_names=()):
    image = bytearray(DATA_RAW + 0x1000)
    image[:2] = b"MZ"
    struct.pack_into("<I", image, 0x3C, 0x80)
    struct.pack_into("<4sHHIIIHH", image, 0x80, b"PE\0\0", 0x14C, 2 + zero_fill, 0, 0, 0, 0xe0, 0x102)
    op = 0x98
    struct.pack_into("<H", image, op, 0x10B)
    struct.pack_into("<IIIIII", image, op + 4, DATA_RAW - TEXT_RAW, 0x1000, 0, 0x51000, TEXT_RVA, DATA_RVA)
    struct.pack_into("<III", image, op + 28, BASE, 0x1000, 0x200)
    struct.pack_into("<HHHHHH", image, op + 40, 6, 0, 0, 0, 6, 0)
    struct.pack_into("<II", image, op + 56, 0x64000, 0x400)
    struct.pack_into("<HH", image, op + 68, 3, 0)
    struct.pack_into("<IIIII", image, op + 72, 0x100000, 0x1000, 0x100000, 0x1000, 0)
    struct.pack_into("<I", image, op + 92, 16)
    struct.pack_into("<II", image, op + 104, DATA_RVA, 60)
    struct.pack_into("<8sIIIIIIHHI", image, 0x178, code_label, 0x18000, TEXT_RVA,
                     0x18000, TEXT_RAW, 0, 0, 0, 0, 0x60000020)
    struct.pack_into("<8sIIIIIIHHI", image, 0x1A0, b".rdata", 0x1000, DATA_RVA,
                     0x1000, DATA_RAW, 0, 0, 0, 0, 0x40000040)
    if zero_fill:
        struct.pack_into("<8sIIIIIIHHI", image, 0x1C8, b".bss", 0x100, 0x63000,
                         0, 0, 0, 0, 0, 0, 0xC0000080)
    image[TEXT_RAW:DATA_RAW] = b"\x90" * (DATA_RAW - TEXT_RAW)

    def put(rva, bytes_):
        raw = DATA_RAW + rva - DATA_RVA if rva >= DATA_RVA else TEXT_RAW + rva - TEXT_RVA
        image[raw:raw + len(bytes_)] = bytes_

    assert len(user32_names) <= 5  # one terminating slot before the next import table
    dll_sets = [(b"user32.dll", 0x62060, 0x62100, 0x62200, (b"BeginPaint", b"EndPaint") + user32_names),
                (b"kernel32.dll", 0x62080, 0x62120, 0x62220,
                 (b"GetCurrentThreadId", b"WaitForSingleObject", b"ReleaseMutex", b"SetEvent") + foreign_names)]
    for i, (dll, nrva, lookup, iat, names) in enumerate(dll_sets):
        put(DATA_RVA + 20 * i, struct.pack("<IIIII", lookup, 0, 0, nrva, iat))
        put(nrva, dll + b"\0")
        for j, name in enumerate(names):
            name_rva = 0x62300 + i * 0x100 + 0x28 * j
            if i == 0 and j >= 2:
                name_rva += 0x200  # Keep additional names outside kernel32's fixture names.
            if source_import_mutation and name == b"BeginPaint":
                name_rva = 0x70000
            else:
                put(name_rva, b"\0\0" + name + b"\0")
            put(lookup + 4 * j, struct.pack("<I", name_rva))
            put(iat + 4 * j, struct.pack("<I", name_rva))

    def call(pc, target):
        return b"\xe8" + struct.pack("<i", target - pc - 5)
    def external(name):
        return b"\xff\x15" + struct.pack("<I", BASE + TABI[name])

    put(POLL, POLL_HEAD)
    for i, ret in enumerate(RETURNS):
        offset = 0x10 if i != 1 or not change_ecx else 0x14
        put(ret - 9, bytes((0x8B,0x4B,offset,0x51)) +
            call(ret - 5, POLL + (1 if queue_mutation == i else 0)))
    # Deliberately small callback and lock wrapper that exercises the locator,
    # not a reproduction of the actual compiled original function.
    put(0x50200, external(b"WaitForSingleObject") + b"\xc3")
    put(0x50220, external(b"ReleaseMutex") + b"\xc3")
    put(0x50240, external(b"EndPaint") + b"\xc3")
    for start in windows:
        raw = bytearray(external(b"GetCurrentThreadId"))
        raw += b"\x83\xff\x0f\x74\x01\x90"
        raw += ((b"\x81\xfe" if split_timer else b"\x81\xff") + b"\x13\x01\x00\x00\x75\x01\x90"
                if timer else b"\x90" * 9)
        raw += call(start + len(raw), 0x50200)
        raw += bytes.fromhex("8b592485db750289cb") if view else b"\x90" * 9
        raw += b"\x83\xff\x0f\x75\x01\x90" if repeated else b"\x90" * 6
        for name in ("end", "begin") if paint_reversed else ("begin", "end"):
            if name == "begin":
                raw += external(b"BeginPaint") if begin else b"\x90" * 6
                raw += paint_gap
            else:
                raw += call(start + len(raw), 0x50240) if end else b"\x90" * 5
        raw += call(start + len(raw), 0x50220) + b"\xc3"
        put(start, raw)
    return bytes(image)


def source_guard_fixture(*windows):
    """Local source-pattern controls; no window, SDK layout or game is executed."""
    image = bytearray(fixture(windows=()))

    def external(name):
        return b"\xff\x15" + struct.pack("<I", BASE + TABI[name])

    for start, variant in windows:
        raw = bytearray(external(b"GetCurrentThreadId"))
        # One look-alike wait is only on an earlier conditional path.
        raw += bytes.fromhex("81fe13010000750b")
        raw += external(b"SetEvent")
        raw += b"\xe8" + struct.pack("<i", 0x50200 - start - len(raw) - 5)
        raw += bytes.fromhex("8b592485db750289cb")   # attached-view-looking selection
        raw += {
            "cmp": bytes.fromhex("83ff0f"),       # cmp edi, 0xf
            "sub": bytes.fromhex("83eb0f"),       # sub ebx, 0xf
            "stack": bytes.fromhex("837c24080f"), # cmp dword ptr [esp+8], 0xf
            "wrong": bytes.fromhex("83ff10"),     # not WM_PAINT
        }[variant.get("operation", "cmp")]
        near = variant.get("near", False)
        field = len(raw) + (2 if near else 1)
        raw += bytes.fromhex("0f8500000000" if near else
                             "7400" if variant.get("inverted", False) else "7500")
        after_guard = len(raw)
        raw += external(b"BeginPaint")
        if variant.get("bypass_end"):
            raw += bytes.fromhex("85c07406") # a possible branch goes straight to SetEvent
        if variant.get("join_end"):
            raw += bytes.fromhex("85c0740190") # both paint branches reach EndPaint
        raw += external(b"EndPaint")
        signal = len(raw)
        if variant.get("signal", True):
            raw += external(b"SetEvent")
        if variant.get("double_signal"):
            raw += external(b"SetEvent")
        raw += b"\xe8" + struct.pack("<i", 0x50220 - start - len(raw) - 5)
        raw += b"\xc3"
        bypass = signal if variant.get("wrong_target") else len(raw)
        struct.pack_into("<i" if near else "<b", raw, field, bypass - after_guard)
        raw += bytes.fromhex("31c0c3")  # target at a decoded boundary after the paint body
        begins = TEXT_RAW + start - TEXT_RVA
        image[begins:begins + len(raw)] = raw
    return bytes(image)

def _report_generated_decoder_failure(decode, launch=subprocess.run):
    """Only expose fixed categories from the generated Windows decoder invocation."""
    def observed(start, stop):
        stdout, create_ms, created_at = "unobserved", "unobserved", None
        popen = subprocess.Popen

        def elapsed_ms(start, finish):
            return min(60_000, max(0, round((finish - start) * 1000)))

        def timed_popen(*args, **kwargs):
            nonlocal create_ms, created_at
            started = monotonic()
            try:
                process = popen(*args, **kwargs)
            finally:
                create_ms = elapsed_ms(started, monotonic())
            created_at = monotonic()
            return process

        def invoke(*args, **kwargs):
            nonlocal stdout
            # Observe only the generated decoder's process creation. The
            # same subprocess.run still owns communication, timeout and reap.
            with patch.object(subprocess, "Popen", timed_popen):
                proc = launch(*args, **kwargs)
            count = len(proc.stdout)  # The production invocation captures bytes.
            stdout = "empty" if count == 0 else "oversize" if count > 0x20000 else "bounded"
            return proc

        # Wrap this module's transport only; the actual argv, timeout, result,
        # validation and failure from the production decoder are unchanged.
        provider = SimpleNamespace(run=invoke, PIPE=subprocess.PIPE, DEVNULL=subprocess.DEVNULL,
                                   SubprocessError=subprocess.SubprocessError)
        started = monotonic()
        try:
            with patch.object(locator, "subprocess", provider):
                return decode(start, stop)
        except Refused as error:
            if error.args == ("disassembly_unverified",):
                # "raise ... from None" suppresses display, not __context__.
                cause, code = error.__context__, None
                if isinstance(cause, subprocess.TimeoutExpired):
                    result = "timeout"
                elif isinstance(cause, subprocess.CalledProcessError):
                    result, code = "nonzero_exit", cause.returncode
                elif isinstance(cause, OSError):
                    result, code = "os_error", getattr(cause, "winerror", None) or cause.errno
                else:
                    result = "stdout_rejected"
                code = code if type(code) is int and -(1 << 31) <= code < (1 << 32) else "none"
                stage = "queue" if (start, stop) == (locator.CALLBACK, RETURNS[-1]) else "paint"
                finished = monotonic()
                elapsed = elapsed_ms(started, finished)
                post_create_ms = elapsed_ms(created_at, finished) if created_at is not None else "unobserved"
                print(f"ENTIS_GENERATED_LLVM_REFUSED stage={stage} result={result} "
                      f"stdout={stdout} code={code} elapsed_ms={elapsed} "
                      f"create_ms={create_ms} post_create_ms={post_create_ms}", file=sys.stderr)
            raise
    return observed


@contextlib.contextmanager
def generated_disassembly(data):
    if os.name == "nt":
        # The normal Windows PR contract proves the production decoder's
        # file-mode invocation against its bundled LLVM, on generated data.
        with tempfile.TemporaryDirectory() as temp:
            path = Path(temp) / "generated.exe"
            path.write_bytes(data)
            # Same Win32 read/deny-write-and-delete sharing as the workflow.
            import ctypes as ct
            from ctypes import wintypes as win
            kernel = ct.WinDLL("kernel32", use_last_error=True)
            open_file = kernel.CreateFileW
            open_file.argtypes = (win.LPCWSTR, win.DWORD, win.DWORD, win.LPVOID,
                                  win.DWORD, win.DWORD, win.HANDLE)
            open_file.restype = win.HANDLE
            close_file = kernel.CloseHandle
            close_file.argtypes = (win.HANDLE,)
            close_file.restype = win.BOOL
            handle = open_file(str(path), 0x80000000, 1, None, 3, 0, None)
            if handle in (None, ct.c_void_p(-1).value):
                raise ct.WinError(ct.get_last_error())
            try:
                yield _report_generated_decoder_failure(decoder(path))
            finally:
                close_file(handle)
        return
    if not hasattr(os, "memfd_create") or not Path("/usr/bin/objdump").is_file():
        raise unittest.SkipTest("needs the GNU objdump generated PE fallback")
    fd = os.memfd_create("generated-urgal-offline-pe")
    try:
        assert os.write(fd, data) == len(data)
        def decode(start, stop):
            cmd = ["/usr/bin/objdump", "-d", "-M", "intel", "--no-show-raw-insn",
                   "--start-address=" + hex(BASE + start), "--stop-address=" + hex(BASE + stop),
                   "/proc/self/fd/" + str(fd)]
            proc = subprocess.run(cmd, pass_fds=(fd,), check=True, capture_output=True, timeout=3)
            return decode_rows(proc.stdout.decode(), start, stop)
        yield decode
    finally:
        os.close(fd)

class StaticLocatorTests(unittest.TestCase):
    def run_fixture(self, **kwargs):
        data = fixture(**kwargs)
        with generated_disassembly(data) as decode:
            return inspect(data, decode)

    def test_generated_decoder_failure_diagnostics_keep_the_refusal(self):
        args = ["opaque-generated-path-never-print"]
        cases = (
            (subprocess.TimeoutExpired(args, 3, b"opaque"), "timeout", "unobserved", "none"),
            (subprocess.CalledProcessError(23, args, b"opaque"), "nonzero_exit", "unobserved", "23"),
            (OSError(13, "opaque"), "os_error", "unobserved", "13"),
            (b"", "stdout_rejected", "empty", "none"),
            (b"x" * 0x20001, "stdout_rejected", "oversize", "none"),
            (b"opaque-not-a-decoder-row", "stdout_rejected", "bounded", "none"),
        )
        tool = MagicMock()
        for response, result, stdout, code in cases:
            with self.subTest(result=result, stdout=stdout), \
                    patch.object(locator, "os", SimpleNamespace(name="nt")), \
                    patch.object(locator, "Path", return_value=tool), \
                    contextlib.redirect_stderr(io.StringIO()) as captured:
                tool.is_file.return_value = True
                launch = MagicMock(side_effect=response) if isinstance(response, BaseException) else \
                    MagicMock(return_value=subprocess.CompletedProcess(args, 0, response))
                decode = _report_generated_decoder_failure(decoder("generated.exe"), launch)
                got = inspect(fixture(timer=False), decode)
                self.assertEqual((got["reason"], got["queue"]), ("disassembly_unverified", "both_calls_verified"))
                self.assertNotIn("queue_ecx", got)
                self.assertNotIn("paint", got)
                launch.assert_called_once()
                self.assertRegex(captured.getvalue(), r"\AENTIS_GENERATED_LLVM_REFUSED stage=queue "
                                 rf"result={result} stdout={stdout} code={code} elapsed_ms=[0-9]+ "
                                 r"create_ms=unobserved post_create_ms=unobserved\n\Z")

    def test_generated_decoder_failure_reports_real_process_creation_separately(self):
        # A tiny generated process exercises the actual subprocess.run
        # transport, not the original executable or production disassembler.
        def launch(_argv, **kwargs):
            return subprocess.run([sys.executable, "-B", "-c", "raise SystemExit(23)"], **kwargs)

        tool = MagicMock()
        tool.is_file.return_value = True
        with patch.object(locator, "os", SimpleNamespace(name="nt")), \
                patch.object(locator, "Path", return_value=tool), \
                contextlib.redirect_stderr(io.StringIO()) as captured:
            got = inspect(fixture(timer=False), _report_generated_decoder_failure(decoder("generated.exe"), launch))
        self.assertEqual((got["reason"], got["queue"]), ("disassembly_unverified", "both_calls_verified"))
        self.assertNotIn("queue_ecx", got)
        self.assertNotIn("paint", got)
        self.assertRegex(captured.getvalue(), r"\AENTIS_GENERATED_LLVM_REFUSED stage=queue "
                         r"result=nonzero_exit stdout=unobserved code=23 elapsed_ms=[0-9]+ "
                         r"create_ms=[0-9]+ post_create_ms=[0-9]+\n\Z")

    def test_unique_paint_view_shape_still_manual_only(self):
        got = self.run_fixture()
        self.assertEqual(got["status"], "manual_review", got)
        self.assertEqual(got["reason"], "exact_owner_and_lock_unverified")
        self.assertEqual(got["queue"], "both_calls_verified")
        self.assertEqual(got["queue_ecx"], "same_syntactic_member_operand")
        self.assertEqual(got["paint"]["thread_call_rva"], 0x51000)
        self.assertIn("view_fallback_load_rva", got["paint"])
        self.assertIn("wait_wrapper_call_rva", got["paint"])
        self.assertIn("release_wrapper_call_rva", got["paint"])
        self.assertNotIn("offset", json.dumps(got))

    def test_two_ordinary_paint_candidates_fail_closed(self):
        got = self.run_fixture(windows=(0x51000, 0x52000))
        self.assertEqual(got["reason"], "paint_path_ambiguous", got)
        self.assertNotIn("paint", got)

    def test_both_real_queue_targets_required(self):
        for target in (0, 1):
            with self.subTest(target=target):
                got = self.run_fixture(queue_mutation=target)
                self.assertEqual(got, {"reason": "queue_anchor_unverified", "status": "unavailable"})

    def test_missing_or_reversed_calls_and_distinct_bodies_do_not_form_a_pair(self):
        controls = ({"begin": False}, {"end": False}, {"paint_reversed": True},
                    {"paint_gap": b"\xc3"}, {"paint_gap": b"\xeb\x06"}, {"paint_gap": b"\xcc"})
        for control in controls:
            with self.subTest(control=control):
                got = self.run_fixture(timer=False, **control)
                self.assertEqual(got["reason"], "paint_pair_not_observed", got)
                self.assertEqual(got["queue"], "both_calls_verified")
                self.assertNotIn("paint", got)

    def test_decoded_pair_without_stencil_is_only_a_negative_diagnostic(self):
        for variant in ({"timer": False}, {"split_timer": True}, {"repeated": False}):
            with self.subTest(variant=variant):
                got = self.run_fixture(**variant)
                self.assertEqual(got["status"], "unavailable")
                self.assertEqual(got["reason"], "paint_pair_without_dispatch_stencil", got)
                self.assertEqual(got["queue"], "both_calls_verified")
                self.assertNotIn("paint", got)

    def test_source_ordered_guard_is_manual_locator_across_opcode_and_operand_changes(self):
        for variant in ({}, {"operation": "sub", "near": True}, {"operation": "stack", "join_end": True}):
            with self.subTest(variant=variant):
                data = source_guard_fixture((0x51000, variant))
                with generated_disassembly(data) as decode:
                    got = inspect(data, decode)
                self.assertEqual(got["status"], "manual_review", got)
                self.assertEqual(got["reason"], "exact_owner_and_lock_unverified")
                self.assertEqual(got["queue"], "both_calls_verified")
                self.assertEqual(got["paint"]["thread_call_rva"], 0x51000)
                self.assertIn("view_fallback_load_rva", got["paint"])
                self.assertNotIn("wait_wrapper_call_rva", got["paint"])
                self.assertNotIn("release_wrapper_call_rva", got["paint"])
                self.assertNotIn("signal", json.dumps(got))

    def test_source_ordered_guard_does_not_join_foreign_skip_or_unclosed_paint_flow(self):
        for variant in ({"operation": "wrong"}, {"signal": False}, {"double_signal": True},
                        {"inverted": True}, {"wrong_target": True}, {"bypass_end": True}):
            with self.subTest(variant=variant):
                data = source_guard_fixture((0x51000, variant))
                with generated_disassembly(data) as decode:
                    got = inspect(data, decode)
                self.assertEqual(got["status"], "unavailable")
                self.assertEqual(got["reason"], "paint_pair_without_dispatch_stencil", got)
                self.assertNotIn("paint", got)

    def test_source_ordered_guard_requires_a_unique_qualified_body(self):
        second = (0x52000, {"operation": "sub", "near": True})
        for primary in ({}, {"signal": False}):
            with self.subTest(primary=primary):
                data = source_guard_fixture((0x51000, primary), second)
                with generated_disassembly(data) as decode:
                    got = inspect(data, decode)
                if not primary:
                    self.assertEqual(got["reason"], "paint_path_ambiguous", got)
                    self.assertNotIn("paint", got)
                else:
                    self.assertEqual(got["status"], "manual_review", got)
                    self.assertEqual(got["paint"]["thread_call_rva"], second[0])

    def test_independent_check_reuses_decoding_and_does_not_run_after_a_candidate(self):
        data = fixture(split_timer=True)
        with generated_disassembly(data) as decode:
            read = MagicMock(side_effect=decode)
            self.assertEqual(inspect(data, read)["reason"], "paint_pair_without_dispatch_stencil")
            self.assertEqual(sum(call.args[0] == 0x51000 for call in read.call_args_list), 1)

        data = bytearray(fixture(windows=(0x51000, 0x52000)))
        # Leave a second seed but remove its original literal prefilter match.
        struct.pack_into("<I", data, TEXT_RAW + 0x52000 - TEXT_RVA + 14, 0x114)
        data = bytes(data)
        with generated_disassembly(data) as decode:
            read = MagicMock(side_effect=decode)
            self.assertEqual(inspect(data, read)["status"], "manual_review")
            self.assertFalse(any(call.args[0] == 0x52000 for call in read.call_args_list))

    def test_decoder_failure_during_independent_pair_check_stays_distinct(self):
        data = fixture(timer=False)
        with generated_disassembly(data) as decode:
            for reason in ("disassembly_unverified", "disassembly_budget"):
                def failed(start, stop):
                    if start == 0x51000:
                        raise Refused(reason)
                    return decode(start, stop)

                got = inspect(data, failed)
                self.assertEqual(got["reason"], reason, got)
                self.assertEqual(got["queue"], "both_calls_verified")
                self.assertNotIn("paint", got)

    def test_fallback_and_receiver_no_overclaims(self):
        got = self.run_fixture(view=False, change_ecx=True)
        self.assertEqual(got["status"], "manual_review", got)
        self.assertNotIn("view_fallback_load_rva", got["paint"])
        self.assertEqual(got["queue_ecx"], "different_syntactic_member_operands")

    def test_no_thread_anchor_still_preserves_verified_queue(self):
        got = self.run_fixture(windows=())
        self.assertEqual(got["queue"], "both_calls_verified")
        self.assertEqual(got["reason"], "paint_thread_anchor_unverified")

    def test_corrupt_import_is_unverified_not_missing(self):
        def must_not_disassemble(*_):
            self.fail("invalid imports must be refused before opening the decoder")

        got = inspect(fixture(source_import_mutation=True), must_not_disassemble)
        self.assertEqual(got, {"status": "unavailable", "queue": "both_calls_verified",
                               "reason": "imports_unverified"})

    def test_set_event_import_keeps_exact_iat_slot_check_and_is_optional_for_legacy(self):
        data = bytearray(fixture())
        # The first three kernel32 entries still fit in the file-backed
        # section, but the new fourth named slot is entirely beyond it.
        struct.pack_into("<I", data, DATA_RAW + 20 + 16, 0x62FF4)
        no_decode = MagicMock(side_effect=AssertionError("imports must precede decoding"))
        self.assertEqual(inspect(bytes(data), no_decode),
                         {"status": "unavailable", "queue": "both_calls_verified",
                          "reason": "imports_unverified"})
        no_decode.assert_not_called()

        data = fixture()
        self.assertEqual(data.count(b"SetEvent\0"), 1)
        data = data.replace(b"SetEvent\0", b"SetOther\0")
        with generated_disassembly(data) as decode:
            self.assertEqual(inspect(data, decode), self.run_fixture())

    def test_user32_named_queue_receipt_never_anchors_a_dispatch_site(self):
        baseline = self.run_fixture()
        cases = (
            ((b"DispatchMessageW", b"GetMessageW", b"PeekMessageW"), (), ("unicode", "unicode", "unicode")),
            ((b"DispatchMessageA", b"GetMessageA", b"PeekMessageA"), (), ("ansi", "ansi", "ansi")),
            ((b"DispatchMessageA", b"DispatchMessageW", b"GetMessageA", b"GetMessageW", b"PeekMessageW"),
             (), ("both", "both", "unicode")),
            ((b"DispatchMessageW",), (), ("unicode", "none", "none")),
            ((b"DispatchMessageA", b"GetMessageW", b"PeekMessageW"), (), ("ansi", "unicode", "unicode")),
            ((b"DispatchMessageWExtra", b"DispatchMessage", b"PeekMessage"),
             (b"DispatchMessageW", b"GetMessageW", b"PeekMessageW"), ("none", "none", "none")),
        )
        for user32, foreign, expected in cases:
            with self.subTest(user32=user32, foreign=foreign):
                got = self.run_fixture(user32_names=user32, foreign_names=foreign)
                self.assertEqual(tuple(got[field] for field in ("user32_dispatch", "user32_get", "user32_peek")),
                                 expected)
                self.assertEqual(got["queue_dispatch_site"], "not_anchored")
                for field in ("status", "reason", "queue", "queue_ecx", "paint"):
                    self.assertEqual(got[field], baseline[field])

    def test_paint_refusal_does_not_erase_a_named_import_receipt(self):
        got = self.run_fixture(windows=(), user32_names=(b"DispatchMessageW", b"PeekMessageW"))
        self.assertEqual(got["status"], "unavailable")
        self.assertEqual(got["reason"], "paint_thread_anchor_unverified")
        self.assertEqual(got["user32_dispatch"], "unicode")
        self.assertEqual(got["user32_peek"], "unicode")
        self.assertEqual(got["queue_dispatch_site"], "not_anchored")

    def test_duplicate_dispatch_import_only_refuses_the_new_receipt(self):
        got = self.run_fixture(user32_names=(b"DispatchMessageW", b"DispatchMessageW"))
        for field in ("user32_dispatch", "user32_get", "user32_peek"):
            self.assertEqual(got[field], "unverified")
        self.assertEqual(got["queue_dispatch_site"], "not_anchored")
        self.assertEqual(got["status"], "manual_review")
        self.assertEqual(got["reason"], "exact_owner_and_lock_unverified")

    def test_malformed_file_and_missing_decoder_report_sanitized(self):
        self.assertEqual(inspect(bytes(0x100), None)["reason"], "pe_dos_header_unverified")
        def stop(*_):
            raise Refused("bundled_disassembler_unavailable")
        got = inspect(fixture(), stop)
        self.assertEqual(got["reason"], "bundled_disassembler_unavailable")
        self.assertEqual(got["queue"], "both_calls_verified")

    def test_generated_image_is_not_admitted_by_production_hash(self):
        path = MagicMock()
        path.name = "yosuga.exe"
        path.resolve.return_value = path
        path.is_file.return_value = True
        path.open.return_value = io.BytesIO(fixture())
        with self.assertRaisesRegex(Refused, "^unsupported_original_build$"):
            owned_bytes(path)

    def test_renamed_executable_section_and_normal_zero_fill_are_valid(self):
        result = self.run_fixture(code_label=b".wndcode", zero_fill=True)
        self.assertEqual(result, self.run_fixture())
        self.assertEqual(result["status"], "manual_review")
        self.assertNotIn(".wndcode", json.dumps(result))
        broken = self.run_fixture(code_label=b".wndcode", queue_mutation=1)
        self.assertEqual(broken["reason"], "queue_anchor_unverified")

    def test_file_only_padding_does_not_extend_the_loaded_image_or_overlap_bss(self):
        expected = self.run_fixture()
        self.assertEqual(expected["status"], "manual_review", expected)
        for zero_fill in (False, True):
            with self.subTest(zero_fill=zero_fill):
                data = bytearray(fixture(zero_fill=zero_fill))
                # Keep the declared loaded range [0x62000, 0x63000).
                # Add one entirely file-only block to this section's raw data.
                data.extend(bytes(0x200))
                struct.pack_into("<I", data, 0x1A0 + 16, 0x1200)
                if not zero_fill:
                    # Using max(virtual, raw) used to reach beyond SizeOfImage.
                    struct.pack_into("<I", data, 0x98 + 56, 0x63000)
                # With BSS, the old max also overlapped the adjacent zero-fill
                # section even though the declared loaded intervals touch only.
                image = bytes(data)
                with generated_disassembly(image) as decode:
                    self.assertEqual(inspect(image, decode), expected)

    def test_checks_keep_raw_padding_and_loaded_bss_in_their_own_overlap_sets(self):
        call = MagicMock(side_effect=AssertionError("layout must precede decoding"))
        data = bytearray(fixture())
        # The code section's raw padding collides with the next file range.
        struct.pack_into("<I", data, 0x178 + 16, 0x18200)
        self.assertEqual(inspect(bytes(data), call)["reason"], "pe_section_raw_overlap")
        data = bytearray(fixture(zero_fill=True))
        # Even with no file bytes, moving BSS inside the preceding loaded
        # section must still refuse the image before opening the decoder.
        struct.pack_into("<I", data, 0x1C8 + 12, 0x62F00)
        self.assertEqual(inspect(bytes(data), call)["reason"], "pe_section_virtual_overlap")
        call.assert_not_called()

    def test_first_pe_guard_names_do_not_relax_ranges_or_flags(self):
        cases = (
            (0x3C, 0x1001, "pe_coff_offset_unverified"),
            (0x98 + 28, BASE + 0x10000, "pe_optional_header_unverified"),
            (0x98 + 56, 0x1100000, "pe_image_extent_over_budget"),
            (0x1A0 + 12, 0x100, "pe_section_start_in_headers"),
            (0x1A0 + 12, 0x64000, "pe_section_start_outside_image"),
            (0x1A0 + 8, 0, "pe_section_loaded_extent_missing"),
            (0x1A0 + 8, 0x3000, "pe_section_loaded_extent_exceeds_image"),
            (0x1A0 + 20, 1, "pe_section_raw_extent_unverified"),
            (0x1A0 + 12, TEXT_RVA + 0x1000, "pe_section_virtual_overlap"),
            (0x1A0 + 20, TEXT_RAW, "pe_section_raw_overlap"),
            # The poll's bytes remain on disk here, but are outside
            # the declared virtual code extent, so cannot anchor it.
            (0x178 + 8, 0x5000, "pe_queue_code_mapping_unverified"),
            (0x178 + 36, 0x40000020, "pe_queue_code_mapping_unverified"),
            (0x178 + 36, 0x60000000, "pe_decoder_code_flag_unverified"),
        )
        for offset, value, reason in cases:
            with self.subTest(reason=reason, offset=offset):
                data = bytearray(fixture())
                struct.pack_into("<I", data, offset, value)
                decode = MagicMock(side_effect=AssertionError("shape check must precede decoder"))
                self.assertEqual(inspect(bytes(data), decode), {"status": "unavailable", "reason": reason})
                decode.assert_not_called()
        data = bytearray(fixture())
        struct.pack_into("<IIIII", data, 0x1A0 + 8, 0, 0, 0, 0, 0)
        self.assertEqual(inspect(bytes(data), None)["reason"], "pe_section_empty_extent")

    def test_decode_rejects_wrong_start_or_rogue_address(self):
        a, b = 0x51000, 0x51009
        self.assertEqual(decode_rows("00451000: cmp edi, 0xf\n00451003:\tcmp edi, 275\n", a, b),
                         [(a, "cmp", "edi,0xf"), (a + 3, "cmp", "edi,275")])
        self.assertEqual(decode_rows("00451000: <unknown>\n00451003: (bad)\n", a, b),
                         [(a, "<unknown>", ""), (a + 3, "(bad)", "")])
        for bad in ("00451001: cmp edi, 0xf", "00451000: nop\n00451010: jmp invalid string"):
            with self.assertRaisesRegex(Refused, "^disassembly_unverified$"):
                decode_rows(bad, a, b)

    def test_cli_handles_missing_stage_without_raw_path_or_output(self):
        with contextlib.redirect_stdout(io.StringIO()) as stdout:
            self.assertEqual(main(["/no/approved/path"]), 2)
        got = json.loads(stdout.getvalue())
        self.assertEqual(got, {"status": "unavailable", "reason": "source_or_decoder_unverified"})
        self.assertNotIn("/no/approved/path", stdout.getvalue())

class StaticStageTests(unittest.TestCase):
    def test_only_exact_exe_is_staged_and_old_routes_keep_their_members(self):
        image = io.BytesIO()
        members = staging.MEMBERS + ("system/input.xml",)
        with zipfile.ZipFile(image, "w") as z:
            for name in members + tuple(f"extra_{i}" for i in range(45 - len(members))):
                z.writestr(f"fixture/{name}", name.encode())
        image = image.getvalue()
        digest = hashlib.sha256(image).hexdigest()
        for mode, expected in (({}, staging.MEMBERS),
                               ({"include_input_filter": True}, members),
                               ({"native_static_only": True}, ("yosuga.exe",))):
            with self.subTest(mode=mode):
                archive, output, written = MagicMock(), MagicMock(), {}
                archive.is_symlink.return_value = False
                archive.stat.return_value.st_size = len(image)
                archive.open.return_value = io.BytesIO(image)

                def dest(*parts):
                    dest_path, content = MagicMock(), io.BytesIO()
                    name = "/".join(parts)
                    dest_path.open.return_value.__enter__.return_value = content
                    dest_path.stat.return_value.st_size = len(name)
                    written[name] = content
                    return dest_path

                output.joinpath.side_effect = dest
                with patch.multiple(staging, ZIP_SIZE=len(image), ZIP_SHA256=digest):
                    staging.stage(archive, output, **mode)
                self.assertEqual(tuple(written), expected)
                self.assertEqual({k: f.getvalue() for k, f in written.items()},
                                 {k: k.encode() for k in expected})
        with self.assertRaisesRegex(ValueError, "^stage_mode$"):
            staging.stage(None, None, include_input_filter=True, native_static_only=True)

if __name__ == "__main__":
    unittest.main()
