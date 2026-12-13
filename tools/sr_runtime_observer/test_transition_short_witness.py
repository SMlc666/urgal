"""CLI controls for same-endpoint generated short pulses and dropped samples."""
import hashlib
import json
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

from PIL import Image

CLI = Path(__file__).with_name("transition_pair.py")
TIMES = [-8, -4, 1, 5, 9, 13, 17, 21, 25, 29, 33, 37, 41, 45]
BASE = (22, 24, 32)
INK = (213, 170, 90)
IDENTITY = dict(profile_id="generated", source_id="base", destination_id="base",
                control_id="fixture", gesture="left-release")
BUILDS = dict(original="1" * 40, port="2" * 40)


def sha(blob):
    return hashlib.sha256(blob).hexdigest()


def run_file(root, name, role, pulse, *, omitted=(), invalid_phase=False, times=TIMES, phase=(5, 37)):
    folder = root / name
    folder.mkdir()
    run = dict(kind="sr-transition-run-v1", role=role, identity=IDENTITY, build=BUILDS[role],
               evidence="synthetic", run_id=("1" if role == "original" else "2") * 32,
               producer="synthetic-fixture", gesture_observed=True,
               command_bracket_ms=[0, 1], frames=[])
    for i, t in enumerate(times):
        if t in omitted:
            continue
        image = Image.new("RGB", (4, 4), BASE)
        if phase[0] <= t <= phase[1] and not (invalid_phase and t == 21):
            image.putpixel((0, 0), (57 if role == "original" else 62, 80 + i % 90, 111))
        if t in pulse:
            image.putpixel((1, 0), INK)
        path = folder / f"f{i:02}.png"
        image.save(path)
        run["frames"].append(dict(file=path.name, start_ms=t, stop_ms=t + 1,
                                  sha256=sha(path.read_bytes())))
    manifest = folder / "manifest.json"
    manifest.write_text(json.dumps(run), encoding="utf-8")
    return manifest


class ShortWitness(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name)
        self.profile = self.root / "profile.json"
        self.profile.write_text(json.dumps(dict(
            kind="sr-transition-profile-v1", identity=IDENTITY, evidence="synthetic",
            builds=BUILDS, size=[4, 4], gap_ms=26, regions=dict(stage=[0, 0, 1, 1], pulse=[1, 0, 2, 1]),
            phase_regions=["stage"], source=[["stage", list(BASE), 0, 1000, 1000]],
            destination=[["stage", list(BASE), 0, 1000, 1000]], interior_required=True,
            mode="excursion", transients=dict(loading=[["pulse", list(INK), 0, 1000, 1000]]))),
            encoding="utf-8")

    def compare(self, port_pulse, *, port_omitted=(), native_pulse=(13, 17, 21),
                native_omitted=(), invalid=False, planned=False,
                original_times=TIMES, port_times=TIMES, port_record_times=None, phase=(5, 37), gap=26):
        doc = json.loads(self.profile.read_text(encoding="utf-8"))
        doc["gap_ms"] = gap
        if planned:
            # Declaration comes from the known fixture schedule before records
            # are rendered/omitted, never reconstructed from observed records.
            doc["sample_schedule_ms"] = {"original": [[t, t + 1] for t in original_times],
                                         "port": [[t, t + 1] for t in port_times]}
        self.profile.write_text(json.dumps(doc), encoding="utf-8")
        native = run_file(self.root, "original", "original", native_pulse, omitted=native_omitted,
                          times=original_times, phase=phase)
        port = run_file(self.root, "port", "port", port_pulse, omitted=port_omitted,
                        invalid_phase=invalid, times=port_times if port_record_times is None else port_record_times, phase=phase)
        result = subprocess.run([sys.executable, str(CLI), "--profile", str(self.profile),
                                 "--profile-sha256", sha(self.profile.read_bytes()),
                                 "--original", str(native), "--port", str(port)],
                                capture_output=True, text=True, check=False)
        self.assertEqual(result.stderr, "")
        doc = json.loads(result.stdout)
        self.assertEqual(doc["matrix"], "NOT_RUN")
        self.assertEqual(doc["coverage_credit"], "NONE")
        return doc, result.returncode

    def test_sufficient_matching_capture(self):
        doc, rc = self.compare((13, 17, 21))
        self.assertEqual((doc["status"], rc), ("PASS", 0))
        hit = doc["checks"]["loading"]
        self.assertEqual((hit["original_min_span_ms"], hit["port_min_span_ms"]), (7, 7))

    def test_candidate_interval_cannot_bridge_a_dropped_record(self):
        doc, rc = self.compare((13, 21), port_omitted=(17,))
        self.assertEqual((doc["status"], rc), ("ENVIRONMENT_BLOCKED", 2))
        hit = doc["checks"]["loading"]
        self.assertEqual((hit["presence"], hit["reason"]), ("OBSERVED_IN_BOTH", "port_feature_capture_gap"))
        self.assertEqual((hit["port_positive_bracket_ms"], hit["port_min_span_ms"]), (7, 0))

    def test_both_role_gaps_preserve_presence_only(self):
        doc, rc = self.compare((13, 21), port_omitted=(17,), native_omitted=(17,))
        self.assertEqual((doc["status"], rc), ("ENVIRONMENT_BLOCKED", 2))
        hit = doc["checks"]["loading"]
        self.assertEqual((hit["presence"], hit["reason"]), ("OBSERVED_IN_BOTH", "original_feature_capture_gap"))

    def test_reference_gap_alone_does_not_promote_matching_port(self):
        doc, rc = self.compare((13, 17, 21), native_omitted=(17,))
        self.assertEqual((doc["status"], rc), ("ENVIRONMENT_BLOCKED", 2))
        self.assertEqual(doc["checks"]["loading"]["reason"], "original_feature_capture_gap")

    def test_missing_capture_in_both_roles_does_not_certify_absence(self):
        doc, rc = self.compare((), native_pulse=())
        self.assertEqual((doc["status"], rc), ("ENVIRONMENT_BLOCKED", 2))
        self.assertEqual(doc["checks"]["loading"]["reason"], "original_feature_not_bound")

    def test_over_budget_timestamp_hole_still_blocks_run(self):
        doc, rc = self.compare((), port_omitted=(9, 13, 17, 21, 25, 29, 33))
        self.assertEqual((doc["reason"], rc), ("insufficient_capture_cadence", 2))

    def test_restored_negative_frame_reveals_split_pulse(self):
        doc, rc = self.compare((13, 21))
        self.assertEqual((doc["status"], rc), ("ENVIRONMENT_BLOCKED", 2))
        self.assertEqual(doc["checks"]["loading"]["presence"], "OBSERVED_IN_BOTH")
        self.assertEqual(doc["checks"]["loading"]["port_min_span_ms"], 0)

    def test_continuously_missing_under_dense_capture(self):
        doc, rc = self.compare(())
        self.assertEqual((doc["status"], rc), ("FAIL", 1))
        self.assertEqual(doc["checks"]["loading"]["reason"], "original_feature_not_sampled_on_port")

    def test_displaced_witness_is_not_omission_or_matched_timing(self):
        doc, rc = self.compare((29, 33, 37))
        self.assertEqual((doc["status"], rc), ("PASS", 0))  # Presence/span-only comparator.
        hit = doc["checks"]["loading"]
        self.assertEqual((hit["presence"], hit.get("first_sampled_onset"), hit.get("timing_credit")),
                         ("OBSERVED_IN_BOTH", "PORT_LATER", "NONE"))

    def test_invalid_phase_gives_no_credit(self):
        doc, rc = self.compare((13, 17, 21), invalid=True)
        self.assertEqual((doc["reason"], rc), ("phase_order_unresolved", 2))

    def test_single_reference_sample_cannot_certify_sustained_feature(self):
        doc, rc = self.compare((13, 17, 21), native_pulse=(17,))
        self.assertEqual((doc["status"], rc), ("ENVIRONMENT_BLOCKED", 2))
        self.assertEqual(doc["checks"]["loading"]["presence"], "OBSERVED_IN_BOTH")


    def test_four_frame_drop_under_declared_plan_preserves_presence_only(self):
        doc, rc = self.compare((13, 21, 25), native_pulse=(13, 17, 21, 25),
                               port_omitted=(17,), planned=True)
        self.assertEqual((doc["status"], rc), ("ENVIRONMENT_BLOCKED", 2))
        self.assertEqual(doc.get("sampled", {}).get("original", {}).get("sampling_schedule", {}).get("status"), "COMPLETE")
        plan = doc.get("sampled", {}).get("port", {}).get("sampling_schedule", {})
        self.assertEqual((plan["status"], plan["missing_intervals_ms"]), ("INCOMPLETE", [[17, 18]]))
        hit = doc["checks"]["loading"]
        self.assertEqual((hit["presence"], hit["reason"]),
                         ("OBSERVED_IN_BOTH", "declared_sample_schedule_incomplete"))

    def test_equal_count_does_not_hide_unexpected_replacement_interval(self):
        actual = [18 if t == 17 else t for t in TIMES]
        doc, rc = self.compare((13, 18, 21, 25), native_pulse=(13, 17, 21, 25),
                               port_record_times=actual, planned=True)
        self.assertEqual((doc["status"], rc), ("ENVIRONMENT_BLOCKED", 2))
        plan = doc.get("sampled", {}).get("port", {}).get("sampling_schedule", {})
        self.assertEqual((plan.get("observed"), plan.get("expected")), (len(TIMES), len(TIMES)))
        self.assertEqual((plan.get("missing_intervals_ms"), plan.get("unexpected_intervals_ms")),
                         ([[17, 18]], [[18, 19]]))
        self.assertEqual(doc["checks"]["loading"]["presence"], "OBSERVED_IN_BOTH")

    def test_four_frame_gap_without_denominator_is_sampled_only(self):
        doc, rc = self.compare((13, 21, 25), native_pulse=(13, 17, 21, 25), port_omitted=(17,))
        self.assertEqual((doc["status"], rc), ("PASS", 0))
        self.assertEqual((doc.get("verdict_basis"), doc.get("continuity_credit"), doc.get("timing_credit")),
                         ("SAMPLED_EVIDENCE_ONLY", "NONE", "NONE"))
        self.assertEqual(doc.get("sampled", {}).get("port", {}).get("sampling_schedule", {}).get("status"), "UNDECLARED")

    def test_reference_loss_cannot_turn_visible_absence_into_a_failure(self):
        doc, rc = self.compare((), native_pulse=(13, 21, 25), native_omitted=(17,), planned=True)
        self.assertEqual((doc["status"], rc), ("ENVIRONMENT_BLOCKED", 2))
        self.assertEqual(doc.get("sampled", {}).get("original", {}).get("sampling_schedule", {}).get("missing_intervals_ms"), [[17, 18]])
        self.assertEqual(doc["checks"]["loading"]["reason"], "declared_sample_schedule_incomplete")

    def test_complete_plan_can_support_sampled_absence(self):
        doc, rc = self.compare((), native_pulse=(13, 17, 21, 25), planned=True)
        self.assertEqual((doc["status"], rc), ("FAIL", 1))
        self.assertEqual(doc["checks"]["loading"]["reason"], "original_feature_not_sampled_on_port")
        self.assertEqual(doc.get("sampled", {}).get("port", {}).get("sampling_schedule", {}).get("status"), "COMPLETE")
        self.assertEqual(doc.get("continuity_credit"), "NONE")

    def test_sparse_first_episode_is_not_used_to_date_later_supported_episode(self):
        doc, rc = self.compare((5, 9, 13), native_pulse=(5, 13, 25, 29, 33), native_omitted=(9,))
        self.assertEqual((doc["status"], rc), ("PASS", 0))
        hit = doc["checks"]["loading"]
        self.assertEqual(hit["first_sampled_onset"], "UNRESOLVED_EPISODE")
        self.assertEqual(hit["supporting_sampled_episodes"], {"original": 2, "port": 1})
        self.assertEqual((hit["supporting_sampled_onset"], hit["onset_time_basis"]),
                         ("PORT_EARLIER", "RELATIVE_TO_COMMAND_BRACKET_START"))

    def test_complete_distinct_30_and_60_hz_plans_still_pass_sampled_evidence(self):
        def cadence(hz):
            return [round(i * 1000 / hz) + int(i >= 0) for i in range(-2, round(hz * 0.45))]
        original, port = cadence(30), cadence(60)
        doc, rc = self.compare([t for t in port if 50 <= t <= 289],
                               native_pulse=[t for t in original if 65 <= t <= 269],
                               original_times=original, port_times=port, phase=(34, 335), gap=55, planned=True)
        self.assertEqual((doc["status"], rc), ("PASS", 0))
        self.assertEqual({x['sampling_schedule']['status'] for x in doc["sampled"].values()}, {"COMPLETE"})
        self.assertEqual((doc["continuity_credit"], doc["timing_credit"]), ("NONE", "NONE"))


if __name__ == "__main__":
    unittest.main()
