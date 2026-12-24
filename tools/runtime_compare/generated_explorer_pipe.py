"""Asset-free fixtures for the shared owned explorer wire."""
from contextlib import contextmanager
from functools import partial
import os
from pathlib import Path

from canvas_phase_window import phase_action_rows, phase_action_tracks
from closed_audio_cues import audio_cue_rows
from compare import Refused
from hy_owned_rhythm_rows import note_occurrence_rows
from owned_explorer_pipe import OWNED_CONTINUATION_ACTIONS, OwnedPort, _IncompleteMedia, _check, start_owned_port
from title_channel import PROJECT

# Profiles and wire packets cannot select a script, launch option, or code.
_HY_CODES = {"free_play": b"F", "back": b"B", "next": b"N", "exit": b"E"}
_HY_PLAY_CODES = {**_HY_CODES, "play": b"P"}
# Code-bound generated fixture declarations, never received from the child.
_HY_INK_VARIANTS = (17, 18, 19)
_HY_SERIES_COUNTS = {12: 4, 13: 4, 14: 4, 15: 4, 16: 3} | dict.fromkeys(_HY_INK_VARIANTS, 4)
_HY_CHOICE_CODES = {"start": b"S", "advance": b"A", **{f"choose_{i}": bytes([48 + i]) for i in range(4)}}
_ENTIS_CODES = {"config": b"C", "continue": b"L", "cancel_request": b"K"}
_HY_RETURN_CODES = {**_HY_CODES, "album": b"G", "album_exit": b"Q", "album_page_one": b"1", "album_page_two": b"2"}
_VISUAL_LAYERS = {
    "hy_visual": {"free_play": None},
    "entis_visual": {"cancel_request": "entis_native_window_cpu_composite"},
}
# This code-supplied basis is specific to the matched Entis filter-consume
# callback and the subsequent reconciled native-window CPU composite.
# The wire has only bounded relative microseconds, never clock IDs or epochs.
NATIVE_WINDOW_TIMING_BINDING = (
    "visual", "entis_native_window_cpu_composite", "mixed", "entis_typed_filter_consumed_monotonic_us",
)
ENTIS_CUE_EPISODE = ("entis_generated_modal_cues", ("consume",), ("title_choice", "modal_cancel"))
ENTIS_PHASE_WINDOW = {"boundary": NATIVE_WINDOW_TIMING_BINDING[1], "scope": "entis_generated_preview",
                      "channel": "preview", "phases": ("base", "first", "second", "popup"),
                      "max_gap_us": 1_000_000}
HY_RETURN_PHASE_WINDOW = {"boundary": "cpu_canvas_submit", "scope": "hy_generated_album_return",
                          "channel": "return", "phases": ("album", "dim", "loading", "blank", "erase_right",
                                                          "erase_left", "uniform", "title"),
                          "max_gap_us": 1_000_000, "max_samples": 96}
HY_IDLE_ACTOR_WINDOW = {"boundary": "cpu_canvas_submit", "scope": "hy_generated_idle_actor",
                       "channels": {"eye": ("open", "half", "shut"), "feather": ("rest", "first", "second")},
                       "max_gap_us": 1_000_000}
HY_IDLE_WEATHER_WINDOW = {**HY_IDLE_ACTOR_WINDOW, "scope": "hy_generated_idle_weather",
                          "channels": {**HY_IDLE_ACTOR_WINDOW["channels"], "rain": ("dry", "wet"),
                                       "colon": ("off", "on")}}
def _hy_colon_schedule(phase):
    # Authored separator rule: 15 ticks on, 15 off; the owned logical
    # delivery spends exactly two elapsed ticks. No observed-edge fitting.
    states = ["on" if (phase + 2 * d) % 30 < 15 else "off" for d in range(25)]
    edges = tuple(i for i, state in enumerate(states) if i == 0 or state != states[i - 1])
    return tuple(states[i] for i in edges), edges


HY_IDLE_WEATHER_TIMING = {**HY_IDLE_WEATHER_WINDOW, "logical_delivery": {
    "basis": "hy_owned_two_tick_delivery", "through": 24,
    "origins": {"rain": "fresh_masked_bank",
                "colon": {f"wait_2_phase_{p}": _hy_colon_schedule(p) for p in range(12)}},
}}
_PHASE_BINDINGS = {
    "entis_phases": (ENTIS_PHASE_WINDOW, "cancel_request", {"page": "save_shelf"}, None),
    "hy_return_phases": (HY_RETURN_PHASE_WINDOW, "album_exit", {"scene": "album"}, None),
    "hy_idle_actor": (HY_IDLE_ACTOR_WINDOW, "advance", {"scene": "story_wait"}, "hy.actor_idle"),
    "hy_idle_weather": (HY_IDLE_WEATHER_WINDOW, "advance", {"scene": "story_wait"}, "hy.weather_idle"),
    "hy_idle_weather_timing": (HY_IDLE_WEATHER_TIMING, "advance", {"scene": "story_wait"}, "hy.weather_idle"),
}
_AUDIO_CUES = {
    "hy_audio": {"free_play": "activation"},
    "entis_audio": {"config": "title_choice", "continue": "title_choice", "cancel_request": "modal_cancel"},
}
_HY_IDLE_FIXTURE = (b"HY_GENERATED_IDLE_ACTOR_V1 ", "tests/kogado_hy/test_hy_motion_matrix.gd",
                    "--generated-hy-owned-idle-v1", {**_HY_CODES, "start": b"S", "advance": b"A"})
_FIXTURES = {
    "hy": (b"HY_GENERATED_POINTER_V1 ", "tests/kogado_hy/test_hy_launcher.gd", "--generated-hy-owned-pointer-v1",
           _HY_CODES),
    "hy_rhythm_return": (b"HY_GENERATED_RHYTHM_RETURN_V1 ", "tests/kogado_hy/test_hy_launcher.gd",
                         "--generated-hy-owned-rhythm-return-v1", _HY_PLAY_CODES),
    "hy_rhythm_notes": (b"HY_GENERATED_RHYTHM_RETURN_V1 ", "tests/kogado_hy/test_hy_owned_rhythm_occurrences.gd",
                        "--generated-hy-owned-rhythm-return-v1", _HY_PLAY_CODES),
    "hy_choice": (b"HY_GENERATED_CHOICE_V1 ", "tests/kogado_hy/test_hy_launcher.gd",
                  "--generated-hy-owned-choice-v1", _HY_CHOICE_CODES),
    "hy_visual": (b"HY_GENERATED_POINTER_VISUAL_V1 ", "tests/kogado_hy/test_hy_launcher.gd",
                  "--generated-hy-owned-visual-v1", _HY_CODES),
    "hy_idle_actor": _HY_IDLE_FIXTURE,
    "hy_idle_weather": _HY_IDLE_FIXTURE,
    "hy_idle_weather_timing": _HY_IDLE_FIXTURE,
    "hy_return_phases": (b"HY_GENERATED_POINTER_VISUAL_V1 ", "tests/kogado_hy/test_hy_launcher.gd",
                         "--generated-hy-owned-visual-v1", _HY_RETURN_CODES),
    "hy_audio": (b"HY_GENERATED_POINTER_AUDIO_V1 ", "tests/test_hy_owned_action_pcm.gd",
                 "--generated-hy-owned-audio-v1", _HY_CODES),
    "entis": (b"ENTIS_GENERATED_INPUT_V1 ", "tests/test_entis_hosted_player.gd", "--generated-entis-owned-input-v1",
              _ENTIS_CODES),
    "entis_audio": (b"ENTIS_GENERATED_INPUT_AUDIO_V1 ", "tests/test_entis_hosted_player.gd",
                    "--generated-entis-owned-audio-v1", _ENTIS_CODES),
    "entis_cues": (b"ENTIS_GENERATED_INPUT_AUDIO_V1 ", "tests/test_entis_hosted_player.gd",
                   "--generated-entis-owned-audio-v1", _ENTIS_CODES),
    "entis_visual": (b"ENTIS_GENERATED_INPUT_VISUAL_V1 ", "tests/test_entis_hosted_player.gd",
                     "--generated-entis-owned-visual-v1", _ENTIS_CODES),
    "entis_phases": (b"ENTIS_GENERATED_INPUT_VISUAL_V1 ", "tests/test_entis_hosted_player.gd",
                     "--generated-entis-owned-visual-v1", _ENTIS_CODES),
}
GENERATED_GODOT = os.environ.get("URGAL_GENERATED_CHANNEL_GODOT")


def _visual_rows(state, packet, layer=None, packets=None):
    _check(type(packet) is dict)
    if packet.get("status") == "incomplete":
        _check(set(packet) == {"status"} or (layer is not None and set(packet) == {"status", "reason"}
               and type(packet["reason"]) is str
               and packet["reason"] in ("capture_gap", "source_unavailable", "unverified")))
        if packets is not None:
            packets.append(dict(packet))
        if "reason" in packet:
            raise _IncompleteMedia("adapter_unavailable")
        raise Refused("adapter_unavailable")
    _check(set(packet) == {"status", "settled_us", "mixed_us"} and packet["status"] == "observed")
    end, first_mix = packet["settled_us"], packet["mixed_us"]
    _check(type(end) is int and 0 <= end <= 5_000_000
           and (first_mix is None or type(first_mix) is int and 0 <= first_mix <= end)
           and (layer is None or end > 0 and (first_mix is None or 0 < first_mix < end)))
    if packets is not None:
        packets.append(dict(packet))
    settled = {**state, "t_us": end}
    if first_mix is None:
        return (settled,)
    fields = {"phase": "mixed"}
    if layer is not None:
        fields["layer"] = layer  # Only the trusted local adapter names the visual boundary.
    return ({"event": "visual.transition", "t_us": first_mix, "fields": fields}, settled)


def _audio_rows(state, packet, cue="activation", packets=None, *, require_cue=False):
    _check(type(packet) is dict)
    incomplete = packet.get("status") == "incomplete"
    if incomplete:
        _check(set(packet) == {"status", "reason"} and type(packet["reason"]) is str
               and packet["reason"] in ("capture_gap", "source_unavailable", "unverified"))
    else:
        _check(set(packet) == {"status", "cue"} and packet["status"] == "observed"
               and type(packet["cue"]) is bool)
    if packets is not None:
        packets.append(dict(packet))  # Bounded validated diagnostics for fixture assertions.
    if incomplete or (require_cue and not packet["cue"]):
        # Silence can be observed on the candidate, but cannot stand in
        # for the independently authored audible generated reference.
        raise _IncompleteMedia("adapter_unavailable")
    if not packet["cue"]:
        return (state,)
    # Order only. Cue type comes from the local engine/action binding, not the wire.
    return ({"event": "audio.cue", "t_us": 0,
             "fields": {"cue": cue, "layer": "godot_software_stereo_bus_mix"}}, state)


class _GeneratedPort(OwnedPort):
    REQUIRE_AUDIO_CUE = False

    def __init__(self, *args, visual_layers=None, visual_packets=None,
                 audio_cues=None, audio_packets=None, cue_episode=None, phase_window=None,
                 note_occurrences=False, note_packets=None, note_visual=False, partial_note_visual=False,
                 expected_notes=2, allow_note_absence=False, **kwargs):
        self.visual_layers, self.visual_packets = visual_layers, visual_packets
        self.audio_cues, self.audio_packets = audio_cues, audio_packets
        self.cue_episode = cue_episode
        self.note_occurrences, self.note_packets, self.note_visual = note_occurrences, note_packets, note_visual
        self.partial_note_visual, self.expected_notes = partial_note_visual, expected_notes
        self.allow_note_absence = allow_note_absence
        self.phase_window, self.phase_action, self.phase_before, self.phase_event = (
            phase_window or (None, None, {}, None))
        super().__init__(*args, **kwargs)

    def _media_fields(self, action):
        fields = set()
        if (self.note_occurrences and action == "play"
                or self.cue_episode is not None and action in _ENTIS_CODES
                or self.phase_window is not None and action == self.phase_action
                and all(self.state["fields"].get(k) == v for k, v in self.phase_before.items())):
            fields.add("post_action")
        if self.visual_layers is not None and action in self.visual_layers:
            fields.add("visual")
        if self.audio_cues is not None and action in self.audio_cues:
            fields.add("audio")
        return fields

    def media_binding(self, action):
        media = self._media_fields(action)
        if not media:
            return ()
        if media == {"audio"}:
            return ("audio", "godot_software_stereo_bus_mix", self.audio_cues[action])
        if media == {"visual"}:
            return ("visual", self.visual_layers[action] or "hy_selector_cpu_submit", "mixed")
        raise Refused("explore_media_coverage")

    def media_timing_basis(self, action):
        binding = NATIVE_WINDOW_TIMING_BINDING
        return binding[3] if self.media_binding(action) == binding[:3] else None

    def _window(self, state, row, action, media):
        # Each legacy wire kind has its own coverage/time basis. A joined
        # typed occurrence lives inside one post_action, never a silent drop.
        _check(len(media) <= 1)
        if "visual" in media:
            return _visual_rows(state, row["visual"], self.visual_layers[action], self.visual_packets)
        if "audio" in media:
            return _audio_rows(state, row["audio"], self.audio_cues[action], self.audio_packets,
                               require_cue=self.REQUIRE_AUDIO_CUE)
        if "post_action" in media:
            packet = row["post_action"]
            if self.phase_window is not None:
                if self.phase_event is None:
                    rows, reason = phase_action_rows(packet, **self.phase_window)
                else:
                    tracks, reason = phase_action_tracks(packet, **self.phase_window)
                    # A closed post-WAIT episode in action order, not a
                    # timestamp assertion about the click or blink writes.
                    rows = ({"event": self.phase_event, "t_us": 0, "fields": tracks},)
                packets = self.visual_packets
            elif self.note_occurrences:
                rows, reason = note_occurrence_rows(packet, visual=self.note_visual, partial_visual=self.partial_note_visual,
                                                    expected_count=self.expected_notes,
                                                    allow_absence=self.allow_note_absence)
                packets = self.note_packets
            else:
                rows, reason = audio_cue_rows(packet, *self.cue_episode)
                packets = self.audio_packets
            _check(reason != "invalid")
            if packets is not None:
                packets.append(packet)
            if reason is not None:
                raise _IncompleteMedia("adapter_unavailable")
            return (*rows, {**state, "t_us": rows[-1]["t_us"]})
        return super()._window(state, row, action, media)


class _GeneratedHyAudioReferencePort(_GeneratedPort):
    REQUIRE_AUDIO_CUE = True


class _GeneratedHyReturnPort(_GeneratedPort):
    # Only trusted generated return fixtures send up to 96 scalar submit
    # samples. Default record limits and wire schema remain unchanged.
    MAX_RECORD_BYTES = 4096


@contextmanager
def generated_port(fixture, map_state, profile, layout, sessions, *, audio_packets=None, visual_packets=None,
                   note_packets=None, side="right", note_visual=False, partial_note_visual=False):
    _check(type(fixture) is str and fixture in _FIXTURES and type(layout) is int)
    # These generated references admit only their independently known healthy
    # authored layout. The ordinary owned adapter launches each child.
    _check(side == "right" or (side == "left" and (fixture == "hy_rhythm_notes"
           or (fixture, layout) in (("hy_audio", 0), ("hy_idle_actor", 0), ("hy_return_phases", 2),
                                   ("hy_idle_weather", 4), ("hy_idle_weather_timing", 8), ("hy_choice", 3)))))
    _check(type(note_visual) is bool and (not note_visual or fixture == "hy_rhythm_notes")
           and type(partial_note_visual) is bool and (not partial_note_visual or note_visual))
    natural_return = fixture in ("hy_rhythm_return", "hy_rhythm_notes")
    variants = (0, 1, 2, 3) if fixture in _AUDIO_CUES else (range(6) if fixture == "entis_visual" else (0, 1))
    if fixture == "entis_cues":
        variants = range(4, 10)  # New generated identities, not old cue-bit variants.
    elif fixture == "entis_phases":
        variants = range(6, 10)  # Distinct from the legacy first-mixed projection.
    elif fixture == "hy_return_phases":
        variants = range(2, 7)
    elif fixture == "hy_idle_actor":
        variants = range(4)
    elif fixture == "hy_idle_weather":
        variants = range(4, 8)
    elif fixture == "hy_idle_weather_timing":
        variants = range(8, 14)
    elif fixture == "hy_rhythm_notes":
        variants = ((5, 6, 7, 10, 11) if partial_note_visual else range(5, 9)) if note_visual else (0, 1, 2, 3, 4, 9)
        if note_visual and not partial_note_visual and layout in _HY_SERIES_COUNTS:
            variants = (12, 16, 17) if side == "left" else _HY_SERIES_COUNTS
    elif fixture == "hy_rhythm_return":
        variants = range(8)
    elif fixture == "hy_choice":
        variants = (3,) if side == "left" else (0, 1, 2)
    _check(layout in variants)
    prefix, script, flag, codes = _FIXTURES[fixture]
    header = {"schema": 1, **profile[side], "status": "ready"}
    session_class = _GeneratedHyReturnPort if fixture == "hy_return_phases" else _GeneratedPort
    if fixture == "hy_audio" and side == "left":
        session_class = _GeneratedHyAudioReferencePort
    factory = partial(session_class, visual_layers=_VISUAL_LAYERS.get(fixture), visual_packets=visual_packets,
                      audio_cues=_AUDIO_CUES.get(fixture), audio_packets=audio_packets,
                      cue_episode=ENTIS_CUE_EPISODE if fixture == "entis_cues" else None,
                      phase_window=_PHASE_BINDINGS.get(fixture),
                      note_occurrences=fixture == "hy_rhythm_notes",
                      note_packets=note_packets, note_visual=note_visual, partial_note_visual=partial_note_visual,
                      expected_notes=_HY_SERIES_COUNTS.get(layout, 2) if fixture == "hy_rhythm_notes" else 2,
                      allow_note_absence=fixture == "hy_rhythm_notes" and layout in _HY_INK_VARIANTS)
    options = {}
    if natural_return:
        # Only generated data. The longest Play reply includes both authored
        # preparation and a short uninterrupted natural performance.
        options["timeout"] = 14
    if fixture == "hy_rhythm_return":
        factory = partial(factory, closed_refusals={"action": frozenset((
            "abort", "truncated", "owner", "missing_result", "missing_score", "stale_selector_redrawn",
        ))})
    with start_owned_port(Path(GENERATED_GODOT).resolve(strict=True), PROJECT, script, flag, (str(layout),),
                          header, prefix, codes, map_state, session_factory=factory,
                          action_limit=OWNED_CONTINUATION_ACTIONS if natural_return or fixture == "hy_choice" else 2,
                          **options) as session:
        sessions.append((session.enabled, session.history))
        yield session
