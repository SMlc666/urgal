import unittest
from pathlib import Path
from unittest.mock import patch
from subprocess import CompletedProcess
from ci_gate import (validate_test_receipt, command, cargo_fixture, OFFICIAL,
                     TIMED_VULKAN_RECEIPT, validate_timed_replay,
                     CACHED_VULKAN_RECEIPT, validate_cached_replay)


class TestReceipt(unittest.TestCase):
    pass_output = (
        f"running 1 test\ntest {OFFICIAL} ... ok\n"
        "test result: ok. 1 passed; 0 failed; 0 ignored; 0 measured; "
        "1 filtered out; finished in 0.13s\n"
    )

    def test_exact(self):
        validate_test_receipt(self.pass_output, OFFICIAL)

    def test_show_output_receipt(self):
        out = self.pass_output.replace("test result:", "successes:\n---- fixture stdout ----\nETHORNELL_DIRECT_GPU backend=Vulkan type=Cpu adapter=llvmpipe\n\ntest result:")
        validate_test_receipt(out, OFFICIAL)

    @patch("ci_gate.subprocess.run")
    def test_nonzero_cargo_rejected_even_with_pass_receipt(self, run):
        run.return_value = CompletedProcess(["cargo"], 1, self.pass_output)
        with self.assertRaises(RuntimeError):
            command(["cargo"], Path("."), {}, 1)

    @patch("ci_gate.command")
    def test_cargo_exact_selection(self, cmd):
        cmd.return_value = self.pass_output
        self.assertEqual(cargo_fixture(Path("."), {}, ["--test", "embedded"], OFFICIAL),
                         self.pass_output)
        self.assertEqual(cmd.call_args.args[0], ["cargo", "+1.101.0", "test", "--locked",
            "--test", "embedded", OFFICIAL, "--", "--exact", "--test-threads=1", "--show-output"])

    def test_reject_zero(self):
        with self.assertRaises(RuntimeError):
            validate_test_receipt(self.pass_output.replace("running 1 test", "running 0 tests"), OFFICIAL)

    def test_reject_ignored(self):
        with self.assertRaises(RuntimeError):
            validate_test_receipt(self.pass_output.replace("0 ignored", "1 ignored"), OFFICIAL)

    def test_reject_wrong_test(self):
        with self.assertRaises(RuntimeError):
            validate_test_receipt(self.pass_output.replace(OFFICIAL, "another_test"), OFFICIAL)

    def test_reject_duplicate_summary(self):
        with self.assertRaises(RuntimeError):
            validate_test_receipt(self.pass_output * 2, OFFICIAL)

    def test_reject_failure(self):
        with self.assertRaises(RuntimeError):
            validate_test_receipt(self.pass_output.replace("test result: ok", "test result: FAILED"), OFFICIAL)

    def test_reject_ambiguous(self):
        with self.assertRaises(RuntimeError):
            validate_test_receipt(self.pass_output.replace("1 passed", "2 passed"), OFFICIAL)


class TestTimedReplayReceipt(unittest.TestCase):
    def test_exact_timed_software_vulkan(self):
        validate_timed_replay(f"runner log\n{TIMED_VULKAN_RECEIPT}\n")

    def test_reject_missing_wrong_backend_and_wrong_coverage(self):
        for receipt in (
            "",
            TIMED_VULKAN_RECEIPT.replace("Vulkan", "Gl"),
            TIMED_VULKAN_RECEIPT.replace("5760000", "4800000"),
            TIMED_VULKAN_RECEIPT.replace("retained=2,11", "retained=2"),
            TIMED_VULKAN_RECEIPT.replace("closed=1", "closed=0"),
            f"{TIMED_VULKAN_RECEIPT}\n{TIMED_VULKAN_RECEIPT}",
        ):
            with self.subTest(receipt=receipt), self.assertRaises(RuntimeError):
                validate_timed_replay(receipt)


class TestCachedReplayReceipt(unittest.TestCase):
    def test_exact_cached_and_fused_software_vulkan(self):
        validate_cached_replay(f"runner log\n{CACHED_VULKAN_RECEIPT}\n")

    def test_reject_missing_wrong_backend_pixels_or_rounding(self):
        for receipt in (
            "",
            CACHED_VULKAN_RECEIPT.replace("Vulkan", "Gl"),
            CACHED_VULKAN_RECEIPT.replace("76800", "76799"),
            CACHED_VULKAN_RECEIPT.replace("cached=112,3,3,255", "cached=110,2,2,0"),
            CACHED_VULKAN_RECEIPT.replace("fused=111,2,2,255", "fused=112,3,3,255"),
            f"{CACHED_VULKAN_RECEIPT}\n{CACHED_VULKAN_RECEIPT}",
        ):
            with self.subTest(receipt=receipt), self.assertRaises(RuntimeError):
                validate_cached_replay(receipt)


if __name__ == "__main__":
    unittest.main()
