"""Generated controls for exact profile corpus admission and fail-closed receipts."""
import signal
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

import arithmetic_profiles as profile


class ArithmeticProfiles(unittest.TestCase):
    def test_partition_exact_corpus_and_two_controls(self):
        with tempfile.TemporaryDirectory() as tmp:
            corpus = Path(tmp) / "arithmetic.tsv"
            subprocess.run([sys.executable, "-B", str(Path(__file__).with_name("generate_arithmetic.py")),
                            str(corpus)], check=True, stdout=subprocess.DEVNULL)
            raw = corpus.read_bytes()
            safe, controls = profile.partition(raw)
            self.assertEqual(len(safe.splitlines()), 6931)
            self.assertEqual(set(controls), {650, 1183})
            self.assertEqual(controls[650], raw.splitlines(keepends=True)[650])
            self.assertEqual(controls[1183], raw.splitlines(keepends=True)[1183])
            with self.assertRaises(RuntimeError):
                profile.partition(raw[:-1])
            with self.assertRaises(RuntimeError):
                profile.partition(raw.replace(b"987,-9223372036854775808,-1", b"987,0,-1", 1))

    def test_crash_requires_actual_exit_signal_and_exact_old_source_site(self):
        valid = b"handle_crash: Program crashed with signal 8\n[0] step (res://engines/kogado_hy/sr01_vm.gd:941)\n"
        result = lambda rc, stdout: subprocess.CompletedProcess([], rc, stdout)
        self.assertTrue(profile.crash_witness(result(-signal.SIGABRT, valid), 941))
        self.assertFalse(profile.crash_witness(result(0, valid), 941))
        self.assertFalse(profile.crash_witness(result(-signal.SIGABRT, valid.replace(b"signal 8", b"signal 11")), 941))
        self.assertFalse(profile.crash_witness(result(-signal.SIGABRT, valid), 943))
        self.assertFalse(profile.crash_witness(result(-signal.SIGABRT, valid+b"HY_LEGACY_ARITH_CASES=1\n"), 941))

    def test_defined_requires_one_exact_terminal_summary_and_exit_zero(self):
        result = lambda rc, stdout: subprocess.CompletedProcess([], rc, stdout)
        self.assertTrue(profile.exact_success(result(0,b"HY_LEGACY_ARITH_CASES=6933\n"),6933))
        for rc, text in [(1,b"HY_LEGACY_ARITH_CASES=6933\n"),
                         (0,b"HY_LEGACY_ARITH_CASES=6931\n"),
                         (0,b"HY_LEGACY_ARITH_CASES=6933\nHY_LEGACY_ARITH_CASES=6933\n"),
                         (0,b"")]:
            self.assertFalse(profile.exact_success(result(rc,text),6933))
