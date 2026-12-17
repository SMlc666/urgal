"""Generated launcher identity and byte-cursor controls; no display or app."""
import os
import unittest
from unittest.mock import Mock, patch
from types import SimpleNamespace

import check_a01_first_live_graphical as g
from opening_escape_stable import Unobserved


class StartupTest(unittest.TestCase):
    def test_graphical_channel_cursor_preserves_next_row_and_requires_own_pid(self):
        rfd,wfd=os.pipe()
        try:
            os.write(wfd,b"not a wire row\nA01WIRE WINDOW 9 27\nA01WIRE LI")
            cue=g.Cues(rfd)
            self.assertEqual(g.window_marker(cue.next(),9),27)
            self.assertIsNone(cue.next())
            os.write(wfd,b"VE_READY partial\nA01WIRE DONE\n")
            self.assertEqual(cue.next(),b"A01WIRE LIVE_READY partial")
            self.assertEqual(os.read(rfd,256),b"A01WIRE DONE\n")
            for raw in (None,b"A01WIRE WINDOW 8 27",b"A01WIRE WINDOW 9 0",b"A01WIRE WINDOW 9 27 trailing"):
                with self.assertRaisesRegex(Unobserved,"live_setup_window"):
                    g.window_marker(raw,9)
        finally:
            os.close(rfd)
            os.close(wfd)

    def test_never_focus_or_place_if_not_own_fresh_launcher_window(self):
        app=SimpleNamespace(pid=19,stdin=object())
        for fault in ("child","wrong_pid","fixture_lost"):
            with self.subTest(fault=fault):
                fixture=Mock(side_effect=[True,False]) if fault=="fixture_lost" else Mock(return_value=True)
                with patch.object(g,"owned",return_value=fault!="child"),patch.object(g,"inherited_pipe",return_value=True), \
                     patch.object(g.subprocess,"check_output",return_value=b"20" if fault=="wrong_pid" else b"19"), \
                     patch.object(g.subprocess,"run") as motion,patch.object(g,"focus") as focus:
                    with self.assertRaises(Unobserved):
                        g.activate_initial(app,"/generated/godot",42,{},fixture,{})
                    motion.assert_not_called()
                    focus.assert_not_called()

    def test_initial_focus_and_position_once_on_exact_owned_fixture_only(self):
        app=SimpleNamespace(pid=19,stdin=object())
        with patch.object(g,"owned",return_value=True),patch.object(g,"inherited_pipe",return_value=True), \
             patch.object(g.subprocess,"check_output",return_value=b"19\n"), \
             patch.object(g.subprocess,"run") as motion,patch.object(g,"focus") as focus:
            g.activate_initial(app,"/generated/godot",42,{},lambda:True,{})
            focus.assert_called_once_with({},42)
            motion.assert_called_once()
            self.assertEqual(motion.call_args[0][0],["/usr/bin/xdotool","mousemove","--window","42",
                                                    str(g.TARGET[0]),str(g.TARGET[1])])


if __name__=="__main__":
    unittest.main()
