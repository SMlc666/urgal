import unittest
from pathlib import Path
from unittest.mock import patch
from subprocess import CompletedProcess
from ci_gate import validate_test_receipt, command, cargo_fixture, OFFICIAL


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


if __name__ == "__main__":
    unittest.main()
