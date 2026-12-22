"""Observe a bounded authored Hy title lane through the existing explorer."""
import argparse
from contextlib import contextmanager
from functools import partial
from io import BytesIO
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys

from capture_hy_inline import (TITLE_TIMEOUT, WAIT_TIMEOUT, NativeLaunchRefused, owned_hy_child,
                               verified_runtime)
from compare import EXPLORE_REASONS, Refused, explore, load_profile
from native.hy_sr_dispatch import FINGERPRINT
from native.hy_sr_title_pointer import (SUPPORTED_ACTIONS, ClosedOfferWaiter, TitleOfferChanged,
                                        TitleOfferHostDeadline, read_title_arm_audit, read_title_offer_audit,
                                        run_title_action, wait_closed_title_offer)
from native.hy_sr_ui_pump import PROGRESS as PUMP_PROGRESS
from native.windows_game_input import observe_owned_window
from run_hy_port_authored_smoke import ROOT, invoke, isolated_env
from title_channel import HY_AUTHORED_ADAPTER, scene_state, start_hy_authored_title_port

LEFT = {"adapter": "hy_original_title", "fingerprint": FINGERPRINT}
REFUSALS = frozenset({
    "inline_title_offer_changed", "inline_title_offer_unavailable", "inline_title_offer_host_deadline",
    "inline_title_action_unsupported",
    "inline_title_action_window_unverified", "inline_title_action_arm_refused", "inline_title_action_arm_timeout",
    "inline_title_action_pointer_refused", "inline_title_action_native_unverified",
})

WINDOW_STATES = frozenset({"dialog", "foreground_expected", "background_expected",
                           "foreground_other", "background_other", "hidden", "unknown", "absent"})
PORT_CLEANUP_PHASES = frozenset({"port_close", "port_process_cleanup", "port_temp_cleanup"})


FAILURE_REASONS = EXPLORE_REASONS | frozenset({
    "native_host_unavailable", "unsupported_native_build", "inline_dependency_unavailable",
    "inline_site_unavailable", "scope_unverified", "prepare_nonzero", "import_nonzero",
})
EXCEPTION_KINDS = (
    (Refused, "refused"), (NativeLaunchRefused, "native_launch_refused"),
    (subprocess.TimeoutExpired, "process_timeout"), (subprocess.SubprocessError, "process_error"),
    (FileNotFoundError, "file_not_found"), (PermissionError, "permission_error"),
    (BrokenPipeError, "broken_pipe"), (TimeoutError, "os_timeout"), (OSError, "os_error"),
    (KeyError, "key_error"), (ValueError, "value_error"),
)


def _failure(phase, error=None, reason=None):
    # Never print exception text, names from a child, paths, or process output.
    if reason is None:
        candidate = error.args[0] if isinstance(error, (Refused, NativeLaunchRefused)) and error.args else None
        reason = (candidate if type(candidate) is str and candidate in FAILURE_REASONS else
                  "sharing_violation" if getattr(error, "winerror", None) == 32 else "unavailable")
    kind = (None if error is None else
            next((label for cls, label in EXCEPTION_KINDS if isinstance(error, cls)), "unexpected"))
    return {"phase": phase, "reason": reason, "exception": kind}


def title_profile(tree):
    if type(tree) is not str or re.fullmatch(r"[0-9a-f]{40}", tree) is None:
        raise Refused("unsupported_fingerprint")
    raw = {"schema": 1, "id": "hy_authored_title_native_observation",
           "left": LEFT, "right": {"adapter": HY_AUTHORED_ADAPTER, "fingerprint": tree},
           "events": {"scene.ready": {"fields": {"scene": "str"}},
                      "action.accepted": {"fields": {"name": "str"}}},
           "route": [{"expect": "scene.ready"}]}  # Required v1 shape; explore never drives this.
    return load_profile(BytesIO(json.dumps(raw).encode("ascii")))


class OriginalTitle:
    def __init__(self, live, header, diagnostics, progress, *, timeout=TITLE_TIMEOUT, offers=None):
        self.header = header
        self.offers = offers if offers is not None else ClosedOfferWaiter()
        self.api = live.ui.exports_sync
        self.live, self.diagnostics, self.progress = live, diagnostics, progress
        self.bound = self._offer(timeout, "original_offer")
        if self.bound is None:
            self._offer_failure("original_offer", self._no_offer_reason())
            raise Refused("explore_unobserved_frontier")
        self.diagnostics["title_candidates"] = list(self.bound["controls"])
        self.progress("title_offer_ready")
        # An observed candidate is not a code-bound ability to consume it.
        self.actions = {name: partial(self._action, name) for name in SUPPORTED_ACTIONS}
        self.diagnostics["unsupported_in_scope"] = [
            name for name in self.bound["controls"] if name not in self.actions]
        self.spent = False

    def _alive(self):
        return not (self.live.overflow.is_set() or self.live.detached.is_set() or not self.live.inbox.empty())

    def _no_offer_reason(self):
        return ("offer_overflow" if self.live.overflow.is_set() else
                "offer_detached" if self.live.detached.is_set() else
                "offer_unexpected_message" if not self.live.inbox.empty() else "offer_timeout")

    def _offer_failure(self, phase, reason, error=None):
        failure = _failure(phase, error, reason)
        if reason == "offer_timeout":
            try:
                pump = self.api.progress()
                if type(pump) is str and pump in PUMP_PROGRESS:
                    failure["pump"] = pump
            except Exception:
                pass
        if phase == "original_revalidate":
            if reason == "offer_timeout":
                try:
                    failure["offer_audit"] = read_title_offer_audit(self.api)
                except Exception:
                    failure["offer_audit"] = "unavailable"
            # Independent snapshot only, never a condition or a claimed cause
            # of the refusal. The usual foreground check is still at input.
            try:
                window = observe_owned_window(self.live.pid, size=(640, 480))
                if type(window) is str and window in WINDOW_STATES:
                    failure["window"] = window
            except Exception:
                pass
        self.diagnostics["original_failure"] = failure

    def _offer(self, timeout, phase):
        try:
            expected = self.bound["id"] if phase == "original_revalidate" else None
            return wait_closed_title_offer(self.api, timeout, self._alive, waiter=self.offers, expected=expected)
        except TitleOfferHostDeadline:
            # Do not issue another RPC while the abandoned one is pending.
            self._offer_failure(phase, "offer_host_deadline")
            raise Refused("explore_view" if expected is not None else "explore_unobserved_frontier") from None
        except TitleOfferChanged:
            self._offer_failure(phase, "offer_changed")
            raise Refused("explore_view") from None
        except Exception as exc:
            self._offer_failure(phase, "offer_rpc", exc)
            raise Refused("explore_view") from exc

    def observe(self):
        # Revalidate the same *live* offer generation. A semantic ABA cannot
        # cause this child to arm a newly allocated same-looking title.
        phase = "original_revalidate"
        if self.spent:
            self._offer_failure(phase, "offer_spent")
            raise Refused("explore_view")
        current = self._offer(1.5, phase)
        if current != self.bound:
            self._offer_failure(phase, self._no_offer_reason() if current is None else "offer_changed")
            raise Refused("explore_view")
        self.progress("title_revalidated")
        return {"state": scene_state("title"), "enabled": list(self.bound["controls"]),
                "terminal": False}

    def _action(self, name):
        if self.spent or name not in self.bound["controls"] or name not in self.actions:
            raise Refused("explore_action_receipt")
        self.observe()
        self.spent = True
        pointer_audit = {}
        try:
            got, why = run_title_action(self.live.pid, self.api, name, 1.5, WAIT_TIMEOUT,
                                        self._alive, self.progress, expected_offer=self.bound["id"],
                                        closed_offers=self.offers, pointer_audit=pointer_audit)
        except Exception:
            got, why = None, None
        if (type(got) is dict and got.keys() == {"status", "action", "selector_ready", "host_attributed"}
                and got["status"] == "native_observed" and got["action"] == name
                and type(got["selector_ready"]) is bool and got["host_attributed"] is False):
            self.diagnostics["action"] = dict(got)
        else:
            self.diagnostics["action"] = {"status": "unverified", "action": name,
                "reason": why if type(why) is str and why in REFUSALS else "native_action_unavailable"}
            if self.diagnostics["action"]["reason"] == "inline_title_action_arm_refused":
                try:
                    self.diagnostics["action"]["arm_audit"] = read_title_arm_audit(self.api)
                except Exception:
                    self.diagnostics["action"]["arm_audit"] = "unavailable"
        if pointer_audit and ("native" in pointer_audit or self.diagnostics["action"].get("reason") in {
                "inline_title_action_pointer_refused", "inline_title_action_native_unverified",
                "native_action_unavailable"}):
            self.diagnostics["action"]["pointer_audit"] = pointer_audit

        # Native semantic observation does not certify which host input was
        # consumed or a complete comparable delivered window. Do not invent
        # an action.accepted row, drive the right child, or call this a pass.
        raise Refused("explore_action_receipt")


@contextmanager
def start_hy_original_title(game, profile, diagnostics, progress):
    if profile.get("left") != LEFT:
        raise Refused("unsupported_fingerprint")
    diagnostics["owned_close_completed"] = False
    phase, stopping = "original_verify", False
    offers = ClosedOfferWaiter()

    def lifecycle(step):
        nonlocal phase, stopping
        if step == "stop_child":
            stopping = True
        elif step == "closed":
            diagnostics["owned_close_completed"] = True
        if not stopping:
            phase = "original_" + step
        progress(step)

    try:
        device, cwd, exe, already_exited = verified_runtime(game, progress=lifecycle)
        with owned_hy_child(device, cwd, exe, already_exited, progress=lifecycle,
                            ui_only=True, pointer_title=True) as live:
            phase = "original_offer"
            title = OriginalTitle(live, {"schema": 1, **LEFT, "status": "ready"},
                                  diagnostics, progress, offers=offers)
            phase = "original_use"
            yield title
        diagnostics["owned_close_completed"] = True
    except Exception as exc:
        if stopping and not diagnostics["owned_close_completed"]:
            diagnostics["original_cleanup_failure"] = _failure("original_close", exc)
        elif phase != "original_use":
            diagnostics.setdefault("original_failure", _failure(phase, exc))
        if isinstance(exc, Refused) or (phase == "original_use" and diagnostics["owned_close_completed"]):
            raise
        raise Refused("adapter_unavailable") from exc
    finally:
        if not offers.reap_after_close():
            diagnostics["owned_close_completed"] = False
            diagnostics["original_cleanup_failure"] = _failure(
                "original_close", reason="offer_rpc_waiter_unreleased")


@contextmanager
def _observed_port(godot, profile, game, *, port_tree, project, diagnostics, progress):
    phase = "port_validate"
    body_error = None

    def advance(step):
        nonlocal phase
        phase = step
        progress(step)

    try:
        with start_hy_authored_title_port(godot, profile, game, port_tree=port_tree,
                                          project=project, progress=advance) as port:
            try:
                yield port
            except Exception as exc:
                body_error = exc
                # The child is parked at the authenticated offer. Request its
                # existing normal non-action shutdown even on left refusal.
                # Normal wrapper exit waits for its Godot child to exit too.
                advance("port_abort_close")
                try:
                    port.close()
                except Exception as close_error:
                    diagnostics["port_abort_close_failure"] = _failure(phase, close_error)
                else:
                    progress("port_abort_closed")
                raise
    except Exception as exc:
        if body_error is not None:
            if exc is not body_error:
                # A forced process/temporary-directory cleanup may also fail.
                # Record it without overwriting the actual compare refusal.
                diagnostics["port_failure"] = _failure(phase, exc)
                raise body_error from None
            raise
        diagnostics["port_failure"] = _failure(phase, exc)
        if isinstance(exc, Refused):
            raise
        raise Refused("adapter_unavailable") from exc


def outcome(game, godot, run, codec, *, root=ROOT):
    installed = root / "native/bin/windows/urgal_native.dll"
    diagnostic = {"title_candidates": [], "unsupported_in_scope": [], "action": None,
                  "owned_close_completed": False}
    failure, cleanup_failure = None, None
    report, code = {"status": "not_run", "first": {"kind": "smoke_unavailable"}}, 2
    install_attempted = False
    phase = "bootstrap_paths"

    def progress(label):
        # Only code-defined capture lifecycle labels come through here.
        print("HY_TITLE_EXPLORER_PHASE=" + label, file=sys.stderr, flush=True)

    try:
        game, godot, run, codec = (path.resolve(strict=True) for path in (game, godot, run, codec))
        temp = Path(os.environ["RUNNER_TEMP"]).resolve(strict=True)
        if (run.parent != temp or game != run / "game"
                or godot != run / "godot/Godot_v4.7-stable_win64_console.exe"
                or codec != run / "urgal-native/Release/urgal_native.dll" or installed.exists()):
            raise Refused("scope_unverified")
        # The caller restored the exact archive; the native factory re-pins EXE and INI.
        phase = "bootstrap_env"
        env = isolated_env(run, "title-explore-bootstrap")
        phase = "bootstrap_tree"
        code, receipt = invoke(["git", "rev-parse", "HEAD^{tree}"], root, run, env, timeout=10, capture=True)
        if code or invoke(["git", "diff", "--quiet", "HEAD", "--"], root, run, env, timeout=10)[0]:
            raise Refused("unsupported_fingerprint")
        tree = receipt.strip().decode("ascii", errors="replace")
        profile = title_profile(tree)
        phase = "bootstrap_prepare"
        if invoke([sys.executable, str(root / "tools/prepare_entis_player.py")],
                  root, run, env, timeout=55)[0]:
            raise Refused("prepare_nonzero")
        phase = "bootstrap_import"
        if invoke([str(godot), "--headless", "--audio-driver", "Dummy", "--path", str(root),
                   "--editor", "--import", "--quit"], root, run, env, timeout=120)[0]:
            raise Refused("import_nonzero")
        phase = "bootstrap_codec"
        installed.parent.mkdir(parents=True, exist_ok=True)
        install_attempted = True
        shutil.copyfile(codec, installed)
        phase = "explore"
        report = explore(profile, partial(start_hy_original_title, game, profile, diagnostic, progress),
                         partial(_observed_port, godot, profile, game, port_tree=tree, project=root,
                                 diagnostics=diagnostic, progress=progress), max_edges=1, max_depth=1,
                         prepare_right_first=True)
        code = smoke_exit(report, diagnostic)
    except Exception as exc:
        failure = _failure(phase, exc)
    finally:
        if install_attempted:
            try:
                installed.unlink(missing_ok=True)
            except OSError as exc:
                cleanup_failure = _failure("codec_cleanup", exc)

    # Preserve the explorer's report and native evidence even if a later
    # owned cleanup refuses. The process exit still fails closed.
    if failure or cleanup_failure:
        code = 2
    result = {"comparison": report, "native": diagnostic}
    if failure:
        result["failure"] = failure
    if cleanup_failure:
        result["cleanup_failure"] = cleanup_failure
    return result, code


def smoke_exit(report, diagnostic):
    # 3 means native observation plus an intentional comparison refusal,
    # never a paired pass or a cleanup/readiness failure masked as evidence.
    if (diagnostic.get("original_cleanup_failure") or diagnostic.get("port_abort_close_failure")
            or (diagnostic.get("port_failure") or {}).get("phase") in PORT_CLEANUP_PHASES):
        return 2
    if report["status"] == "diff":
        return 1
    action = diagnostic["action"]
    deliberate_refusal = {"path": ("free_play",), "status": "not_run",
                          "first": {"kind": "explore_action_receipt", "side": "left"}}
    return (3 if diagnostic["owned_close_completed"] and action and action["status"] == "native_observed"
            and action["selector_ready"] and deliberate_refusal in report["results"] else 2)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for name in ("game", "godot", "run", "codec"):
        parser.add_argument(name, type=Path)
    args = parser.parse_args()
    result, code = outcome(*(getattr(args, name) for name in ("game", "godot", "run", "codec")))
    print(json.dumps(result, separators=(",", ":")), flush=True)
    # The dedicated Windows CLI owns and has closed its capture sessions;
    # Frida native provider shutdown is not a game cleanup witness.
    if os.name == "nt":
        os._exit(code)
    return code


if __name__ == "__main__":
    raise SystemExit(main())
