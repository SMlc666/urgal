#!/usr/bin/env python3
"""One private Start visual comparison; use the existing opening observers.

This script does not launch, provision, download or approve anything. Live
capture requires the exact client/Xvfb established by an approved operator.
A replay result cannot establish process provenance from untrusted manifests.
"""
import json
import os
from pathlib import Path
import re
import stat
import subprocess
import sys

import opening_pair
import opening_preroll
from option_pair import ROLES, Window, private, read_image, require


def private_root(path):
    require(not path.is_symlink(), "linked_private_root")
    root = private(path)
    info = root.stat()
    require(stat.S_ISDIR(info.st_mode) and info.st_uid == os.getuid()
            and stat.S_IMODE(info.st_mode) == 0o700, "private_root_permissions")
    for name in ("refs", "opening"):
        p = root / name
        require(not p.is_symlink(), "linked_private_folder")
    return root


def opening_refs(root):
    return opening_pair.References(*(read_image(root / "refs" / (name + ".png"))
                                     for name in ("title", "pause")))


class OwnedOpeningWindow(Window):
    """Retain the #51 focused Xvfb guard and require the supplied client PID."""

    def __init__(self, display, xid, depth, role, pid, *, exact_focus=False):
        self.expected_pid = pid
        self.exact_focus = exact_focus
        super().__init__(display, xid, depth, role)

    def check(self):
        root_focus = super().check()
        require(not root_focus or not self.exact_focus, "wrong_focus")
        require(self.command("getwindowpid", str(self.xid)) == str(self.expected_pid),
                "wrong_window_owner")
        return root_focus


def capture(root, role, env=os.environ, *, window_factory=OwnedOpeningWindow,
            capture_fn=opening_pair.capture):
    if env.get("SR_PRIVATE_OPENING_APPROVED") != "1":
        # Only a guard against accidental invocation; actual authorization
        # must precede this command and cannot be proven by an env variable.
        return {"status": "NOT_RUN", "first": "private_capture_not_enabled"}
    require(role in ROLES, "bad_role")
    root = private_root(root)
    display = env.get("DISPLAY", "")
    authority = Path(env["XAUTHORITY"])
    info = authority.lstat()
    require(authority.is_absolute() and stat.S_ISREG(info.st_mode)
            and info.st_uid == os.getuid() and not (info.st_mode & 0o077),
            "invalid_xauthority")
    require(re.fullmatch(r"[1-9][0-9]{0,9}", env.get("SR_OPENING_OWNER_PID", ""))
            and re.fullmatch(r"(?:0x[0-9a-fA-F]{1,8}|[1-9][0-9]{0,9})",
                             env.get("SR_OPENING_WINDOW", "")), "unbound_window")
    refs = opening_refs(root)
    project = Path(env["SR_OPENING_PORT_PROJECT"]) if role == "port" else None
    out = root / "opening"
    out.mkdir(mode=0o700, exist_ok=True)
    require(not (out / role).exists() and not (out / role).is_symlink(), "role_already_recorded")
    window = window_factory(display, int(env["SR_OPENING_WINDOW"], 0),
                            16 if role == "original" else 24, role,
                            int(env["SR_OPENING_OWNER_PID"]))
    # Existing capture checks independently calibrated Title before click,
    # and performs exactly one down/up at START, no retries.
    capture_fn(window, role, refs, out / role, project=project)
    return {"status": "RECORDED_PRIVATE_VISUAL", "side": role}


# Existing classifiers intentionally try strong visual witnesses. A sampling
# miss is not proof that the underlying game never displayed the phase.
UNOBSERVED = {"preroll.rain_missing", "preroll.wait_missing",
              "preroll.title_fade_missing", "preroll.wait_exit_missing",
              *(f"{stage}.{status}" for stage in opening_pair.STAGES
                for status in ("missing", "too_short"))}
KNOWN = UNOBSERVED | {"rain.static", "wrong_order", "letter.calendar", "same_run",
                      "replayed_opening", "wrong_input", "clock_gap", "clock_duration",
                      "linked_capture", "linked_wait_reference", "invalid_wait_atlas",
                      "unbound_wait", "missing_wait_references", "changed_frame",
                      "not_title", "bad_run", "port.unverified_environment"}
DIFFERENCES = {"rain.top", "rain.bottom", "rain.static", "wrong_order", "letter.calendar"} | {
    f"{stage}.{kind}" for stage in opening_pair.STAGES for kind in ("art", "timing")
}


def sanitized(result, scope):
    code = result.get("first")
    if code not in KNOWN | DIFFERENCES:
        code = next((x for x in result.get("differences", []) if x in DIFFERENCES), "invalid_evidence")
    base = {"scope": scope, "first": code}
    if result.get("side") in ROLES:
        base["side"] = result["side"]
    status = result.get("status")
    if status == "PASS":
        return {"scope": scope, "status": "OBSERVED_VISUAL_PASS"}
    if status == "NOT_RUN" or (status == "FAIL" and code in UNOBSERVED):
        return {**base, "status": "NOT_RUN"}
    if status == "FAIL" and code in DIFFERENCES:
        return {**base, "status": "OBSERVED_VISUAL_DIFFERENCE"}
    return {**base, "status": "ENVIRONMENT_BLOCKED"}


def compare(root):
    root = private_root(root)
    scope = "sampled_opening_visual_checkpoints"
    for role in ROLES:
        p = root / "opening" / role
        require(not p.is_symlink(), "linked_capture")
        manifest = p / "manifest.json"
        require(not manifest.is_symlink(), "linked_capture")
        if not p.is_dir() or not manifest.is_file():
            return {"status": "NOT_RUN", "side": role, "first": "missing_capture",
                    "scope": scope}
    for name in ("title", "pause", "wait", "wait_atlas"):
        p = root / "refs" / (name + ".png")
        require(not p.is_symlink(), "linked_wait_reference")
        if not p.is_file():
            return {"status": "NOT_RUN", "first": "missing_wait_references", "scope": scope}
    refs = opening_refs(root)
    opening = sanitized(opening_pair.compare(root / "opening", refs), scope)
    # Validate the longer original opening before trusting a port-only failure
    # in preroll, which otherwise stops reading once it confirms rain.
    if opening["status"] == "ENVIRONMENT_BLOCKED":
        return opening
    early = sanitized(opening_preroll.compare_bound(root / "opening", root / "refs"), scope)
    if early["status"] != "OBSERVED_VISUAL_PASS":
        return early
    if opening["status"] != "OBSERVED_VISUAL_PASS":
        return opening
    return {"status": "OBSERVED_VISUAL_PASS", "scope": scope,
            "checkpoints": ["title", "loading", "rain", "letter", "visible_first_pause"],
            "vm_wait": "NOT_RUN", "audio": "NOT_RUN"}


def main(argv=None, env=os.environ):
    argv = sys.argv[1:] if argv is None else argv
    result = {"status": "NOT_RUN", "first": "usage_or_missing_private_root"}
    try:
        if env.get("SR_PRIVATE_PAIR_ROOT"):
            root = Path(env["SR_PRIVATE_PAIR_ROOT"])
            if argv == ["compare"]:
                result = compare(root)
            elif len(argv) == 2 and argv[0] == "capture" and argv[1] in ROLES:
                result = capture(root, argv[1], env)
    except (OSError, ValueError, TypeError, KeyError, IndexError, RuntimeError,
            RecursionError, subprocess.SubprocessError) as exc:
        message = str(exc)
        # Never export private exception paths, xdotool arguments, stdout,
        # arbitrary exception strings, frame bytes/hashes or manifests.
        result = {"status": "ENVIRONMENT_BLOCKED",
                  "first": message if message in KNOWN else "capture_or_evidence_environment"}
    print(json.dumps(result, allow_nan=False))
    return {"RECORDED_PRIVATE_VISUAL": 0, "OBSERVED_VISUAL_PASS": 0,
            "OBSERVED_VISUAL_DIFFERENCE": 1}.get(result["status"], 2)


if __name__ == "__main__":
    raise SystemExit(main())
