from dataclasses import replace
import unittest

from opening_a01_first_actor import stamp_state, WAITS
from opening_actor_effects import EFFECTS, Frame, MS, Take, WAIT, evaluate
import test_native_story_trigger

REGIONS = ((200, 100, 212, 110), (215, 100, 235, 112), (20, 60, 52, 110), (580, 15, 592, 25),
           (560, 15, 573, 25), (598, 15, 611, 25), (417, 95, 427, 110), (220, 145, 233, 157))


def scene(*, missing=None, global_flash=False, text_flash=False, colon_noise=False, rain_noise=False):
    def pixels(i, marks):
        x, y, r, b = REGIONS[i]
        dims = (r-x)*(b-y)
        alpha = bytearray([42, 51, 62] * dims)
        for x, y in marks:
            p = (y * (r - REGIONS[i][0]) + x) * 3
            alpha[p:p+3] = bytes([225, 225, 225])
        return bytes(alpha)
    f = []
    for n in range(188):
        scripts = [
            [(x, 5) for x in range(2, 10)] if 48 <= n < 52 or 115 <= n < 119 else [],
            [(x + n//3%4, y) for x in range(4, 9) for y in range(4, 7)],
            [((7 * k + n//2)%28 + 2, y) for k in range(3) for y in range(4 + n//2%25, 12 + n//2%25)],
            [(5, y) for y in [2, 3, 6, 7]] if n//15%2 else [],
            [], [], [], [],
        ]
        if missing in EFFECTS:
            scripts[EFFECTS.index(missing)] = []
        if global_flash:
            scripts = [[(1, 1), (2, 1), (3, 1)]] * 8 if n%2 else [[]]*8
        if text_flash:
            scripts[4] = [] if n//15%2 else [(5, y) for y in [2, 3, 6, 7]]
        if colon_noise:
            scripts[3] = [(n%9, 2), ((n+1)%9, 3), ((n+2)%9, 4)]
        if rain_noise:
            scripts[2] = [(4 + n%15, y) for y in range(5, 15, 2)]
        t = n * 33 * MS
        f.append(Frame(t, t + MS, WAIT, WAIT, tuple(pixels(i, mark) for i, mark in enumerate(scripts))))
    return Take("generated", WAIT, REGIONS, tuple(f))


def run(take):
    return evaluate(take, verify_take=lambda exact: exact is take)


class EffectTest(unittest.TestCase):
    def test_all_observed_and_refresh_only(self):
        take = scene()
        self.assertEqual(run(take)["effects"], dict.fromkeys(EFFECTS, "OBSERVED"))
        fixed = replace(take, frames=tuple(replace(f, crops=take.frames[0].crops) for f in take.frames))
        self.assertEqual(run(fixed)["effects"], dict.fromkeys(EFFECTS, "NOT_RUN"))

    def test_each_missing_is_separately_unobserved(self):
        for key in EFFECTS:
            with self.subTest(effect=key):
                out = run(scene(missing=key))
                self.assertEqual(out["status"], "PARTIAL")
                self.assertEqual(out["effects"], {x: "NOT_RUN" if x == key else "OBSERVED" for x in EFFECTS})

    def test_general_flicker_digits_and_wrong_morphology(self):
        for take in (scene(global_flash=True), scene(text_flash=True)):
            self.assertEqual(run(take)["reason"], "changed_control_regions")
        self.assertEqual(run(scene(colon_noise=True))["effects"]["colon"], "NOT_RUN")
        self.assertEqual(run(scene(rain_noise=True))["effects"]["window_rain"], "NOT_RUN")

    def test_bad_role_scope_gap_state_and_overlapping_roi(self):
        take = scene()
        fault = replace(take.frames[10], after=WAIT[:-1] + ("novel",))
        cases = (replace(take, role="unknown"), replace(take, stage=WAIT[:-1]),
                 replace(take, frames=take.frames[:10] + (fault,) + take.frames[11:]),
                 replace(take, frames=take.frames[:10] + take.frames[14:]),
                 replace(take, regions=take.regions[:1] + take.regions[:1] + take.regions[2:]))
        self.assertEqual(evaluate(take)["reason"], "unverified_passive_cohort")
        for bad in cases:
            self.assertEqual(run(bad)["reason"], "unverified_passive_cohort")

    def test_route_stamp_static(self):
        for pc, kind, label in tuple((x, 1, f"wait_{x}") for x in WAITS) + (
                (1072, 0, "timer_1072"), (1072, 2, None), (1072, 1, None), (1134, 1, None), (1796, 1, None)):
            with self.subTest(cursor=pc, kind=kind):
                avg, _, _, fake, pins = test_native_story_trigger.NativeStoryFixture().fixture(1, pc, kind, 0)
                from struct import pack
                fake.update({avg+0x55:b"\x02",avg+0xac:pack("<i",30)})
                from unittest.mock import patch
                with patch("native_story_trigger.CODE_PIN", pins):
                    self.assertEqual(stamp_state(lambda addr, _: fake.get(addr, b"")), label)
