"""Asset-free counterexamples for the generated receiver/XRecord join."""
from dataclasses import replace
import unittest

from generated_key_callback_join import AppEdge, joined
from xrecord_escape import KEY_PRESS, KEY_RELEASE, KeyReceipt


class KeyJoin(unittest.TestCase):
    def setUp(self):
        self.down = KeyReceipt(0x400000, 0x400006, 0x50d, 46, KEY_PRESS, 2004)
        self.up = replace(self.down, kind=KEY_RELEASE, server_tick=2012)
        self.keys = self.down, self.up
        self.press = AppEdge(self.down, 1, 1, 1, 0, 9, 9, 0, 35)
        self.release = AppEdge(self.up, 0, 0, 0, -1, 9, 9, 35, 35)
        self.app = self.press, self.release

    def test_positive_requires_sealed_end(self):
        self.assertTrue(joined(True, self.keys, self.app))
        self.assertFalse(joined(False, self.keys, self.app))
        self.assertFalse(joined(True, self.keys, ()))

    def test_wrong_receiver_key_tick_or_callback(self):
        for key in (replace(self.down, receiver=self.down.receiver+1),
                    replace(self.down, client_base=self.down.client_base*2),
                    replace(self.down, code=45),
                    replace(self.down, server_tick=self.down.server_tick-1)):
            with self.subTest(key=key):
                self.assertFalse(joined(True, self.keys, (replace(self.press, key=key), self.release)))
        for bad in (replace(self.press, commit=2), replace(self.press, row=1),
                    replace(self.press, next_after=44), replace(self.press, score_after=0)):
            with self.subTest(bad=bad):
                self.assertFalse(joined(True, self.keys, (bad, self.release)))

    def test_real_generated_receiver_callback_and_pipe_grammar(self):
        import os
        from check_xrecord_pointer import Button, app_edge, callback_rows
        button = Button()
        button.type = KEY_PRESS
        self.assertEqual(callback_rows(button, 1, 0), (1, 1, 1, 0, 9, 9, 0, 35))
        button.type = KEY_RELEASE
        with self.assertRaisesRegex(ValueError, "fixture_callback_frame"):
            callback_rows(button, 1, 0)
        read, write = os.pipe()
        try:
            os.write(write, b"4194304 4194310 1293 46 2 2004 1 1 1 0 9 9 0 35\n")
            self.assertEqual(app_edge(read), self.press)
        finally:
            os.close(write)
            os.close(read)

    def test_missing_repeated_or_late_delivery(self):
        for rows in ((), (self.down,), (self.down, self.down, self.up),
                     (self.up, self.down), (self.down, self.down)):
            self.assertFalse(joined(True, rows, self.app))
        late = replace(self.up, server_tick=self.down.server_tick+131)
        self.assertFalse(joined(True, (self.down, late),
                               (self.press, replace(self.release, key=late))))


if __name__ == "__main__":
    unittest.main()
