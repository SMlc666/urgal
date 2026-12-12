"""Asset-free guard tests for the Linux lifecycle profiler."""
import os
from pathlib import Path
import sys
import tempfile
import unittest

import profile_story_lifecycle as profiler


@unittest.skipUnless(sys.platform == "linux", "requires Linux /proc")
class LifecycleProfileTest(unittest.TestCase):
    def measure(self, code, **limits):
        with tempfile.TemporaryDirectory() as folder:
            return profiler.measure(
                [sys.executable, "-c", code], os.environ.copy(),
                Path(folder) / "child.log", **limits,
            )

    def test_stalled_process_reaped(self):
        pid, status, stop, _ = self.measure("import time; time.sleep(10)", wall_seconds=0.3)
        self.assertEqual(stop, "wall_timeout")
        self.assertNotEqual(status, 0)
        self.assertFalse(Path(f"/proc/{pid}").exists())

    def test_rss_trip_reaps_process_and_records_peak(self):
        pid, status, stop, samples = self.measure(
            "import time; x=bytearray(48*1024*1024); time.sleep(5)",
            wall_seconds=3, rss_stop_kib=32 * 1024,
        )
        self.assertEqual(stop, "rss_stop")
        self.assertNotEqual(status, 0)
        first_or_hwm = profiler.summarize_host(samples)["peak_observed_rss_hwm_kib"]
        self.assertGreater(first_or_hwm, 32 * 1024)
        self.assertFalse(Path(f"/proc/{pid}").exists())

    def test_hard_virtual_address_limit_applies_in_child(self):
        _, status, stop, _ = self.measure(
            "try:\n bytearray(128*1024*1024)\nexcept MemoryError:\n raise SystemExit(42)",
            wall_seconds=3, address_bytes=64 * profiler.MIB,
        )
        self.assertEqual((status, stop), (42, None))

    def test_missing_pss_not_zero(self):
        observed = profiler.summarize_host([{"rss_kib": 12, "rss_hwm_kib": 13, "pss_kib": None}])
        self.assertEqual(observed["pss_samples"], 0)
        self.assertIsNone(observed["peak_sampled_pss_kib"])
        self.assertEqual(observed["peak_observed_rss_hwm_kib"], 13)

    def test_metrics_require_all_phases_and_no_fail(self):
        with tempfile.TemporaryDirectory() as folder:
            log = Path(folder) / "child.log"
            stages = [("baseline", 0)]
            for i in range(1, profiler.SESSIONS + 1):
                stages.extend((("scene_loaded", i), ("instantiated", i), ("active", i), ("drained", i)))
            stages.append(("final", profiler.SESSIONS))
            lines = [
                f"LIFECYCLE_PROFILE stage={stage} session={session} "
                "objects=1 resources=2 nodes=3 static_memory_bytes=4 static_memory_hwm_bytes=5\n"
                for stage, session in stages
            ]
            success = f"PASS {profiler.SESSIONS} original-CSX Story sessions fixture\n"
            log.write_text("".join(lines) + success, encoding="utf-8")
            self.assertTrue(profiler.read_lifecycle_evidence(log)[1])
            log.write_text("".join(lines[1:]) + success, encoding="utf-8")
            self.assertFalse(profiler.read_lifecycle_evidence(log)[1])
            log.write_text("".join(lines) + success + "FAIL injected cleanup\n", encoding="utf-8")
            self.assertFalse(profiler.read_lifecycle_evidence(log)[1])
            control_only = "".join(line for line in lines if "stage=active" not in line)
            log.write_text(control_only + f"PASS {profiler.SESSIONS} scene-only lifecycle controls\\n", encoding="utf-8")
            self.assertTrue(profiler.read_lifecycle_evidence(log, "scene-only")[1])
            self.assertFalse(profiler.read_lifecycle_evidence(log, "story")[1])


if __name__ == "__main__":
    unittest.main()
