# This Source Code Form is subject to the terms of the Mozilla Public
# License, v. 2.0. If a copy of the MPL was not distributed with this
# file, You can obtain one at http://mozilla.org/MPL/2.0/.
"""Synthetic classifier controls, NOT render observations."""
import unittest

from verify_siglus_stencil_alpha import CASES, WIDTH, HEIGHT, classify_diagnostic

N = WIDTH * HEIGHT


def case(label, known_difference=False):
    wrong = N if known_difference else 0
    return {
        "case": label,
        "expected_membership": False,
        "manual_membership": False,
        "hardware_membership": known_difference,
        "frames": [
            {
                "phase": phase,
                "wgpu": {
                    "mathematical_wrong_pixels": wrong,
                    "sampler_predicted_wrong_pixels": 0,
                    "other_pixels": 0,
                },
                "godot": {"mathematical_wrong_pixels": 0},
            }
            for phase in ("inner", "outer")
        ],
    }

def suite(*cases):
    overrides = {row["case"]: row for row in cases}
    return {"cases": [overrides.get(c[0], case(c[0])) for c in CASES]}


class DiagnosticClassification(unittest.TestCase):
    def test_no_difference_has_no_parity_claim(self):
        result = suite()
        self.assertEqual(classify_diagnostic(result), 0)
        self.assertEqual(result["diagnostic"]["status"], "completed_no_difference_in_controls")
        self.assertFalse(result["diagnostic"]["parity_claim"])

    def test_exact_known_sampler_difference_is_diagnostic_only(self):
        result = suite(case("original_corner", True))
        self.assertEqual(classify_diagnostic(result), 0)
        self.assertEqual(result["diagnostic"]["status"], "completed_known_difference")
        self.assertEqual(result["diagnostic"]["known_sampler_explained_cases"], ["original_corner"])
        self.assertFalse(result["diagnostic"]["parity_claim"])

    def test_unknown_difference_is_failure(self):
        result = suite(case("control_zero", True))
        self.assertEqual(classify_diagnostic(result), 1)

    def test_partial_known_difference_is_failure(self):
        row = case("original_corner", True)
        row["frames"][0]["wgpu"]["mathematical_wrong_pixels"] = 1
        self.assertEqual(classify_diagnostic(suite(row)), 1)

    def test_sampler_prediction_not_matching_is_failure(self):
        row = case("dyadic_below", True)
        row["frames"][0]["wgpu"]["sampler_predicted_wrong_pixels"] = 1
        self.assertEqual(classify_diagnostic(suite(row)), 1)

    def test_godot_difference_is_failure(self):
        row = case("opacity_080", True)
        row["frames"][0]["godot"]["mathematical_wrong_pixels"] = 1
        self.assertEqual(classify_diagnostic(suite(row)), 1)

    def test_missing_case_is_incomplete(self):
        result = suite()
        result["cases"].pop()
        with self.assertRaises(ValueError):
            classify_diagnostic(result)

    def test_missing_phase_is_incomplete(self):
        row = case("opacity_080", True)
        row["frames"].pop()
        with self.assertRaises(ValueError):
            classify_diagnostic(suite(row))


if __name__ == "__main__":
    unittest.main()
