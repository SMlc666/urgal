"""Generated Entis displayed Story ink, not capture of the original game."""
from contextlib import contextmanager
from functools import partial
import os
from pathlib import Path
from tempfile import TemporaryDirectory
import unittest
from unittest.mock import patch

from compare import Refused, explore, load_profile
from owned_explorer_pipe import (OwnedPort, STORY_FRAMEBUFFER_CI, STORY_FRAMEBUFFER_FLAG,
                                STORY_FRAMEBUFFER_SCRIPT, _check, _IncompleteMedia,
                                _story_framebuffer_env, start_owned_port)
from title_channel import PROJECT, _stream

_CODES = {"new_game": b"N", "advance": b"A"}
_PREFIX = b"ENTIS_GENERATED_STORY_INK_V1 "
_EVENT = "visual.story_ink"


def _scene(value):
    _check(type(value) is dict and value.keys() == {"scene"} and value["scene"] in ("title", "story_wait"))
    return {"event": "scene.ready", "t_us": 0, "fields": dict(value)}


def _ink_rows(value):
    _check(type(value) is dict)
    if value.get("status") == "incomplete":
        _check(value.keys() == {"status", "reason"} and value["reason"] in ("source_unavailable", "capture_gap"))
        raise _IncompleteMedia("adapter_unavailable")
    _check(value.keys() == {"status", "ink"} and value["status"] == "observed"
           and value["ink"] in ("ink", "wrong_ink", "missing_ink"))
    if value["ink"] == "missing_ink":
        return ()
    return ({"event": _EVENT, "t_us": 0, "fields": {"mask": value["ink"]}},)


class _StoryInkPort(OwnedPort):
    def __init__(self, *args, packets, **kwargs):
        self.packets = packets
        super().__init__(*args, **kwargs)

    def _media_fields(self, action):
        return {"post_action"} if action in _CODES else set()

    def _window(self, state, row, action, media):
        if not media:
            return (state,)
        _check(state["fields"] == {"scene": "story_wait"})
        packet = row["post_action"]
        self.packets.append((action, packet, state))
        return (*_ink_rows(packet), state)


@contextmanager
def _child(profile, side, variant, children, packets):
    header = {"schema": 1, **profile[side], "status": "ready"}
    godot = Path(os.environ["URGAL_GENERATED_CHANNEL_GODOT"]).resolve(strict=True)
    with start_owned_port(godot, PROJECT, STORY_FRAMEBUFFER_SCRIPT, STORY_FRAMEBUFFER_FLAG, (str(variant),),
                          header, _PREFIX, _CODES, _scene, timeout=12, generated_story_framebuffer=True,
                          session_factory=partial(_StoryInkPort, packets=packets[side])) as port:
        children[side].append(port)
        yield port
    _check(port._closed)


class StoryFramebufferAdmissionTests(unittest.TestCase):
    def test_blank_wrong_and_stale_are_distinct_and_bad_records_fail(self):
        self.assertEqual(_ink_rows({"status": "observed", "ink": "missing_ink"}), ())
        for ink in ("ink", "wrong_ink"):
            self.assertEqual(_ink_rows({"status": "observed", "ink": ink})[0]["fields"], {"mask": ink})
        for reason in ("capture_gap", "source_unavailable"):
            with self.assertRaises(_IncompleteMedia):
                _ink_rows({"status": "incomplete", "reason": reason})
        for row in ({"status": "observed", "ink": "not_run"}, {"status": "observed", "ink": "ink", "frame": "raw"},
                    {"status": "incomplete", "reason": "untrusted"}, {}, None):
            with self.assertRaises(Refused) as failure:
                _ink_rows(row)
            self.assertNotIsInstance(failure.exception, _IncompleteMedia)

    def test_partial_native_layer_cannot_masquerade_as_a_display_capture(self):
        scope = object.__new__(_StoryPressPort)
        scope.packets = []
        scope.mode = "display"
        state = _press_state({"scene": "story_full"})
        packet = {"status": "observed", "effect": "filled", "ink": "ink", "source": "native_cpu"}
        with self.assertRaises(Refused):
            scope._window(state, {"post_action": packet}, "confirm", True)
        packet = {"status": "incomplete", "reason": "capture_gap", "effect": "filled", "source": "display"}
        with self.assertRaises(_IncompleteMedia):
            scope._window(state, {"post_action": packet}, "confirm", True)
        packet = {"status": "observed", "effect": "filled", "ink": "missing_ink", "source": "display"}
        self.assertEqual([p["event"] for p in scope._window(state, {"post_action": packet}, "confirm", True)],
                         [_PRESS_EFFECT, "scene.ready"])

    def test_display_is_scoped_and_default_launch_has_no_transport(self):
        with TemporaryDirectory() as root:
            auth = Path(root) / "Xauthority"
            auth.touch()
            env = {STORY_FRAMEBUFFER_CI: "1", "DISPLAY": ":133", "XAUTHORITY": str(auth), "GALLIUM_DRIVER": "other"}
            spec = (PROJECT, STORY_FRAMEBUFFER_SCRIPT, STORY_FRAMEBUFFER_FLAG, ("0",))
            selected = _story_framebuffer_env(env, *spec)
            self.assertEqual(selected, {"DISPLAY": ":133", "XAUTHORITY": str(auth),
                                        "LIBGL_ALWAYS_SOFTWARE": "1", "GALLIUM_DRIVER": "llvmpipe"})
            for invalid in ({}, dict(env, DISPLAY="remote:0"), dict(env, XAUTHORITY="relative"),
                            dict(env, XAUTHORITY=str(auth.with_name("missing")))):
                with self.assertRaises(Refused):
                    _story_framebuffer_env(invalid, *spec)
            for i, value in enumerate((PROJECT.parent, "untrusted.gd", "--untrusted", ("8",))):
                with self.assertRaises(Refused):
                    _story_framebuffer_env(env, *spec[:i], value, *spec[i + 1:])

            @contextmanager
            def no_spawn(argv, project, child_env, progress):
                self.assertEqual(argv[1:3], ["--headless", "--audio-driver"])
                self.assertTrue(set(selected).isdisjoint(child_env))
                raise RuntimeError("launch plan only")
                yield

            with patch.dict(os.environ, env), patch("owned_explorer_pipe._owned_child", no_spawn):
                with self.assertRaisesRegex(RuntimeError, "launch plan only"):
                    with start_owned_port("unused", *spec, {}, _PREFIX, _CODES, _scene):
                        self.fail("launch-plan assertion should not start a process")


@unittest.skipUnless(os.environ.get(STORY_FRAMEBUFFER_CI) == "1", "requires the owned codec/X11 rendering lane")
class EntisGeneratedDisplayedStoryTests(unittest.TestCase):
    def _walk(self, variant):
        profile = load_profile(_stream({
            "schema": 1, "id": "entis_generated_story_ink",
            "left": {"adapter": "entis_display_ink_reference", "fingerprint": "generated_story_cpu_mask"},
            "right": {"adapter": "entis_display_ink_candidate", "fingerprint": "generated_story_cpu_mask"},
            "events": {"scene.ready": {"fields": {"scene": "str"}}, "action.accepted": {"fields": {"name": "str"}},
                       _EVENT: {"fields": {"mask": "str"}}},
            "route": [{"expect": "scene.ready"}],
        }))
        children, packets = ({"left": [], "right": []} for _ in range(2))
        report = explore(profile, partial(_child, profile, "left", 0, children, packets),
                         partial(_child, profile, "right", variant, children, packets),
                         max_edges=2, max_depth=2, continuous=True, report_extra_actions=True, report_event_counts=True)
        self.assertEqual([r["path"] for r in report["results"]], [(), ("new_game",), ("new_game", "advance")], report)
        self.assertTrue(all(len(ports) == 1 and ports[0]._closed and ports[0].history == ["new_game", "advance"]
                            for ports in children.values()), report)
        self.assertNotEqual(children["left"][0].proc.pid, children["right"][0].proc.pid)
        for side in ("left", "right"):
            self.assertEqual([(a, s["fields"]) for a, _, s in packets[side]],
                             [("new_game", {"scene": "story_wait"}), ("advance", {"scene": "story_wait"})])
        self.assertEqual([v for _, v, _ in packets["left"]], [{"status": "observed", "ink": "ink"}] * 2)
        return report, [v for _, v, _ in packets["right"]]

    def test_real_ink_and_missing_start_still_allow_later_observed_advance(self):
        for variant in (0, 1):
            with self.subTest(variant=variant):
                report, right = self._walk(variant)
                start, next_wait = report["results"][1:]
                self.assertEqual(next_wait["action_window_status"], "pass", report)
                self.assertEqual(right[1], {"status": "observed", "ink": "ink"})
                if variant == 0:
                    self.assertEqual(start["action_window_status"], "pass", report)
                    self.assertEqual(right[0], right[1])
                    self.assertIn({"path": ("new_game", "advance", "advance"), "kind": "depth_limit"}, report["frontier"])
                else:
                    self.assertEqual((start["status"], start["first"]["kind"], start["first"].get("event")),
                                     ("diff", "missing_event", _EVENT), report)
                    self.assertEqual(right[0], {"status": "observed", "ink": "missing_ink"})

    def test_next_ink_omission_and_stale_texture_are_distinct(self):
        for variant in (2, 3):
            with self.subTest(variant=variant):
                report, right = self._walk(variant)
                self.assertEqual(report["results"][1]["action_window_status"], "pass", report)
                self.assertEqual(right[0], {"status": "observed", "ink": "ink"})
                edge = report["results"][-1]
                if variant == 2:
                    self.assertEqual((edge["status"], edge["first"]["kind"], edge["first"].get("event")),
                                     ("diff", "missing_event", _EVENT), report)
                    self.assertEqual(right[1], {"status": "observed", "ink": "missing_ink"})
                else:
                    self.assertEqual((edge["status"], edge["first"]),
                                     ("not_run", {"kind": "adapter_unavailable", "side": "right"}), report)
                    self.assertNotIn("event_count_diffs", edge)
                    self.assertEqual(right[1], {"status": "incomplete", "reason": "capture_gap"})
                    self.assertIn({"at": ("new_game", "advance"), "kind": "blocked_branch"}, report["frontier"])


_PRESS_LOGIC_FLAG = "--generated-entis-story-press-logic-v1"
_PRESS_PREFIX = b"ENTIS_GENERATED_STORY_PRESS_V1 "
_PRESS_CODES = {"confirm": b"C"}
_PRESS_EFFECT = "story.confirm_effect"


def _press_state(value):
    _check(type(value) is dict and value.keys() == {"scene"} and value["scene"] in ("story_partial", "story_full"))
    return {"event": "scene.ready", "t_us": 0, "fields": dict(value)}


class _StoryPressPort(_StoryInkPort):
    def __init__(self, *args, mode, **kwargs):
        self.mode = mode
        super().__init__(*args, **kwargs)

    def _media_fields(self, action):
        return {"post_action"} if action == "confirm" else set()

    def _window(self, state, row, action, media):
        if not media:
            return (state,)
        packet = row["post_action"]
        self.packets.append((action, packet, state))
        _check(type(packet) is dict and packet.get("source") == self.mode
               and packet.get("effect") == ("filled" if state["fields"]["scene"] == "story_full" else "advanced"))
        ink = {k: v for k, v in packet.items() if k not in ("source", "effect")}
        samples = _ink_rows(ink)
        effect = {"event": _PRESS_EFFECT, "t_us": 0, "fields": {"effect": packet["effect"]}}
        if self.mode == "native_cpu":
            samples = tuple({**p, "event": "cpu.generated_story_ink"} for p in samples)
        return (effect, *samples, state)


class _PressComparison:
    def walk(self, variant, mode):
        event = _EVENT if mode == "display" else "cpu.generated_story_ink"
        profile = load_profile(_stream({
            "schema": 1, "id": f"entis_generated_story_press_{mode}",
            "left": {"adapter": "entis_press_reference", "fingerprint": f"generated_{mode}"},
            "right": {"adapter": "entis_press_candidate", "fingerprint": f"generated_{mode}"},
            "events": {"scene.ready": {"fields": {"scene": "str"}}, "action.accepted": {"fields": {"name": "str"}},
                       _PRESS_EFFECT: {"fields": {"effect": "str"}}, event: {"fields": {"mask": "str"}}},
            "route": [{"expect": "scene.ready"}],
        }))
        children, packets = ({"left": [], "right": []} for _ in range(2))
        godot = Path(os.environ["URGAL_GENERATED_CHANNEL_GODOT"]).resolve(strict=True)

        @contextmanager
        def child(side, layout):
            header = {"schema": 1, **profile[side], "status": "ready"}
            display = mode == "display"
            with start_owned_port(godot, PROJECT, STORY_FRAMEBUFFER_SCRIPT,
                                  STORY_FRAMEBUFFER_FLAG if display else _PRESS_LOGIC_FLAG, (str(layout),),
                                  header, _PRESS_PREFIX, _PRESS_CODES, _press_state, timeout=12,
                                  generated_story_framebuffer=display,
                                  session_factory=partial(_StoryPressPort, mode=mode, packets=packets[side])) as port:
                children[side].append(port)
                self.assertEqual(port.observe()["state"]["fields"], {"scene": "story_partial"})
                yield port

        report = explore(profile, partial(child, "left", 4), partial(child, "right", variant),
                         max_edges=2, max_depth=2, continuous=True, report_extra_actions=True)
        self.assertTrue(all(len(ports) == 1 and ports[0]._closed for ports in children.values()), report)
        self.assertNotEqual(children["left"][0].proc.pid, children["right"][0].proc.pid)
        self.assertEqual([p["effect"] for _, p, _ in packets["left"]], ["filled", "advanced"] if variant == 4 else ["filled"])
        self.assertTrue(all(p["source"] == mode and p["ink"] == "ink" for _, p, _ in packets["left"]))
        self.assertEqual([port.history for port, in children.values()], [["confirm"] * len(packets["left"]),
                                                                           ["confirm"] * len(packets["right"])])
        return report, [p for _, p, _ in packets["right"]]


@unittest.skipUnless(os.environ.get("URGAL_ENTIS_INPUT_CODEC") == "1" and os.environ.get("URGAL_GENERATED_CHANNEL_GODOT"),
                     "requires the staged real Entis codec")
class EntisGeneratedNativePressTests(_PressComparison, unittest.TestCase):
    def test_actual_partial_input_can_fill_or_advance_without_equating_both(self):
        good, packets = self.walk(4, "native_cpu")
        self.assertEqual([r["path"] for r in good["results"]], [(), ("confirm",), ("confirm", "confirm")], good)
        self.assertEqual([r["action_window_status"] for r in good["results"][1:]], ["pass", "pass"], good)
        self.assertEqual([p["effect"] for p in packets], ["filled", "advanced"])
        foil, packets = self.walk(5, "native_cpu")
        self.assertEqual([r["path"] for r in foil["results"]], [(), ("confirm",)], foil)
        self.assertEqual(foil["results"][1]["first"], {"kind": "wrong_payload", "step": 1,
                                                      "event": _PRESS_EFFECT, "fields": ["effect"]}, foil)
        self.assertEqual([p["effect"] for p in packets], ["advanced"])


@unittest.skipUnless(os.environ.get(STORY_FRAMEBUFFER_CI) == "1", "requires the owned codec/X11 rendering lane")
class EntisGeneratedDisplayedPressTests(_PressComparison, unittest.TestCase):
    def test_true_partial_and_subsequent_ink_distinguish_early_advance_blank_and_gap(self):
        for variant in (4, 5, 6, 7):
            with self.subTest(variant=variant):
                report, packets = self.walk(variant, "display")
                first = report["results"][1]
                self.assertEqual(first["path"], ("confirm",), report)
                if variant == 4:
                    self.assertEqual([r["action_window_status"] for r in report["results"][1:]],
                                     ["pass", "pass"], report)
                    self.assertEqual([p["ink"] for p in packets], ["ink", "ink"])
                elif variant == 5:
                    self.assertEqual(first["first"], {"kind": "wrong_payload", "step": 1,
                                                      "event": _PRESS_EFFECT, "fields": ["effect"]}, report)
                    self.assertEqual(packets[0]["ink"], "ink")
                elif variant == 6:
                    self.assertEqual((first["status"], first["first"].get("kind"), first["first"].get("event")),
                                     ("diff", "missing_event", _EVENT), report)
                    self.assertEqual([p["ink"] for p in packets], ["missing_ink"])
                    denied = report["results"][-1]
                    self.assertEqual((denied["path"], denied["status"], denied["first"]),
                                     (("confirm", "confirm"), "not_run",
                                      {"kind": "action_catalog_incomplete", "side": "right"}), report)
                else:
                    self.assertEqual((first["status"], first["first"]),
                                     ("not_run", {"kind": "adapter_unavailable", "side": "right"}), report)
                    self.assertEqual(packets[0]["reason"], "capture_gap")
