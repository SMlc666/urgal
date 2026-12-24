"""Port-only Siglus frontier with the existing owned scheduler and wire."""
from contextlib import contextmanager
from functools import partial
from pathlib import Path
from tempfile import TemporaryDirectory
import subprocess
import struct
import wave

from canvas_phase_window import phase_action_rows
from compare import load_profile
from owned_explorer_pipe import (
    _check, _IncompleteMedia, OwnedPort, OWNED_CONTINUATION_ACTIONS, start_owned_port, walk_owned_actions,
)
from title_channel import PROJECT, _stream

FLAG = "--generated-siglus-frontier-v1"
PREFIX = b"SIGLUS_GENERATED_FRONTIER_V1 "
NATIVE_FLAG = "--generated-siglus-native-frontier-v1"
NATIVE_PREFIX = b"SIGLUS_NATIVE_GENERATED_FRONTIER_V1 "
NATIVE_MODES = ("siglus_observe_inputs", "siglus_observe_inputs_short")
SELBTN_FLAG = "--generated-siglus-selbtn-frontier-v1"
SELBTN_PREFIX = b"SIGLUS_SELBTN_GENERATED_FRONTIER_V1 "
SELBTN_MODES = ("siglus_selbtn", "siglus_selbtn_late", "siglus_selbtn_wrong_index",
                "siglus_selbtn_continuous", "siglus_selbtn_continuous_single")
NATIVE_BITS = {"advance_key": 1, "advance_pointer": 2}
SCRIPT = "tools/runtime_compare/drivers/siglus_generated_frontier.gd"
CODES = {"advance_key": b"K", "advance_pointer": b"P"}
SELBTN_CODES = {**CODES, **{f"select_choice_{slot}": bytes([code])
                          for slot, code in enumerate(b"0123456789abcdef")}}
PHASES = ("first_wait", "second_wait", "scope_end")
FRAME_LAYER = "siglus_submitted_cpu_frame"
AUDIO_LAYER = "godot_software_stereo_bus_mix"
MODES = frozenset(("siglus_explore", "siglus_explore_short", "siglus_explore_silent"))
PHASE_MODES = ("siglus_explore_wipe", "siglus_explore_cut")
_WIPE_RAMPS = tuple(f"ramp_{i}" for i in range(1, 6))
_WIPE_WINDOW = {
    "boundary": "cpu_canvas_submit", "scope": "siglus_generated_wipe", "channel": "wipe",
    "phases": ("first_wait", *_WIPE_RAMPS, "second_wait", "scope_end"), "max_gap_us": 300_000,
}


def _state(value):
    _check(type(value) is dict and set(value) == {"scene"} and value["scene"] in PHASES)
    return {"event": "scene.ready", "t_us": 0, "fields": value}


def _native_state(value):
    _check(type(value) is dict and set(value) == {"scene", "wait_sequence", "offer_mask"})
    seq, mask = value["wait_sequence"], value["offer_mask"]
    _check(type(seq) is int and 0 <= seq <= 2**53-1 and type(mask) is int and 0 <= mask <= 3)
    _check((value["scene"] == "hard_decide" and seq > 0) or
           (value["scene"] == "scope_unobserved" and seq == mask == 0))
    return {"event": "scene.ready", "t_us": 0, "fields": value}


def _native_allowed(fields):
    _native_state(fields)
    return {name for name, bit in NATIVE_BITS.items() if fields["offer_mask"] & bit}


def _selection_state(value):
    _check(type(value) is dict and set(value) == {"scene", "wait_sequence", "offer_mask", "choice_slots"})
    slots = value["choice_slots"]
    _check(type(slots) is str and len(slots) <= 48)
    if value["scene"] == "native_selbtn":
        seq = value["wait_sequence"]
        _check(type(seq) is int and 0 < seq <= 2**53-1 and type(value["offer_mask"]) is int
               and value["offer_mask"] == 0)
        parsed = slots.split(",") if slots else []
        _check(all(token in tuple(map(str, range(16))) for token in parsed)
               and parsed == sorted(set(parsed), key=int))
    else:
        _check(slots == "")
        _native_state({k: v for k, v in value.items() if k != "choice_slots"})
    return {"event": "scene.ready", "t_us": 0, "fields": value}


def _selection_allowed(fields):
    _selection_state(fields)
    if fields["scene"] == "native_selbtn":
        return {f"select_choice_{slot}" for slot in fields["choice_slots"].split(",") if slot}
    return _native_allowed({k: v for k, v in fields.items() if k != "choice_slots"})


def _selection_accept(action, rows):
    return (action in SELBTN_CODES and [row["event"] for row in rows] in
            (["frame.submitted"], ["frame.submitted", "audio.cue"]))


def _allowed(state):
    return set(CODES) if state["scene"] != "scope_end" else set()


def _accept(action, rows):
    return (action in CODES and [row["event"] for row in rows] in
            (["frame.submitted"], ["frame.submitted", "audio.cue"]))


def _window_rows(state, visual, audio, *, level_bands=False):
    _check(type(visual) is dict and set(visual) == {"status", "mixed_us", "settled_us"}
           and visual["status"] == "observed")
    first, settled = visual["mixed_us"], visual["settled_us"]
    _check(type(first) is int and type(settled) is int and 0 < first < settled <= 5_000_000)
    fields = {"status", "cue", "level_band"} if level_bands else {"status", "cue"}
    if level_bands and type(audio) is dict and set(audio) == {"status", "reason"} and audio["status"] == "incomplete":
        _check(type(audio["reason"]) is str and audio["reason"] in ("capture_gap", "source_unavailable", "unverified"))
        raise _IncompleteMedia("adapter_unavailable")  # Verified close only; no false quiet event.
    _check(type(audio) is dict and set(audio) == fields and audio["status"] == "observed"
           and type(audio["cue"]) is bool)
    if level_bands:
        _check(type(audio["level_band"]) is str and audio["level_band"] in (("nominal", "louder") if audio["cue"] else ("quiet",)))
    rows = [{"event": "frame.submitted", "t_us": first,
             "fields": {"layer": FRAME_LAYER, "phase": state["fields"]["scene"]}}]
    if audio["cue"]:
        # No audio onset timestamp is inferred from this closed PCM prefix.
        payload = {"cue": "wait_exit", "layer": AUDIO_LAYER}
        if level_bands:
            payload["level_band"] = audio["level_band"]
        rows.append({"event": "audio.cue", "t_us": settled, "fields": payload})
    return (*rows, {**state, "t_us": settled})


class SiglusPort(OwnedPort):
    def __init__(self, *args, level_bands=False, **kwargs):
        self._level_bands = level_bands
        super().__init__(*args, **kwargs)

    def _media_fields(self, action):
        return set() if action is None else {"visual", "audio"}

    def _window(self, state, row, action, media):
        if action is None:
            _check(state["fields"] == {"scene": "first_wait"} and set(self.enabled) == set(CODES))
            self.action_evidence = []
            return (state,)
        _check(set(self.enabled) == _allowed(state["fields"]))
        window = _window_rows(state, row["visual"], row["audio"], level_bands=self._level_bands)
        self.action_evidence.append({"action": action, "events": [event["event"] for event in window[:-1]]})
        return window


class SiglusNativePort(SiglusPort):
    def _window(self, state, row, action, media):
        fields = state["fields"]
        _check(set(self.enabled) == _native_allowed(fields))
        if action is None:
            _check(fields["scene"] == "hard_decide")
            self._previous = dict(fields)
            self.action_evidence = []
            return (state,)
        _check(action in _native_allowed(self._previous) and
               (fields["scene"] == "scope_unobserved" or
                fields["wait_sequence"] > self._previous["wait_sequence"]))
        window = _window_rows(state, row["visual"], row["audio"])
        self._previous = dict(fields)
        self.action_evidence.append({"action": action, "events": [event["event"] for event in window[:-1]]})
        return window


class SiglusSelbtnPort(SiglusPort):
    def _bind_selection_choices(self, fields):
        # The same raw slot can be offered by a different native selector.
        # Bind only selection handlers, after a validated parked reply.
        lease = fields["scene"], fields["wait_sequence"], len(self.history)
        for name in self.codes:
            if name not in CODES:
                self.actions[name] = partial(self._leased_selection_choice, name, lease)

    @contextmanager
    def _leased_selection_choice(self, name, lease):
        fields = self.state["fields"]
        _check(lease[0] == "native_selbtn" and
               (fields["scene"], fields["wait_sequence"], len(self.history)) == lease)
        with self.act(name) as window:
            yield window

    def _window(self, state, row, action, media):
        fields = state["fields"]
        _check(set(self.enabled) == _selection_allowed(fields))
        if action is None:
            _check(fields["scene"] == "native_selbtn")
            self._previous = dict(fields)
            self.action_evidence = []
            self._bind_selection_choices(fields)
            return (state,)
        previous = self._previous
        _check(action in _selection_allowed(previous))
        if previous["scene"] == "native_selbtn":
            # Selector and hard-wait IDs are distinct typed domains. Never
            # compare their numeric generations or assert terminal on unknown.
            _check(action.startswith("select_choice_") and
                   (fields["scene"] == "hard_decide" or
                    (fields["scene"] == "native_selbtn" and fields["wait_sequence"] > previous["wait_sequence"])))
        else:
            _check(fields["scene"] in ("scope_unobserved", "native_selbtn") or
                   (fields["scene"] == "hard_decide" and fields["wait_sequence"] > previous["wait_sequence"]))
        window = _window_rows(state, row["visual"], row["audio"])
        self._previous = dict(fields)
        self.action_evidence.append({"action": action, "events": [event["event"] for event in window[:-1]]})
        self._bind_selection_choices(fields)
        return window


class SiglusPhasePort(SiglusPort):
    def _media_fields(self, action):
        return set() if action is None else {"post_action"}

    def _window(self, state, row, action, media):
        if action is None:
            self.phase_receipts = []
            self.phase_start = state["fields"]
            return super()._window(state, row, action, media)
        _check(set(self.enabled) == _allowed(state["fields"]))
        rows, reason = phase_action_rows(row["post_action"], **_WIPE_WINDOW)
        _check(reason != "invalid")
        self.phase_receipts.append((rows, reason, state))
        if reason:
            raise _IncompleteMedia("adapter_unavailable")
        target = state["fields"]["scene"]
        _check(len(rows) >= 3 and rows[0]["fields"]["phase"] == self.phase_start["scene"]
               and rows[-2]["fields"]["phase"] == rows[-1]["fields"]["phase"] == target
               and all(event["fields"]["phase"] in _WIPE_RAMPS for event in rows[1:-2]))
        self.phase_start = state["fields"]
        terminal = {"event": "frame.submitted", "t_us": rows[-2]["t_us"],
                    "fields": {"layer": FRAME_LAYER, "phase": target}}
        # Endpoints are separate from real intermediate events, so an observed
        # cut is missing phases, not a wrong endpoint. No wall timing compared.
        return (*rows[1:-2], terminal, {**state, "t_us": rows[-1]["t_us"]})


def _generated_wave_level(game, gain):
    """Alter only the independently generated test tone, never actual game assets."""
    path = game / "wav/urgal-explore-tone.wav"
    with wave.open(str(path), "rb") as src:
        params = src.getparams()
        pcm = src.readframes(params.nframes)
    _check((params.nchannels, params.sampwidth, params.framerate, params.nframes) == (2, 2, 48000, 1536)
           and len(pcm) == params.nframes * 4)
    samples = [int(v[0] * gain) for v in struct.iter_unpack("<h", pcm)]
    _check(all(-32768 <= v <= 32767 for v in samples))
    with wave.open(str(path), "wb") as dst:
        dst.setparams(params)
        dst.writeframes(struct.pack(f"<{len(samples)}h", *samples))


@contextmanager
def _generated_port(godot, generator, profile, mode, *, negative_stale_canvas=False, phase_gap=False,
                    level_bands=False, tone_gain=1.0, negative_muted_source=False):
    phase = mode in PHASE_MODES
    native = mode in NATIVE_MODES
    selection = mode in SELBTN_MODES
    native_identity = native_frontier_profile()["right"]
    selection_identity = selbtn_frontier_profile()["right"]
    _check((profile["right"] == native_identity) == native and
           (profile["right"] == selection_identity) == selection)
    _check((mode in MODES or phase or native or selection) and not ((native or selection) and (phase_gap or level_bands)) and type(level_bands) is bool
           and not (phase and (negative_stale_canvas or level_bands))
           and (not phase_gap or mode == "siglus_explore_wipe")
           and (tone_gain == 1.0 or level_bands and mode == "siglus_explore" and tone_gain in (1.5, 2.0))
           and (not negative_muted_source or (level_bands or native or selection) and not negative_stale_canvas))
    cue_fields = {"cue": "str", "layer": "str"}
    if level_bands:
        cue_fields["level_band"] = "str"
    _check(profile["events"]["audio.cue"]["fields"] == cue_fields)
    with TemporaryDirectory(prefix="urgal-siglus-generated-frontier-") as root:
        game = Path(root) / "game"
        subprocess.run([str(generator), "--engine", mode, "--out", str(game)],
                       check=True, timeout=10, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        if tone_gain != 1.0:
            _generated_wave_level(game, tone_gain)
        launch = [f"--game-dir={game}"]
        if phase:
            launch.append("--wipe-capture-gap" if phase_gap else "--wipe-phases")
        if level_bands:
            launch.append("--owned-audio-level")
        if negative_muted_source:
            launch.append("--negative-muted-source")
        if negative_stale_canvas:
            launch.append("--negative-stale-canvas")
        flag = SELBTN_FLAG if selection else NATIVE_FLAG if native else FLAG
        prefix = SELBTN_PREFIX if selection else NATIVE_PREFIX if native else PREFIX
        codes = SELBTN_CODES if selection else CODES
        state = _selection_state if selection else _native_state if native else _state
        port_type = (SiglusSelbtnPort if selection else SiglusNativePort if native else SiglusPhasePort if phase
                     else partial(SiglusPort, level_bands=level_bands))
        with start_owned_port(godot, PROJECT, SCRIPT, flag, launch,
                              {"schema": 1, **profile["right"], "status": "ready"},
                              prefix, codes, state, session_factory=port_type,
                              action_limit=OWNED_CONTINUATION_ACTIONS) as port:
            yield port
        _check(port._closed)  # A parsed prefix alone is not a result.


def frontier_profile(*, level_bands=False):
    path = PROJECT / "tools/runtime_compare/profiles/siglus_generated_frontier.json"
    with path.open("rb") as stream:
        profile = load_profile(stream)
    if not level_bands:
        return profile
    right = {**profile["right"], "fingerprint": "siglus-fixture-wait-ring-level-v1"}
    events = {**profile["events"], "audio.cue": {"fields": {**profile["events"]["audio.cue"]["fields"], "level_band": "str"}}}
    return load_profile(_stream({**profile, "id": "siglus_generated_frontier_level_v1", "right": right, "events": events}))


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


def native_frontier_profile():
    profile = frontier_profile()
    return load_profile(_stream({**profile, "id": "siglus_native_generated_frontier_v1",
        "right": {"adapter": "siglus_native_generated_owned_port", "fingerprint": "siglus-native-hard-waits-v1"},
        "events": {**profile["events"], "scene.ready": {"fields":
            {"scene": "str", "wait_sequence": "int", "offer_mask": "int"}}}}))


def walk_siglus_native_frontier(godot, generator, mode, *, prefer_once=None):
    _check(mode in NATIVE_MODES)
    profile = native_frontier_profile()
    with _generated_port(godot, generator, profile, mode) as port:
        initial = port.observe()["state"]["fields"]
        states, reason = walk_owned_actions(profile, port, initial, _native_allowed,
            preferred_action=prefer_once, prefer_once=prefer_once is not None,
            accept_intermediate=_accept)
    _check(reason == "actions_unverified")
    return {"status": "generated_port_only", "states": states,
            "windows": port.action_evidence, "frontier": "actions_unverified"}


def selbtn_frontier_profile():
    profile = frontier_profile()
    return load_profile(_stream({**profile, "id": "siglus_selbtn_generated_frontier_v1",
        "right": {"adapter": "siglus_selbtn_generated_owned_port", "fingerprint": "siglus-native-selbtn-v1"},
        "events": {**profile["events"], "scene.ready": {"fields":
            {"scene": "str", "wait_sequence": "int", "offer_mask": "int", "choice_slots": "str"}}}}))


def walk_siglus_selbtn_frontier(godot, generator, *, prefer_once=None, mode="siglus_selbtn"):
    _check(mode in ("siglus_selbtn", "siglus_selbtn_continuous", "siglus_selbtn_continuous_single"))
    profile = selbtn_frontier_profile()
    with _generated_port(godot, generator, profile, mode) as port:
        initial = port.observe()["state"]["fields"]
        states, reason = walk_owned_actions(profile, port, initial, _selection_allowed,
            preferred_action=prefer_once, prefer_once=prefer_once is not None,
            accept_intermediate=_selection_accept)
    _check(reason == "actions_unverified")
    return {"status": "generated_port_only", "states": states,
            "windows": port.action_evidence, "frontier": "actions_unverified"}
