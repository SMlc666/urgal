#!/usr/bin/env python3
"""Asset-free checks for the golden-corpus harness, not codec parity."""
import copy
import hashlib
import io
import json
from pathlib import Path
import struct
import unittest

from compare import canonicalize_bmp, compare_values, port_rgb, qualify_rgb, verify_reference
from compare_audio import chunk_report, compare_pcm, same_oracle_evidence
from inventory import MAGIC, Span, media_info, summarize


def bmp(width, signed_height, depth, raster, palette=b""):
    offset = 54 + len(palette)
    header = struct.pack("<2sIHHI", b"BM", offset + len(raster), 0, 0, offset)
    dib = struct.pack("<IiiHHIIiiII", 40, width, signed_height, 1, depth, 0, len(raster),
                      0, 0, len(palette) // 4, 0)
    return header + dib + palette + raster


def section(tag, body):
    return struct.pack("<8sQ", tag.encode("ascii"), len(body)) + body


class CodecGoldenTools(unittest.TestCase):
    def test_bmp_24_top_down_and_bottom_up(self):
        rgb = bytes.fromhex("ff0000 0000ff")
        red, blue = bytes.fromhex("0000ff00"), bytes.fromhex("ff000000")
        self.assertEqual(canonicalize_bmp(bmp(1, 2, 24, blue + red)), (1, 2, 24, rgb))
        self.assertEqual(canonicalize_bmp(bmp(1, -2, 24, red + blue)), (1, 2, 24, rgb))

    def test_bmp_indexed_and_32_only_rgb(self):
        palette = bytes.fromhex("0000ff80 ff000020")
        data = bytes.fromhex("01000000")
        self.assertEqual(canonicalize_bmp(bmp(2, 1, 8, data, palette)),
                         (2, 1, 8, bytes.fromhex("0000ff ff0000")))
        self.assertEqual(canonicalize_bmp(bmp(1, 1, 32, bytes.fromhex("804020ff"))),
                         (1, 1, 32, bytes.fromhex("204080")))
        self.assertEqual(port_rgb(bytes.fromhex("20408001"), 1, 1), bytes.fromhex("204080"))

    def test_reject_incomplete_comparison(self):
        with self.assertRaises(ValueError):
            canonicalize_bmp(bmp(1, 1, 24, b"\0"))
        with self.assertRaises(ValueError):
            port_rgb(bytes(4), -1, -1)
        with self.assertRaises(ValueError):
            compare_values(b"", b"")
        outcome = compare_values(bytes.fromhex("030405 000000"), bytes.fromhex("040406 000000"))
        self.assertEqual(outcome, {"equal": False, "pixels": 2, "differing_pixels": 1,
                                   "differing_color_channels": 2, "max_channel_absolute_error": 1})

    def test_qualify_only_known_first_frame_geometry(self):
        metadata = dict(width=2, signed_height=-3, declared_frames=2, stored_picture_kinds={"I": 2},
                        external_reference_marker=False)
        self.assertEqual(qualify_rgb(metadata, (2, 3), (2, 6)), "first_frame_rgb_only")
        self.assertIsNone(qualify_rgb(metadata, (2, 3), (2, 3)))
        self.assertIsNone(qualify_rgb(metadata | {"declared_frames": 1}, (2, 3), (2, 6)))
        self.assertIsNone(qualify_rgb(metadata | {"external_reference_marker": True}, (2, 3), (2, 6)))

    def test_inventory_distinguishes_sampling_and_quantized_field(self):
        prefix = (MAGIC + struct.pack("<I", 0x03000100) + bytes(4) + b"Entis Rasterized Image").ljust(64, b"\0")
        image = struct.pack("<IIIIii11I", 0x020100, 1, 0xffffffff, 1, 2, -3, 24, 0, 0x40202,
                            17, 19, 0, 0, 3, 0, 0, 0)
        data = prefix + section("Header", section("ImageInf", image)) + section(
            "Stream", section("ImageFrm", bytes((1, 0, 1, 0))))
        video = media_info(Span(io.BytesIO(data), 0, len(data)), "eri")["video"]
        self.assertEqual(video["sampling"], 0x40202)
        self.assertEqual(video["stored_picture_kinds"], {"I": 1})
        inv = dict(inputs=[], scope="unit", media=[dict(format="eri", metadata={"video": video})],
                   metadata_gaps=[])
        info = summarize(inv)
        self.assertFalse(info["full_media_parity"])
        self.assertEqual(info["media"], {"eri": 1})
        self.assertEqual(info["variants"]["eri"][0]["inputs"], 1)

    def test_reference_disallows_ignored_changes_to_known_gaps(self):
        gold = json.loads(Path(__file__).with_name("reference_rgb_v2.json").read_text(encoding="utf-8"))
        self.assertFalse(gold["complete_corpus"])
        self.assertEqual(len(gold["evidence"]), 35)
        self.assertEqual(sum(row.get("equal", False) for row in gold["evidence"]), 31)
        candidate = copy.deepcopy(gold)
        candidate["port"]["library_sha256"] = "different candidate binary"
        self.assertEqual(verify_reference(gold, candidate), [])
        known_gap = next(x for x in candidate["evidence"] if x["oracle_status"] == "no_output")
        known_gap["input_sha256"] = "different fixture"
        self.assertEqual(verify_reference(gold, candidate), [known_gap["case"] + ": input_sha256"])

    def test_pcm_reports_length_separately_from_overlap(self):
        reference = struct.pack("<4h", 1, 2, 3, 4)
        port = reference + struct.pack("<2h", 0, 0)
        result = compare_pcm(reference, port, 16, 2)
        self.assertFalse(result["exact"])
        self.assertEqual(result["port_extra_frames"], 1)
        self.assertEqual(result["overlapping_samples_differing"], 0)
        self.assertIsNone(result["first_sample_difference"])
        result = compare_pcm(reference, struct.pack("<4h", 1, 2, 3, 0), 16, 2)
        self.assertEqual(result["first_sample_difference"], {"frame": 1, "channel": 1})

    def test_pcm_chunk_timing_can_prove_internal_padding(self):
        chunks = [{"samples": 3, "stream_section": 0, "flags": 1},
                  {"samples": 2, "stream_section": 9, "flags": 0}]
        expected = bytes((1, 2, 3, 4, 5))
        padded = bytes((1, 2, 3, 0, 4, 5, 0, 0))
        direct, _ = chunk_report(chunks, expected, padded, 1)
        self.assertFalse(direct[1]["exact"])
        aligned, whole = chunk_report(chunks, expected, padded, 1, 4)
        self.assertTrue(whole)
        self.assertTrue(all(x["exact"] for x in aligned))
        self.assertEqual(aligned[1]["first_frame"], 3)
        self.assertEqual(aligned[1]["stream_section"], 9)

    def test_audio_golden_locks_input_chunk_timing_and_hash(self):
        gold = json.loads(Path(__file__).with_name("reference_pcm_v1.json").read_text(encoding="utf-8"))
        self.assertFalse(gold["complete_corpus"])
        self.assertEqual(len(gold["evidence"]), 8)
        candidate = copy.deepcopy(gold)
        movie = candidate["evidence"][-1]
        self.assertEqual(len(movie["chunks"]), 835)
        self.assertEqual(movie["comparison"]["first_sample_difference"], {"frame": 64512, "channel": 0})
        movie["comparison"]["exact"] = True
        self.assertTrue(same_oracle_evidence(gold, candidate))
        movie["chunks"][4]["first_frame"] += 1
        self.assertFalse(same_oracle_evidence(gold, candidate))


    def test_legacy_mei_manifest_keeps_playback_and_direct_tail_distinct(self):
        root = Path(__file__).parent
        metadata = json.loads((root / "legacy_playback_profiles_v1.json").read_bytes())
        profiles = metadata["passes"]
        self.assertEqual(set(profiles), {"default", "no-loop", "forced"})
        intra = (root / "legacy_intra_rgb_v1.jsonl").read_bytes()
        rows = [json.loads(line) for line in intra.splitlines()]
        self.assertEqual(len(rows), 582)
        self.assertEqual(len({row["index"] for row in rows}), 582)
        self.assertEqual(rows[-1]["index"], 2519)
        self.assertNotEqual(rows[-1]["qualified_by"], rows[0]["qualified_by"])
        for profile in profiles.values():
            self.assertEqual({kind: profile["counts"][kind] for kind in ("I", "P", "B")},
                             {"I": 581, "P": 259, "B": 1679})
            self.assertEqual(profile["cpu_features"], 26)
            self.assertEqual(profile["terminal_cursor"], {
                "step": 2519, "current_index": 2520, "declared_frame_count": 2521,
            })
            if profile["filter"] == "off":
                self.assertEqual(profile["intra_sha_jsonl_sha256"], hashlib.sha256(intra).hexdigest())
        self.assertEqual(profiles["default"]["playback_sha_jsonl_sha256"],
                         profiles["no-loop"]["playback_sha_jsonl_sha256"])
        self.assertEqual(profiles["forced"]["counts"]["I_distinct_display"], 568)
        self.assertEqual(profiles["forced"]["counts"]["P_distinct_display"], 250)
        self.assertNotEqual(profiles["forced"]["sequential_display_root_sha256"],
                            profiles["forced"]["sequential_reference_root_sha256"])

    def test_legacy_eri_complete_witness_includes_packed_members_and_alpha(self):
        root = Path(__file__).parent
        report = json.loads((root / "legacy_complete_eri_v1.json").read_bytes())
        census = json.loads((root / "active_census_v1.json").read_bytes())
        raw, packed = report["raw"], report["packed"]
        self.assertEqual(raw["counts"]["exact"] + packed["unpacked_exact"], census["media"]["eri"])
        self.assertEqual(packed["unpacked_exact"], packed["asset_pixels_exact"])
        self.assertEqual(raw["frames"]["exact_frames"] + packed["frames"], report["total_frames"])
        self.assertEqual(raw["frames"]["rgba_matching"] + packed["rgba_frames"], report["total_rgba_frames"])
        self.assertEqual(report["total_rgb_frames"] + report["total_rgba_frames"], report["total_frames"])


if __name__ == "__main__":
    unittest.main()
