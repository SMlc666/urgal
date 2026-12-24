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
from compare import (EXPLORE_REASONS, Refused, _discovery_view, _header, _read_action_trace,
                     _state_key, explore, load_profile)
from native.hy_sr_dispatch import FINGERPRINT
from native.hy_sr_title_pointer import (PAIR, SUPPORTED_ACTIONS, ClosedOfferWaiter, TitleOfferChanged,
                                        TitleOfferHostDeadline, read_title_arm_audit, read_title_offer_audit,
                                        run_title_action, wait_closed_title_offer, wait_closed_title_selector)
from native.hy_sr_ui_pump import PROGRESS as PUMP_PROGRESS
from native.windows_game_input import observe_owned_window
from run_hy_port_authored_smoke import ROOT, invoke, isolated_env
from title_channel import (HY_AUTHORED_ADAPTER, HY_POINTER_ADAPTER, HY_STATES, accepted_action, scene_state,
                           start_hy_authored_title_port, start_hy_authored_pointer_port)

LEFT = {"adapter": "hy_original_title", "fingerprint": FINGERPRINT}
REFUSALS = frozenset({
    "inline_title_offer_changed", "inline_title_offer_unavailable", "inline_title_offer_host_deadline",
    "inline_title_action_unsupported",
    "inline_title_action_window_unverified", "inline_title_action_arm_refused", "inline_title_action_arm_timeout",
    "inline_title_action_pointer_refused", "inline_title_action_native_unverified",
})

WINDOW_STATES = frozenset({"dialog", "foreground_expected", "background_expected",
                           "foreground_other", "background_other", "hidden", "unknown", "absent"})
PORT_CLEANUP_PHASES = frozenset({"port_close", "port_process_cleanup", "port_temp_cleanup",
                                 "port_child_exit", "port_save_scope"})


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


def title_profile(tree, *, retained=False):
    if type(tree) is not str or re.fullmatch(r"[0-9a-f]{40}", tree) is None:
        raise Refused("unsupported_fingerprint")
    fields = {"scene": "str", "selection": "str"} if retained else {"scene": "str"}
    raw = {"schema": 1, "id": ("hy_authored_title_native_observation_retained" if retained
                               else "hy_authored_title_native_observation"),
           "left": LEFT, "right": {"adapter": HY_POINTER_ADAPTER if retained else HY_AUTHORED_ADAPTER,
                                  "fingerprint": tree},
           "events": {"scene.ready": {"fields": fields},
                      "action.accepted": {"fields": {"name": "str"}}},
           "route": [{"expect": "scene.ready"}]}  # Required v1 shape; explore never drives this.
    return load_profile(BytesIO(json.dumps(raw).encode("ascii")))


class OriginalTitle:
    def __init__(self, live, header, diagnostics, progress, *, timeout=TITLE_TIMEOUT, offers=None,
                 semantic_followup=None):
        self.header = header
        self.offers = offers if offers is not None else ClosedOfferWaiter()
        self.api = live.ui.exports_sync
        self.live, self.diagnostics, self.progress = live, diagnostics, progress
        self.semantic_followup = semantic_followup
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
        state = scene_state("title")
        if self.semantic_followup is not None:
            state["fields"]["selection"] = "none"  # Title has no song selection.
        return {"state": state, "enabled": list(self.bound["controls"]), "terminal": False}

    def reobserve_selector(self):
        if not self.spent or not self._alive():
            return False
        try:
            return (wait_closed_title_selector(self.api, self.bound["id"], self._alive, waiter=self.offers)
                    and observe_owned_window(self.live.pid, size=(640, 480)) == "foreground_expected"
                    and self._alive())
        except Exception:
            return False  # Owned teardown must reap any timed-out RPC before publication.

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

        # This separate observational callback runs with both actual
        # processes still owned. It never produces left action.accepted.
        if self.semantic_followup is not None:
            self.semantic_followup(self, self.diagnostics["action"])
        raise Refused("explore_action_receipt")


@contextmanager
def start_hy_original_title(game, profile, diagnostics, progress, *, semantic_followup=None):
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
                                  diagnostics, progress, offers=offers, semantic_followup=semantic_followup)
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


def _native_semantic_destination(action):
    """Only a closed exact Free Play callback plus separately ready selector.

    This is a semantic observation, not a receipt for the host's gesture.
    The native-only path has no sampled release FIFO identity.
    """
    if type(action) is not dict or action.get("action") != "free_play":
        return None
    audit = action.get("pointer_audit")
    native = audit.get("native") if type(audit) is dict else None
    fields = {"status", "release", "callback", "selector", "empty_closes", "close_pending"}
    if (type(native) is not dict or native.get("close_pending") is not False
            or type(native.get("empty_closes")) is not int or not 0 <= native["empty_closes"] <= 255):
        return None
    signs = (native.get("status"), native.get("release"), native.get("callback"), native.get("selector"))
    if (set(action) == {"status", "action", "selector_ready", "host_attributed", "pointer_audit"}
            and action["status"] == "native_observed" and action["host_attributed"] is False
            and action["selector_ready"] is True and set(native) == fields
            and signs == ("selector_ready", "observed", "returned", "ready")):
        return "closed_native_release_callback"
    only = native.get("native_only")
    if (set(action) == {"status", "action", "reason", "pointer_audit"}
            and action["status"] == "unverified" and action["reason"] == "inline_title_action_native_unverified"
            and set(native) == fields | {"native_only"} and native["empty_closes"] > 0
            and signs == ("refused", "callback_outside", "outside_scoped", "not_attempted")
            and type(only) is dict and set(only) == {"callback", "selector", "host_attributed"}
            and only["callback"] == "same_empty_pump_returned" and only["selector"] == "ready"
            and only["host_attributed"] is False):
        return "same_empty_pump_callback"
    return None


def _observe_semantic_destination(profile, port, diagnostics, action, progress, *, original=None):
    source = _native_semantic_destination(action)
    retained = original is not None
    if (source is None or (not retained and diagnostics.get("owned_close_completed") is not True)
            or diagnostics.get("original_cleanup_failure") or diagnostics.get("original_failure")
            or diagnostics.get("title_candidates") != PAIR):
        return None
    result = {"status": "port_unverified", "action": "free_play",
              "original": {"native_observation": source, "scene": "song_select",
                           "host_attributed": False, "catalog_complete": False},
              "strict_comparison": "not_run", "render_comparison": "not_run"}
    if retained:
        result["lifecycle"] = "retained_pair"
        result["original"]["selector_revalidated"] = False
        if not original.reobserve_selector():
            return {**result, "status": "original_unverified", "reason": "selector_before"}
    phase = "port_offer"
    try:
        # Same parked right child from the matching inspected title. The
        # retained lane also has the original alive and freshly reobserved.
        state = scene_state("title")
        if retained:
            state["fields"]["selection"] = "none"
        expected_view = (_state_key(state), tuple(sorted(PAIR)), False)
        if retained:
            expected_view += (False,)
        view = _discovery_view(profile, port, include_catalog=retained)
        if (_header(profile, "right", port.header) != "ready" or view != expected_view
                or not callable(port.actions.get("free_play"))):
            raise Refused("explore_view")
        phase = "port_action"
        progress("port_semantic_action")
        rows = _read_action_trace(profile, "right", port.actions["free_play"])
        if len(rows) != 2 or rows[0] != accepted_action("free_play"):
            raise Refused("explore_action_receipt")
        scene = rows[-1]["fields"].get("scene")
        phase = "port_settlement"
        after = _discovery_view(profile, port, include_catalog=retained)
        if scene not in HY_STATES or _state_key(rows[-1]) != after[0]:
            raise Refused("explore_settlement")
        if retained:
            if after[2:] != (False, False) or port.history != ["free_play"] or rows[-1]["t_us"] != 0:
                raise Refused("explore_settlement")
        elif rows[-1] != scene_state(scene) or after != (_state_key(rows[-1]), (), True):
            raise Refused("explore_settlement")
        progress("port_semantic_ready")
        result["port"] = {"action_accepted": True, "scene": scene,
                          "cpu_settled": True, "catalog_complete": False}
        if retained:
            # Both processes still exist at this point. Do not substitute
            # the already latched native result for a new closed UI pump.
            if not original.reobserve_selector():
                return {**result, "status": "original_unverified", "reason": "selector_after"}
            result["original"]["selector_revalidated"] = True
            phase = "port_revalidate"
            if _discovery_view(profile, port, include_catalog=True) != after:
                raise Refused("explore_settlement")
        result["status"] = ("same_semantic_destination" if scene == result["original"]["scene"]
                            else "different_semantic_destination")
    except Exception:
        # Fixed diagnostic label only. A missing or unsealed port response
        # is unknown, not evidence of a different destination.
        result["reason"] = phase
    return result


def _retained_followup(profile, diagnostics, pair, progress, original, action):
    if "advisory" not in pair and "port" in pair:
        pair["advisory"] = _observe_semantic_destination(
            profile, pair["port"], diagnostics, action, progress, original=original)


@contextmanager
def _observed_port(godot, profile, game, *, port_tree, project, diagnostics, progress,
                   semantic_observation=False, retained=None):
    phase = "port_validate"
    body_error = None
    prior_action = diagnostics.get("action")
    advisory = None
    if semantic_observation or retained is not None:
        diagnostics.pop("semantic_observation", None)
    if retained is not None:
        retained.clear()

    def advance(step):
        nonlocal phase
        phase = step
        progress(step)

    try:
        factory = start_hy_authored_pointer_port if retained is not None else start_hy_authored_title_port
        with factory(godot, profile, game, port_tree=port_tree, project=project, progress=advance) as port:
            if retained is not None:
                retained["port"] = port
            try:
                yield port
                # The strict explorer has already refused the left action.
                # In this right-first scope the left owner has closed; never
                # use an older attempt's observation or a historical log.
                current_action = diagnostics.get("action")
                if retained is not None:
                    if diagnostics.get("owned_close_completed") is True and not diagnostics.get("original_cleanup_failure"):
                        advisory = retained.get("advisory")
                elif semantic_observation and current_action is not prior_action:
                    advisory = _observe_semantic_destination(profile, port, diagnostics, current_action, advance)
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
        if advisory is not None and (retained is None or port._closed is True):
            diagnostics["semantic_observation"] = advisory  # right owner closed as well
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
    finally:
        if retained is not None:
            retained.clear()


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
        profile = title_profile(tree, retained=True)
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
        pair = {}
        report = explore(profile, partial(start_hy_original_title, game, profile, diagnostic, progress,
                                 semantic_followup=partial(_retained_followup, profile, diagnostic, pair, progress)),
                         partial(_observed_port, godot, profile, game, port_tree=tree, project=root,
                                 diagnostics=diagnostic, progress=progress, retained=pair),
                         max_edges=1, max_depth=1, prepare_right_first=True, continuous=True)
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
