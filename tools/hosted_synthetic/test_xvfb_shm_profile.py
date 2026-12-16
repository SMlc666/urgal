"""Independent optional generated Xvfb toggle check (never starts Wine)."""

from pathlib import Path
import subprocess
import sys
import unittest

from observe import xdpyinfo_mit_shm, xvfb_display_command


SAMPLE = """name of display:    :151
number of extensions:    5
    Generic Event Extension
    MIT-SHM
    RECORD
    SYNC
    XTEST
default screen number:    0
number of screens:    1
"""


class XvfbProfile(unittest.TestCase):
    def test_complete_on_and_off_tables(self):
        self.assertTrue(xdpyinfo_mit_shm(SAMPLE))
        off = SAMPLE.replace(":    5\n", ":    4\n").replace("    MIT-SHM\n", "")
        self.assertFalse(xdpyinfo_mit_shm(off))

    def test_missing_or_incomplete_queries_do_not_mean_disabled(self):
        for raw in ("", SAMPLE.replace("    MIT-SHM\n", ""),
                    SAMPLE.replace("    MIT-SHM\n", "    RECORD\n"),
                    SAMPLE.replace("    SYNC\n", "    XKEYBOARD\n"),
                    SAMPLE.replace("default screen number", "invalid"),
                    SAMPLE.replace("number of extensions:    5", "number of extensions:    4"),
                    SAMPLE.replace("    Generic Event Extension\n", "    Generic  Event Extension\n"),
                    SAMPLE.replace("    MIT-SHM\n", "    MIT-SHM (opcode: 130)\n"),
                    SAMPLE.replace("    MIT-SHM\n", "    MIT-SHM \n")):
            with self.assertRaises(ValueError):
                xdpyinfo_mit_shm(raw)

    def test_runner_switch_only_touches_explicit_off_profile(self):
        args = [":151", "640x480", 16, Path("/owned/test-cookie")]
        baseline = xvfb_display_command(*args)
        off = xvfb_display_command(*args, no_mit_shm=True)
        self.assertEqual(off, baseline + ["-extension", "MIT-SHM"])
        for flag in ("off", "MIT-SHM", 1):
            with self.assertRaises(ValueError):
                xvfb_display_command(*args, no_mit_shm=flag)
        with self.assertRaises(ValueError):
            xvfb_display_command(":151", "800x600", 16, args[-1], no_mit_shm=True)


def check(profile):
    result = subprocess.run(["xdpyinfo"], capture_output=True, text=True, timeout=3, check=True)
    if xdpyinfo_mit_shm(result.stdout) != (profile == "on"):
        raise SystemExit("SYNTH_XVFB_MIT_SHM=PROFILE_NOT_VERIFIED")
    print("SYNTH_XVFB_MIT_SHM=" + ("PRESENT" if profile == "on" else "ABSENT"))


if __name__ == "__main__":
    if sys.argv[1:] in (["on"], ["off"]):
        check(sys.argv[1])
    else:
        unittest.main()
