import hashlib
import os
from pathlib import Path
import sys
import tempfile
import unittest
from unittest.mock import patch

from run_hy_paired_natural import GODOT_CONSOLE, _run_pair, _verified_godot

# Two real sibling stand-ins, separate lifetimes and protocol epochs. Only
# the public launcher fixes the command; tests inject stand-ins internally.
CHILD = r"""
import json
import os
from pathlib import Path
import sys
from time import monotonic, sleep
p, side, case = Path(sys.argv[1]), sys.argv[2], sys.argv[3]
(p / (side + '.pid')).write_text(str(os.getpid()), encoding='ascii')
def wait(name):
    limit = monotonic() + 3
    while not (p / name).is_file():
        if monotonic() > limit: sys.exit(3)
        sleep(.005)
def out(name):
    print('HY_PAIR_WINDOW=' + name, flush=True)
wait('launch')
if os.name == 'nt':
    import ctypes as C
    from ctypes import wintypes as W
    api = C.WinDLL('kernel32', use_last_error=True)
    in_job = api.IsProcessInJob
    in_job.argtypes = [W.HANDLE, W.HANDLE, C.POINTER(W.BOOL)]
    in_job.restype = W.BOOL
    assigned = W.BOOL()
    job = W.HANDLE(int(os.environ['URGAL_HY_PAIR_JOB']))
    assert in_job(W.HANDLE(-1), job, C.byref(assigned)) and assigned.value
if case == 'hang_before_ready': sleep(40)
if case == 'exit_failure': sys.exit(5)
if case == 'slow_ready': sleep(.10)
(p / (side + '.ready')).touch()
out('ready')
wait('go')
assert all((p / (name + '.ready')).is_file() for name in ('original', 'godot'))
peer = 'godot' if side == 'original' else 'original'
if case == 'start_after_peer': wait(peer + '.closed')
out('open')
(p / (side + '.open')).touch()
if case != 'end_early': wait(peer + '.open')
if case == 'overflow': print('x' * 160000, flush=True)
sleep(.06)
out('closed')
(p / (side + '.closed')).touch()
if case == 'missing': sys.exit(0)
if case == 'late': sleep(40)
offset = 1000 if side == 'original' else 500000
def frame(i, t):
    return {'kind': 'frame', 't_us': t + offset, 'seq': i, 'note_dy': 0}
def anchor(name, t, **extra):
    return {'kind': 'anchor', 'name': name, 'action_id':'first_l', 't_us': t+offset, **extra}
rows = [frame(0, 0), anchor('judgment', 20000, score_delta=0), frame(1, 30000),
        frame(2, 60000), anchor('window_end', 61000)]
if case == 'malformed': rows = []
if case == 'foreign_source': side = peer
print('HY_COMPOSITE_TRACE=' + json.dumps({
 'schema': 1, 'profile': 'hy_sr01_first_l', 'source': side, 'surface': 'final_game_canvas',
 'clock': 'monotonic_us', 'records': rows}), flush=True)
"""


class ConcurrentNaturalTests(unittest.TestCase):
    def pair(self, original="slow_ready", godot="normal", timeout=6):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            specs = {}
            for side, case in (("original", original), ("godot", godot)):
                cwd = root / side
                cwd.mkdir()
                specs[side] = ([sys.executable, "-B", "-c", CHILD, tmp, side, case], cwd, os.environ.copy())
            result = _run_pair(specs, root, timeout=timeout)
            if os.name == "posix":
                # Parent-owned handles have been waited; failing/late children
                # don't remain alive as a background workload.
                for path in root.glob("*.pid"):
                    with self.assertRaises(ProcessLookupError):
                        os.kill(int(path.read_text()), 0)
            return result

    def test_existing_install_requires_both_verified_executables(self):
        with tempfile.TemporaryDirectory() as tmp:
            p = Path(tmp).resolve()
            console = p / GODOT_CONSOLE
            sibling = p / "Godot.exe"
            manifest = {path.name: (len(data), hashlib.sha256(data).hexdigest())
                        for path, data in ((console, b"console"), (sibling, b"engine"))}
            console.write_bytes(b"console")
            sibling.write_bytes(b"engine")
            with patch("run_hy_paired_natural.GODOT_BINARIES", manifest):
                self.assertTrue(_verified_godot(console))
                sibling.write_bytes(b"forged")
                self.assertFalse(_verified_godot(console))

    def test_true_overlap_and_missing_optical_coverage_not_parity(self):
        result, code = self.pair()
        self.assertGreater(result["host_receipt_overlap_us"], 10_000)
        self.assertEqual(result["scores"], {"original": 0, "godot": 0})
        self.assertEqual(result["status"], "natural_judgment_agrees_visual_unverified")
        self.assertEqual(code, 2)

    def test_same_script_with_disjoint_observation_is_not_concurrent(self):
        result, code = self.pair("end_early", "start_after_peer")
        self.assertEqual(result["host_receipt_overlap_us"], 0)
        self.assertEqual(result["status"], "host_observation_overlap_unverified")
        self.assertEqual(code, 2)

    def test_failure_kills_other_owned_child_before_gate(self):
        self.assertEqual(self.pair("exit_failure", "hang_before_ready")[0]["reason"],
                         "original_child_failed")

    def test_late_packet_cannot_be_treated_as_zero(self):
        result, code = self.pair("normal", "late", timeout=4 if os.name == "nt" else .6)
        self.assertEqual((result, code), ({"status": "not_run", "reason": "capture_timeout"}, 2))

    def test_missing_wrong_or_invalid_packet_fails_closed(self):
        for case in ("missing", "malformed", "foreign_source"):
            with self.subTest(case=case):
                result, code = self.pair("normal", case)
                self.assertEqual((result, code), ({"status": "not_run", "reason": "godot_trace_unverified"}, 2))

    def test_output_overrun_fails_closed(self):
        result, code = self.pair("normal", "overflow")
        self.assertEqual((result, code), ({"status": "not_run", "reason": "godot_output_unverified"}, 2))


if __name__ == "__main__":
    unittest.main()
