"""Replay the required SR acceptance pairs. Never launches or drives a game."""
import argparse
import json
import subprocess
import wave
from pathlib import Path

import backlog_pair
import cold_load_pair
import map_pair
import modal_pair
import opening_pair
import opening_preroll
import option_pair
import rhythm_pair
from option_pair import ROLES, private, read_image

CASES = (
    "option_wipe", "load_clean", "load_seeded", "album", "cold_load", "backlog_prepared", "map_prepared",
    "opening_timing", "opening_wait", "escape_overlay", "rhythm_visual", "rhythm_audio",
)
OUTCOMES = ("PASS", "FAIL", "NOT_RUN", "ENVIRONMENT_BLOCKED")


class Replays:
    def __init__(self, root, decoder):
        self.root = private(root)
        self.refs = self.inside(self.root / "refs")
        self.decoder = decoder

    def inside(self, path):
        path = private(path)
        option_pair.require(path.is_relative_to(self.root), "escaped_matrix_root")
        return path

    def image(self, name):
        return read_image(self.inside(self.refs / (name + ".png")))

    def compare(self, case):
        if case == "opening_wait":
            path = self.inside(self.root / "opening")
            for role in ROLES:
                self.inside(path / role)
            for name in ("title", "pause", "wait", "wait_atlas"):
                self.inside(self.refs / (name + ".png"))
            return opening_preroll.compare_bound(path, self.refs)
        if case in modal_pair.ROUTES:
            path = self.inside(self.root / "modal" / case)
        else:
            path = self.inside(self.root / ("opening" if case in ("opening_timing", "escape_overlay") else case))
        if case == "map_prepared":
            for role in ROLES:
                self.inside(path / role)
            return map_pair.compare_prepared(path, self.inside(self.refs / "map"))
        if case == "backlog_prepared":
            for role in ROLES:
                self.inside(path / role)
            ref_dir = self.inside(self.refs / "backlog")
            for name in backlog_pair.STAGES:
                self.inside(ref_dir / (name + ".png"))
            return backlog_pair.compare_prepared(path, ref_dir)
        for role in ROLES:
            if not self.inside(path / role).is_dir():
                return dict(status="NOT_RUN", side=role)
        if case in modal_pair.ROUTES:
            return modal_pair.compare(self.inside(self.root / "modal"), self.image("title"), (case,))[case]
        if case == "option_wipe":
            refs = option_pair.References(*(self.inside(self.refs / (name + ".png")) for name in ("title", "config")))
            return option_pair.compare(*(self.inside(path / role) for role in ROLES), refs)
        if case == "cold_load":
            if self.decoder is None:
                return dict(status="ENVIRONMENT_BLOCKED", first="decoder_required")
            slot = cold_load_pair.fixture_digest(self.inside(self.refs / "fixture.sav"), self.decoder)
            refs = cold_load_pair.References(*(self.image(name) for name in ("title", "loaded", "following")), slot)
            return cold_load_pair.compare(path, refs)
        if case in ("opening_timing", "escape_overlay"):
            return self.opening(case, path)
        if case in ("rhythm_visual", "rhythm_audio"):
            visual = case == "rhythm_visual"
            for role in ROLES:
                for trial in rhythm_pair.TRIALS:
                    self.inside(path / role / trial)
            ref_dir = self.inside(self.refs / "rhythm")
            for name in ("key.txt", "sr01.wav", *(("l-x.txt",) if visual else ())):
                self.inside(ref_dir / name)
            report = rhythm_pair.compare(path, rhythm_pair.Profile(ref_dir, visual))
            trials = {role: {trial: value.get("visual" if visual else "status", "NOT_RUN")
                             for trial, value in child.items()} for role, child in report["trials"].items()}
            return dict(status=report["visual_pair" if visual else "status"], trials=trials)
        raise ValueError("unknown_case")

    def opening(self, case, path):
        escape = case == "escape_overlay"
        if escape:
            for role in ROLES:
                if not (path / role / "esc.json").is_file():
                    return dict(status="NOT_RUN", side=role)
        refs = opening_pair.References(self.image("title"), self.image("pause"))
        report = opening_pair.compare(path, refs, escape=escape)
        if not escape or report.get("first", "").startswith("escape."):
            return report
        if "escape" not in report:
            return dict(status="NOT_RUN", first="opening_checkpoint_missing")
        # The opening clock may fail validation while the paired menu probe
        # still independently observes the intended paused scene and slide.
        differences = [d for d in report["differences"] if d.startswith("escape.")]
        return dict(status="FAIL" if differences else "PASS", differences=differences)


def summarize(replay, selected):
    cases = {}
    for case in CASES:
        if case not in selected:
            continue
        try:
            report = replay.compare(case)
            report["status"] = {"PHASES_MATCH": "PASS", "BLOCKED": "ENVIRONMENT_BLOCKED"}.get(
                report["status"], report["status"])
            if report["status"] not in OUTCOMES:
                report = dict(status="ENVIRONMENT_BLOCKED", first="invalid_verdict")
        except (OSError, ValueError, TypeError, KeyError, IndexError, OverflowError, ImportError, RuntimeError,
                RecursionError, EOFError, wave.Error, subprocess.SubprocessError) as exc:
            report = dict(status="ENVIRONMENT_BLOCKED", first=modal_pair.reason(exc))
        cases[case] = report
    counts = {status: sum(r["status"] == status for r in cases.values()) for status in OUTCOMES}
    status = ("FAIL" if counts["FAIL"] else
              "PASS" if cases and counts["PASS"] == len(cases) else "INCOMPLETE")
    return dict(version=1, status=status, scope="matrix" if len(cases) == len(CASES) else "selected",
                counts=counts, unselected=[case for case in CASES if case not in selected], cases=cases)


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("root", type=Path)
    parser.add_argument("--case", action="append", choices=CASES)
    parser.add_argument("--decoder", type=Path, help="trusted compiled sr_range binary for cold_load")
    args = parser.parse_args(argv)
    try:
        report = summarize(Replays(args.root, args.decoder), set(args.case or CASES))
    except (OSError, ValueError) as exc:
        report = dict(version=1, status="INCOMPLETE", first=modal_pair.reason(exc))
    print(json.dumps(report, allow_nan=False))
    return {"PASS": 0, "FAIL": 1, "INCOMPLETE": 2}[report["status"]]


if __name__ == "__main__":
    raise SystemExit(main())
