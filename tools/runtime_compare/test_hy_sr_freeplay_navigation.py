import unittest
from dataclasses import replace
from native.hy_sr_freeplay_navigation import Target, run_free_play_route


class NavigationTests(unittest.TestCase):
    TITLE, SELECTOR = (10, 12), (300, 200)
    ROWS = (
        Target(1, 'title', TITLE, False), Target(2, 'title', TITLE, True),
        Target(3, 'free_play_selector', SELECTOR, False),
        Target(4, 'free_play_selector', SELECTOR, True),
    )

    def drive(self, *, rows=ROWS, error_at=None, perform=True, bypass=False, keyboard_receipt=None):
        receipts = iter(rows)
        pressed, calls = [], []
        def await_target(surface, after, point):
            calls.append((surface, after, point))
            return next(receipts, None)
        def tap(point, check):
            if bypass:
                return None
            if not check():
                return "native_input_unexpected_prior_event"
            self.assertFalse(check())
            pressed.append(point)
            return "native_input_up_unverified" if error_at == point else None
        def await_perform(after):
            calls.append(("perform", after))
            return perform
        def key_pair(gate):
            if bypass:
                return None
            if not gate():
                return "selector_key_native_refused"
            self.assertFalse(gate())
            pressed.append("space")
            return "selector_key_pair_unverified" if error_at == "space" else None
        def keyboard_gate(after):
            calls.append(("keyboard_gate", after))
            return keyboard_receipt
        key = (key_pair, keyboard_gate) if keyboard_receipt is not None else None
        return run_free_play_route(await_target, tap, await_perform, selector_key=key), pressed, calls

    def test_success_requires_two_fresh_and_verified_pointer_pairs(self):
        self.assertEqual(self.drive(), ("perform", [self.TITLE,self.SELECTOR], [
            ("title",0,None),("title",1,self.TITLE),
            ("free_play_selector",2,None),("free_play_selector",3,self.SELECTOR),("perform",4),
        ]))

    def test_press_does_not_create_perform_evidence(self):
        for wrong in [None, False, 1, "perform", {}]:
            with self.subTest(wrong=wrong):
                self.assertEqual(self.drive(perform=wrong)[0],"perform_unobserved")

    def test_bad_second_hover_never_sends_second_pair(self):
        final = self.ROWS[-1]
        for override in [dict(observation=3), dict(surface="title"),dict(point=(301,200)),dict(hovered=False)]:
            with self.subTest(override=override):
                result,pressed,calls=self.drive(rows=(*self.ROWS[:3],replace(final,**override)))
                self.assertEqual((result,pressed),("free_play_selector_input_refused",[self.TITLE]))
                self.assertEqual(calls[-1],("free_play_selector",3,self.SELECTOR))

    def test_no_stale_or_missing_title_or_repeat_after_failed_release(self):
        initial = self.ROWS[0]
        for override in [dict(observation=0),dict(surface="dialog"),dict(point=(1,479)),
                         dict(point=(True,50)),dict(hovered=1)]:
            with self.subTest(override=override):
                self.assertEqual(self.drive(rows=(replace(initial,**override),))[:2], ("title_target_unavailable",[]))
        self.assertEqual(self.drive(rows=())[:2], ("title_target_unavailable", []))
        self.assertEqual(self.drive(error_at=self.TITLE)[:2], ("title_input_refused",[self.TITLE]))
        self.assertEqual(self.drive(error_at=self.SELECTOR)[:2], ("free_play_selector_input_refused",[self.TITLE,self.SELECTOR]))
        self.assertEqual(self.drive(bypass=True)[:2], ("title_target_unavailable",[]))

    def test_keyboard_changes_only_selector_and_never_creates_perform_evidence(self):
        for perform in (True,False):
            self.assertEqual(self.drive(rows=self.ROWS[:3], keyboard_receipt=7, perform=perform),
                             ("perform" if perform else "perform_unobserved", [self.TITLE,"space"], [
                                 ("title",0,None),("title",1,self.TITLE),("free_play_selector",2,None),
                                 ("keyboard_gate",3),("perform",7)]))
        for not_fresh in (3,True,0,2**32):
            with self.subTest(not_fresh=not_fresh):
                outcome, pressed, calls = self.drive(keyboard_receipt=not_fresh)
                self.assertEqual((outcome, pressed,calls[-1]),
                                 ("free_play_selector_input_refused",[self.TITLE],("keyboard_gate",3)))
        self.assertEqual(self.drive(keyboard_receipt=7,error_at="space")[0],
                         "free_play_selector_input_refused")


if __name__ == '__main__':
    unittest.main()
