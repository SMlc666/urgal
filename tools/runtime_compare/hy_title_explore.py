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

from capture_hy_inline import TITLE_TIMEOUT, WAIT_TIMEOUT, owned_hy_child, verified_runtime
from compare import Refused, explore, load_profile
from native.hy_sr_dispatch import FINGERPRINT
from native.hy_sr_title_pointer import (PAIR, SUPPORTED_ACTIONS, live_poll, read_title_offer,
                                        run_title_action)
from run_hy_port_authored_smoke import ROOT, invoke, isolated_env
from title_channel import HY_AUTHORED_ADAPTER, scene_state, start_hy_authored_title_port

LEFT = {"adapter": "hy_original_title", "fingerprint": FINGERPRINT}
REFUSALS = frozenset({
    "inline_title_offer_changed", "inline_title_offer_unavailable", "inline_title_action_unsupported",
    "inline_title_action_window_unverified", "inline_title_action_arm_refused",
    "inline_title_action_pointer_refused", "inline_title_action_native_unverified",
})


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
    def __init__(self, live, header, diagnostics, progress, *, timeout=TITLE_TIMEOUT):
        self.header = header
        self.api = live.ui.exports_sync
        self.live, self.diagnostics, self.progress = live, diagnostics, progress
        self.bound = self._offer(timeout)
        if self.bound is None:
            raise Refused("explore_unobserved_frontier")
        self.diagnostics["title_candidates"] = list(self.bound["controls"])
        # An observed candidate is not a code-bound ability to consume it.
        self.actions = {name: partial(self._action, name) for name in SUPPORTED_ACTIONS}
        self.diagnostics["unsupported_in_scope"] = [
            name for name in self.bound["controls"] if name not in self.actions]
        self.spent = False

    def _alive(self):
        return not (self.live.overflow.is_set() or self.live.detached.is_set() or not self.live.inbox.empty())

    def _offer(self, timeout):
        try:
            return live_poll(lambda: read_title_offer(self.api), timeout, self._alive)
        except Exception as exc:
            raise Refused("explore_view") from exc

    def observe(self):
        # Revalidate the same *live* offer generation. A semantic ABA cannot
        # cause this child to arm a newly allocated same-looking title.
        if self.spent or self._offer(1.5) != self.bound:
            raise Refused("explore_view")
        return {"state": scene_state("title"), "enabled": list(self.bound["controls"]),
                "terminal": False}

    def _action(self, name):
        if self.spent or name not in self.bound["controls"] or name not in self.actions:
            raise Refused("explore_action_receipt")
        self.observe()
        self.spent = True
        try:
            got, why = run_title_action(self.live.pid, self.api, name, 1.5, WAIT_TIMEOUT,
                                        self._alive, self.progress, expected_offer=self.bound["id"])
        except Exception:
            got, why = None, None
        if (type(got) is dict and got.keys() == {"status", "action", "selector_ready", "host_attributed"}
                and got["status"] == "native_observed" and got["action"] == name
                and type(got["selector_ready"]) is bool and got["host_attributed"] is False):
            self.diagnostics["action"] = dict(got)
        else:
            self.diagnostics["action"] = {"status": "unverified", "action": name,
                "reason": why if type(why) is str and why in REFUSALS else "native_action_unavailable"}

        # Native semantic observation does not certify which host input was
        # consumed or a complete comparable delivered window. Do not invent
        # an action.accepted row, drive the right child, or call this a pass.
        raise Refused("explore_action_receipt")


@contextmanager
def start_hy_original_title(game, profile, diagnostics, progress):
    if profile.get("left") != LEFT:
        raise Refused("unsupported_fingerprint")
    diagnostics["owned_close_completed"] = False
    try:
        device, cwd, exe, already_exited = verified_runtime(game, progress=progress)
        with owned_hy_child(device, cwd, exe, already_exited, progress=progress,
                            ui_only=True, pointer_title=True) as live:
            yield OriginalTitle(live, {"schema": 1, **LEFT, "status": "ready"}, diagnostics, progress)
        diagnostics["owned_close_completed"] = True
    except Refused:
        raise
    except Exception as exc:
        raise Refused("adapter_unavailable") from exc


def outcome(game, godot, run, codec, *, root=ROOT):
    temp = Path(os.environ["RUNNER_TEMP"]).resolve(strict=True)
    installed = root / "native/bin/windows/urgal_native.dll"
    if (run.parent != temp or game != run / "game"
            or godot != run / "godot/Godot_v4.7-stable_win64_console.exe"
            or codec != run / "urgal-native/Release/urgal_native.dll" or installed.exists()):
        raise Refused("adapter_unavailable")
    # The caller already restored the exact encrypted archive and used the
    # original verified full stage; the native factory re-pins EXE and INI.
    env = isolated_env(run, "title-explore-bootstrap")
    code, receipt = invoke(["git", "rev-parse", "HEAD^{tree}"], root, run, env, timeout=10, capture=True)
    if code or invoke(["git", "diff", "--quiet", "HEAD", "--"], root, run, env, timeout=10)[0]:
        raise Refused("unsupported_fingerprint")
    tree = receipt.strip().decode("ascii", errors="replace")
    profile = title_profile(tree)
    import_argv = [str(godot), "--headless", "--audio-driver", "Dummy", "--path", str(root),
                   "--editor", "--import", "--quit"]
    if (invoke([sys.executable, str(root / "tools/prepare_entis_player.py")],
               root, run, env, timeout=55)[0]
            or invoke(import_argv, root, run, env, timeout=120)[0]):
        raise Refused("adapter_unavailable")
    installed.parent.mkdir(parents=True, exist_ok=True)
    diagnostic = {"title_candidates": [], "unsupported_in_scope": [], "action": None,
                  "owned_close_completed": False}

    def progress(phase):
        # Only code-defined capture lifecycle labels come through here.
        print("HY_TITLE_EXPLORER_PHASE=" + phase, file=sys.stderr, flush=True)

    try:
        shutil.copyfile(codec, installed)
        report = explore(profile, partial(start_hy_original_title, game, profile, diagnostic, progress),
                         partial(start_hy_authored_title_port, godot, profile, game,
                                 port_tree=tree, project=root), max_edges=1, max_depth=1)
    finally:
        installed.unlink(missing_ok=True)
    return {"comparison": report, "native": diagnostic}, smoke_exit(report, diagnostic)


def smoke_exit(report, diagnostic):
    # 3 means native observation plus an intentional comparison refusal,
    # never a paired pass or a cleanup/readiness failure masked as evidence.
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
    try:
        result, code = outcome(*(getattr(args, name).resolve(strict=True)
                                 for name in ("game", "godot", "run", "codec")))
    except (OSError, KeyError, Refused, ValueError, subprocess.SubprocessError):
        result, code = {"comparison": {"status": "not_run", "first": {"kind": "smoke_unavailable"}}}, 2
    print(json.dumps(result, separators=(",", ":")), flush=True)
    # The dedicated Windows CLI owns and has closed its capture sessions;
    # Frida native provider shutdown is not a game cleanup witness.
    if os.name == "nt":
        os._exit(code)
    return code


if __name__ == "__main__":
    raise SystemExit(main())
