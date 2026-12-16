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
import time

import opening_pair
import opening_preroll
from option_pair import ROLES, Window, private, read_image, require
import wine_virtual_desktop as vd


ORIGINAL_TITLE_READINESS = "original.title_readiness_unverified"
ORIGINAL_TITLE_REFERENCE = "original.title_reference_mismatch"
ORIGINAL_TITLE_NEUTRAL = "original.title_seal_not_neutral"
ORIGINAL_TITLE_EXACT_REF = "original.title_exact_neutral_reference_mismatch"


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


class VirtualOpeningWindow(OwnedOpeningWindow):
    """One exact SR.exe child; the desktop is ancestry, never the receiver."""

    def __init__(self, display, xid, depth, role, pid, *, desktop_binding=None):
        from native_input_trace import owned_root_xid
        require((depth, role) == (16, "original"), vd.NO_CHILD)
        self._release_pending = False
        self._check_after_release = False
        self._prepared = False
        self._armed = False
        super().__init__(display, xid, depth, role, pid, exact_focus=True)
        root = owned_root_xid(self.env)
        self.desktop_binding = root, vd.verify_parent(xid, root, self.env)
        require(desktop_binding is None or self.desktop_binding == desktop_binding, vd.NO_CHILD)

    def _verify_ancestry(self):
        root, parent = self.desktop_binding
        require(vd.verify_parent(self.xid, root, self.env) == parent, vd.NO_CHILD)

    def check(self):
        root_focus = super().check()
        if self._check_after_release:
            self._check_after_release = False
            self._verify_ancestry()
        return root_focus

    def verify_input_boundary(self):
        self.check()
        self._verify_ancestry()

    def command(self, *args):
        if args[0] == "mousemove":
            require(args[1:] in (("639", "479"), tuple(map(str, opening_pair.START))), vd.NO_CHILD)
            self.verify_input_boundary()
        elif args[0] == "mousedown":
            require(args == ("mousedown", "1") and not self._release_pending, vd.NO_CHILD)
            self.verify_input_boundary()
            # A command error cannot prove XTest did not put Button1 down.
            self._release_pending = True
        elif args[0] == "mouseup":
            require(args == ("mouseup", "1"), vd.NO_CHILD)
            if not self._release_pending:
                return ""  # Failed the pre-down guard; no state to release.
            self._release_pending = False
            # Release is cleanup on the same private X server even after focus
            # loss. No slow boundary queries inside the timed hold.
            result = super().command(*args)
            self._check_after_release = True
            return result
        else:
            require(args[0] in ("getdisplaygeometry", "getwindowfocus",
                                "getwindowgeometry", "getwindowpid"), vd.NO_CHILD)
        return super().command(*args)

    def prepare_start(self):
        import native_opening_calibration as cal
        self.command("mousemove", "639", "479")
        self._title_deadline = time.monotonic() + cal.TITLE_READY_SECONDS
        cal.observe_title(self, lambda: None, deadline=self._title_deadline)
        self._prepared = True

    def require_neutral_title(self, image):
        import native_opening_calibration as cal
        require(cal.sr_accept.classify(image)[0] == "neutral", ORIGINAL_TITLE_NEUTRAL)

    def acquire_fresh_title(self, read, check_reference, *, now=time.monotonic, sleep=time.sleep):
        require(self._prepared, vd.NO_CHILD)
        # Keep the one fresh attempt even if readiness consumed the budget.
        # Only additional observations are bounded by the original deadline.
        first, saw_exact_mismatch = True, False
        while first or now() < self._title_deadline:
            first = False
            image, ns = read()
            reference_error = None
            try:
                check_reference(image)
            except ValueError as err:
                if str(err) != "not_title":
                    raise
                reference_error = str(err)
            try:
                self.require_neutral_title(image)
            except ValueError as err:
                if str(err) != ORIGINAL_TITLE_NEUTRAL:
                    raise
                last = reference_error or ORIGINAL_TITLE_NEUTRAL
            else:
                if reference_error is None:
                    return image, ns
                saw_exact_mismatch = True
                last = reference_error
            remaining = self._title_deadline - now()
            if remaining <= 0:
                break
            sleep(min(.10, remaining))
        raise ValueError(ORIGINAL_TITLE_EXACT_REF if saw_exact_mismatch else last)

    def prepare_press(self, stamp):
        import native_opening_calibration as cal
        require(self._prepared, vd.NO_CHILD)
        self._prepared = False
        try:
            frame = cal.observe_start_hover(self, lambda: None, stamp=stamp)
        except cal.CalibrationError as exc:
            if str(exc) == "native_start_hover_unverified":
                raise ValueError("original.start_hover_unverified") from None
            raise
        self._armed = True
        return frame

    def click(self, point):
        import native_opening_calibration as cal
        require(self._armed and point == opening_pair.START, vd.NO_CHILD)
        self._armed = False
        cal.press_verified_start(self)


class PairedPortOpeningWindow(OwnedOpeningWindow):
    def prepare_press(self, stamp):
        require(self.role == "port", "wrong_input")
        self.check()
        self.command("mousemove", *map(str, opening_pair.START))
        self.check()
        frame = self.grab()
        event = (frame, stamp())
        self._armed = True
        return event

    def click(self, point):
        import native_opening_calibration as cal
        require(self.role == "port" and getattr(self, "_armed", False)
                and point == opening_pair.START, "wrong_input")
        self._armed = False
        cal.press_verified_start(self)


def prepare_port_title(window, refs, *, now=time.monotonic, sleep=time.sleep):
    window.check()
    window.command("mousemove", "639", "479")
    deadline = now() + 8
    consecutive = 0
    while now() < deadline:
        window.check()
        try:
            refs.check_title(window.grab().convert("RGB"))
        except ValueError as exc:
            if str(exc) != "not_title":
                raise
            consecutive = 0
        else:
            consecutive += 1
            if consecutive == 2:
                return
        sleep(.10)
    raise ValueError("port.not_title")


def capture(root, role, env=os.environ, *, window_factory=OwnedOpeningWindow,
            virtual_factory=VirtualOpeningWindow, paired_port_factory=PairedPortOpeningWindow,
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
    binding = (env.get("SR_OPENING_VIRTUAL_ROOT"), env.get("SR_OPENING_VIRTUAL_PARENT"))
    virtual_pair = env.get("SR_OPENING_VIRTUAL_PAIR")
    require(virtual_pair in (None, "1"), vd.NO_CHILD)
    seal = {}
    if virtual_pair == "1" and role == "original":
        require(all(re.fullmatch(r"[1-9][0-9]{0,9}", value or "")
                    and int(value) <= 0xFFFFFFFF for value in binding), vd.NO_CHILD)
        window = virtual_factory(display, int(env["SR_OPENING_WINDOW"], 0), 16, role,
                                 int(env["SR_OPENING_OWNER_PID"]),
                                 desktop_binding=tuple(map(int, binding)))
        try:
            window.prepare_start()
        except ValueError as exc:
            if str(exc) == "native_title_unverified":
                raise ValueError(ORIGINAL_TITLE_READINESS) from None
            raise
        seal.update(seal_guard=window.verify_input_boundary,
                    title_guard=window.require_neutral_title,
                    acquire_title=window.acquire_fresh_title)
    else:
        require(not any(value is not None for value in binding), vd.NO_CHILD)
        factory = paired_port_factory if virtual_pair == "1" else window_factory
        window = factory(display, int(env["SR_OPENING_WINDOW"], 0),
                         16 if role == "original" else 24, role,
                         int(env["SR_OPENING_OWNER_PID"]))
    if virtual_pair == "1":
        if role == "port":
            prepare_port_title(window, refs)
        seal["prepare_press"] = window.prepare_press
    # Readiness never substitutes for the fresh, hashed, timed title frame.
    # The capture performs exactly one down/up at START, no retries.
    try:
        capture_fn(window, role, refs, out / role, project=project, **seal)
    except ValueError as exc:
        if virtual_pair == "1" and str(exc) == "not_title":
            raise ValueError(ORIGINAL_TITLE_REFERENCE if role == "original" else "port.not_title") from None
        raise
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
                      "not_title", "original.not_title", "port.not_title",
                      ORIGINAL_TITLE_READINESS, ORIGINAL_TITLE_REFERENCE, ORIGINAL_TITLE_NEUTRAL,
                      ORIGINAL_TITLE_EXACT_REF, "bad_run", "port.unverified_environment", "wrong_focus",
                      "wrong_window_owner", "window_moved", "native_title_unverified",
                      "native_start_hover_unverified", "native_calibration_start_hover_unverified",
                      "original.start_hover_unverified", "prepare_press_invalid",
                      "prepare_press_clock", "prepare_press_title"} | vd.TERMINALS
DIFFERENCES = {"rain.top", "rain.bottom", "rain.static", "wrong_order", "letter.calendar"} | {
    f"{stage}.{kind}" for stage in opening_pair.STAGES for kind in ("art", "timing")
}


# Comparison-only diagnostics, not visual verdicts. The fixed map may
# describe evidence rejected after successful capture, never raw exceptions.
COMPARE_EVIDENCE_FAILURES = {
    "pause.lost": "pause_lost",
    "bad_manifest": "bad_manifest",
    "bad_length": "bad_length",
    "bad_frame": "bad_frame",
    "bad_capture": "bad_capture",
    "invalid_image_file": "invalid_image_file",
    "invalid_image_format": "invalid_image_format",
    "transparent_reference": "transparent_reference",
    "wrong_geometry": "wrong_geometry",
}
COMPARE_EVIDENCE_CURSORS = {
    f"compare.{side}.{label}"
    for side in (*ROLES, "undefined_side")
    for label in COMPARE_EVIDENCE_FAILURES.values()
}


def sanitized(result, scope):
    code = result.get("first")
    side = result.get("side")
    status = result.get("status")
    if (status in ("FAIL", "ENVIRONMENT_BLOCKED") and isinstance(code, str)
            and code in COMPARE_EVIDENCE_FAILURES):
        role = side if side in ROLES else "undefined_side"
        return {"scope": scope, "status": "ENVIRONMENT_BLOCKED",
                "first": f"compare.{role}.{COMPARE_EVIDENCE_FAILURES[code]}"}
    if not isinstance(code, str) or code not in KNOWN | DIFFERENCES:
        code = next((x for x in result.get("differences", [])
                     if isinstance(x, str) and x in DIFFERENCES), "invalid_evidence")
    base = {"scope": scope, "first": code}
    if side in ROLES:
        base["side"] = side
    if status == "PASS":
        return {"scope": scope, "status": "OBSERVED_VISUAL_PASS"}
    if status == "NOT_RUN" or (status == "FAIL" and code in UNOBSERVED):
        return {**base, "status": "NOT_RUN"}
    if status == "FAIL" and code in DIFFERENCES:
        return {**base, "status": "OBSERVED_VISUAL_DIFFERENCE"}
    return {**base, "status": "ENVIRONMENT_BLOCKED"}


def compare(root, *, virtual_pair=False, rain_control=False):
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
    version = {"manifest_version": 2} if virtual_pair else {}
    opening = sanitized(opening_pair.compare(root / "opening", refs, first_wait_only=True, **version), scope)
    # Validate the longer original opening before trusting a port-only failure
    # in preroll, which otherwise stops reading once it confirms rain.
    if opening["status"] == "ENVIRONMENT_BLOCKED":
        return opening
    early = sanitized(opening_preroll.compare_bound(root / "opening", root / "refs", **version), scope)
    if early["status"] != "OBSERVED_VISUAL_PASS":
        return early
    if opening["status"] != "OBSERVED_VISUAL_PASS":
        return opening
    result = {"status": "OBSERVED_VISUAL_PASS", "scope": scope,
              "checkpoints": ["title", "loading", "rain", "letter", "visible_first_pause"],
              "vm_wait": "NOT_RUN", "audio": "NOT_RUN"}
    if rain_control:
        from opening_rain_control import detect
        result["rain_control"] = detect(root / "opening" / "port", refs, **version)
    return result


def main(argv=None, env=os.environ):
    argv = sys.argv[1:] if argv is None else argv
    result = {"status": "NOT_RUN", "first": "usage_or_missing_private_root"}
    try:
        if env.get("SR_PRIVATE_PAIR_ROOT"):
            root = Path(env["SR_PRIVATE_PAIR_ROOT"])
            if argv == ["compare"]:
                mode = env.get("SR_OPENING_VIRTUAL_PAIR")
                require(mode in (None, "1"), "bad_run")
                control = env.get("SR_OPENING_RAIN_REPLAY")
                require(control in (None, "1") and (control is None or mode == "1"), "bad_run")
                result = (compare(root, virtual_pair=True, **({"rain_control": True} if control else {}))
                          if mode == "1" else compare(root))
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
