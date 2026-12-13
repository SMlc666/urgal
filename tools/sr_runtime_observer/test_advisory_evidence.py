"""Generated adversarial controls for provisional observer evidence; no game data."""
import io
import unittest

from PIL import Image

import sr_route_discovery as routes
import transition_pair as pair
from test_sr_route_discovery import sample
from test_transition_pair import DIM, DITHER_A, DITHER_B, Fixture, SOURCE, WAIT, doc_profile


def edit(run, change):
    for i, row in enumerate(run.doc["frames"]):
        name = row["file"]
        im = Image.open(io.BytesIO(run.frames[name])).convert("RGB")
        change(i, im, row)
        buf = io.BytesIO()
        im.save(buf, format="PNG", compress_level=0)
        run.frames[name] = buf.getvalue()
        row["sha256"] = pair.digest(run.frames[name])


def run_pair(d, a, b):
    return pair.compare(pair.Profile(d), a.doc, b.doc, a.frames.__getitem__, b.frames.__getitem__)


def striped(i, im, _row):
    if 2 <= i <= 9:
        im.paste(DITHER_A, (0, 12, 4, 17))
        im.paste(DITHER_B, (4, 12, 8, 17))


class AdvisoryEvidenceTests(unittest.TestCase):
    def test_topology_rejects_equal_area_bands_and_blocks_bad_reference(self):
        d = doc_profile()
        d["spatial"] = {
            "dither": {"roi": "dither", "colors": [list(DITHER_A), list(DITHER_B)],
                       "tolerance": 0, "tiles": [2, 2], "min_per_color_permille": 250,
                       "min_neighbor_changes_permille": 400}
        }
        a, b = Fixture(d, "original", marker=11), Fixture(d, "port", marker=33)
        edit(b, striped)
        self.assertEqual(run_pair(d, a, b)["checks"]["dither"]["status"], "FAIL")
        fade = Fixture(d, "port", marker=33)
        blended = tuple((a + b) // 2 for a, b in zip(DITHER_A, DITHER_B))
        edit(fade, lambda i, im, row: im.paste(blended, (0, 12, 8, 17)) if 2 <= i <= 9 else None)
        self.assertEqual(run_pair(d, a, fade)["checks"]["dither"]["status"], "FAIL")
        edit(a, striped)
        self.assertEqual(run_pair(d, a, b)["checks"]["dither"]["status"], "ENVIRONMENT_BLOCKED")

    def test_roi_copy_with_unreviewed_marker_and_reencoding_blocks(self):
        d = doc_profile()
        a, b = Fixture(d, "original", marker=11), Fixture(d, "port", marker=11)
        edit(b, lambda i, im, row: im.putpixel((31, 23), (91, 82, i)))
        out = run_pair(d, a, b)
        self.assertEqual(out["status"], "ENVIRONMENT_BLOCKED")
        self.assertEqual(out["reason"], "reused_or_indistinguishable_interior_pixels")

    def test_single_feature_flash_distinguished_from_sustained(self):
        d = doc_profile()
        a = Fixture(d, "original", marker=11)
        b = Fixture(d, "port", marker=33, omit=("loading",))
        edit(b, lambda i, im, row: im.paste(WAIT, d["regions"]["pulse"]) if i == 4 else None)
        mark = run_pair(d, a, b)["checks"]["loading"]
        self.assertNotEqual(mark["status"], "OBSERVED_IN_BOTH")
        self.assertEqual(mark["presence"], "OBSERVED_IN_BOTH")

    def test_required_order_needs_separated_onsets(self):
        d = doc_profile()
        d["order"] = [["loading", "dim"]]
        a, b = Fixture(d, "original", marker=11), Fixture(d, "port", marker=33)
        def times(run, reverse=False):
            def recolor(i, im, _row):
                if 2 <= i <= 9:
                    first, second = (DIM, WAIT) if reverse else (WAIT, DIM)
                    early = i <= 5
                    for color, box in [(WAIT, "pulse"), (DIM, "light")]:
                        im.paste(color if color == (first if early else second) else (42, 55, 81),
                                 d["regions"][box])
            edit(run, recolor)

        times(a)
        times(b)
        self.assertEqual(run_pair(d, a, b)["order"][0]["status"], "OBSERVED_IN_BOTH")
        times(b, reverse=True)
        out = run_pair(d, a, b)
        self.assertEqual(out["status"], "FAIL")
        self.assertEqual(out["order"][0]["port"], "REVERSED")
        times(a, reverse=True)
        self.assertEqual(run_pair(d, a, b)["order"][0]["status"], "ENVIRONMENT_BLOCKED")
        a = Fixture(d, "original", marker=11)
        self.assertEqual(run_pair(d, a, b)["order"][0]["status"], "ENVIRONMENT_BLOCKED")

    def test_faster_positive_excursion_does_not_need_padded_exposure(self):
        d = doc_profile()
        d["identity"].update(destination_id="title", gesture="hover")
        d["destination"] = d["source"]
        d["mode"] = "excursion"
        roles = [Fixture(d, "original", marker=11), Fixture(d, "port", marker=33)]
        for role in roles:
            edit(role, lambda i, im, row: im.paste(SOURCE, d["regions"]["scene"]) if i > 9 else None)
        for row in roles[0].doc["frames"][2:]:
            row["start_ms"] += 3
            row["stop_ms"] += 3
        out = run_pair(d, *roles)
        self.assertEqual(out["status"], "PASS")
        excursion = out["checks"]["excursion"]
        self.assertEqual((excursion["original_min_span_ms"], excursion["port_min_span_ms"]), (41, 41))
        self.assertLess(out["sampled"]["port"]["observed_until_ms"],
                        out["sampled"]["original"]["observed_until_ms"])

    def test_synthetic_relabel_never_supplies_live_evidence(self):
        d = doc_profile()
        d["evidence"] = "sampled-window"
        a, b = Fixture(d, "original", marker=11), Fixture(d, "port", marker=33)
        out = run_pair(d, a, b)
        self.assertEqual(out["status"], "ENVIRONMENT_BLOCKED")
        self.assertEqual(out["coverage_credit"], "NONE")

    def test_same_role_binary_is_not_a_comparison(self):
        payload = sample()
        roles = payload["profiles"][0]["runs"]
        roles["port"]["binary_sha256"] = roles["original"]["binary_sha256"]
        with self.assertRaisesRegex(ValueError, "same_role_binary"):
            routes.report(payload)

    def test_excursion_return_same_baseline_is_explicit(self):
        d = doc_profile()
        d["identity"].update(destination_id="title", gesture="hover")
        d["destination"] = d["source"]
        d["mode"] = "excursion"
        a = Fixture(d, "original", marker=11, change_phase=False)
        b = Fixture(d, "port", marker=33, change_phase=False)
        def restore(i, im, _row):
            if i > 9:
                im.paste(SOURCE, d["regions"]["scene"])
        edit(a, restore)
        edit(b, restore)
        self.assertEqual(run_pair(d, a, b)["status"], "PASS")
        edit(b, lambda i, im, row: im.paste(SOURCE, d["regions"]["scene"]))
        out = run_pair(d, a, b)
        self.assertEqual(out["status"], "FAIL")
        self.assertEqual(out["checks"]["excursion"]["status"], "FAIL")
        b.doc["frames"] = b.doc["frames"][:5]
        out = run_pair(d, a, b)
        self.assertEqual(out["checks"]["excursion"]["reason"], "port_excursion_exposure_too_short")
        edit(a, lambda i, im, row: im.paste(SOURCE, d["regions"]["scene"]))
        self.assertEqual(run_pair(d, a, b)["status"], "ENVIRONMENT_BLOCKED")
