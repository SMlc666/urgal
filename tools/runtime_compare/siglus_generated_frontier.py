"""Port-only Siglus frontier with the existing owned scheduler and wire."""
from contextlib import contextmanager
from pathlib import Path
from tempfile import TemporaryDirectory
import subprocess

from compare import load_profile
from owned_explorer_pipe import (
    _check, OwnedPort, OWNED_CONTINUATION_ACTIONS, start_owned_port, walk_owned_actions,
)
from title_channel import PROJECT

FLAG = "--generated-siglus-frontier-v1"
PREFIX = b"SIGLUS_GENERATED_FRONTIER_V1 "
SCRIPT = "tools/runtime_compare/drivers/siglus_generated_frontier.gd"
CODES = {"advance_key": b"K", "advance_pointer": b"P"}
PHASES = ("first_wait", "second_wait", "scope_end")
FRAME_LAYER = "siglus_submitted_cpu_frame"
AUDIO_LAYER = "godot_software_stereo_bus_mix"
MODES = frozenset(("siglus_explore", "siglus_explore_short", "siglus_explore_silent"))


def _state(value):
    _check(type(value) is dict and set(value) == {"scene"} and value["scene"] in PHASES)
    return {"event": "scene.ready", "t_us": 0, "fields": value}


def _allowed(state):
    return set(CODES) if state["scene"] != "scope_end" else set()


def _accept(action, rows):
    return (action in CODES and [row["event"] for row in rows] in
            (["frame.submitted"], ["frame.submitted", "audio.cue"]))


def _window_rows(state, visual, audio):
    _check(type(visual) is dict and set(visual) == {"status", "mixed_us", "settled_us"}
           and visual["status"] == "observed")
    first, settled = visual["mixed_us"], visual["settled_us"]
    _check(type(first) is int and type(settled) is int and 0 < first < settled <= 5_000_000)
    _check(type(audio) is dict and set(audio) == {"status", "cue"} and audio["status"] == "observed"
           and type(audio["cue"]) is bool)
    rows = [{"event": "frame.submitted", "t_us": first,
             "fields": {"layer": FRAME_LAYER, "phase": state["fields"]["scene"]}}]
    if audio["cue"]:
        # No audio onset timestamp is inferred from this closed PCM prefix.
        rows.append({"event": "audio.cue", "t_us": settled, "fields": {"cue": "wait_exit", "layer": AUDIO_LAYER}})
    return (*rows, {**state, "t_us": settled})


class SiglusPort(OwnedPort):
    def _media_fields(self, action):
        return set() if action is None else {"visual", "audio"}

    def _window(self, state, row, action, media):
        if action is None:
            _check(state["fields"] == {"scene": "first_wait"} and set(self.enabled) == set(CODES))
            self.action_evidence = []
            return (state,)
        _check(set(self.enabled) == _allowed(state["fields"]))
        window = _window_rows(state, row["visual"], row["audio"])
        self.action_evidence.append({"action": action, "events": [event["event"] for event in window[:-1]]})
        return window


@contextmanager
def _generated_port(godot, generator, profile, mode, *, negative_stale_canvas=False):
    _check(mode in MODES)
    with TemporaryDirectory(prefix="urgal-siglus-generated-frontier-") as root:
        game = Path(root) / "game"
        subprocess.run([str(generator), "--engine", mode, "--out", str(game)],
                       check=True, timeout=10, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        launch = [f"--game-dir={game}"]
        if negative_stale_canvas:
            launch.append("--negative-stale-canvas")
        with start_owned_port(godot, PROJECT, SCRIPT, FLAG, launch,
                              {"schema": 1, **profile["right"], "status": "ready"},
                              PREFIX, CODES, _state, session_factory=SiglusPort,
                              action_limit=OWNED_CONTINUATION_ACTIONS) as port:
            yield port
        _check(port._closed)  # A parsed prefix alone is not a result.


def frontier_profile():
    path = PROJECT / "tools/runtime_compare/profiles/siglus_generated_frontier.json"
    with path.open("rb") as stream:
        return load_profile(stream)


def walk_siglus_frontier(godot, generator, mode, *, prefer_once=None):
    """Discover a generated port prefix; never instantiate an original or a model."""
    profile = frontier_profile()
    with _generated_port(godot, generator, profile, mode) as port:
        states, reason = walk_owned_actions(
            profile, port, {"scene": "first_wait"}, _allowed,
            preferred_action=prefer_once, prefer_once=prefer_once is not None,
            accept_intermediate=_accept,
        )
    _check(reason == "actions_unverified" and states[-1] == {"scene": "scope_end"})
    return {"status": "generated_port_only", "states": [row["scene"] for row in states],
            "windows": port.action_evidence, "frontier": "generated_scope_end"}
