import os
import tempfile
import unittest
from unittest.mock import Mock, patch

import hosted_hover_session as session


class HoverSession(unittest.TestCase):
    def test_lead_check_does_not_move_the_recorders_shared_file_offset(self):
        with tempfile.TemporaryFile() as raw:
            raw.write(bytes(session.MIN_LEAD))
            end = os.lseek(raw.fileno(), 0, os.SEEK_CUR)
            session.untouched_lead(raw.fileno(), session.MIN_LEAD)
            self.assertEqual(os.lseek(raw.fileno(), 0, os.SEEK_CUR), end)
            os.pwrite(raw.fileno(), b"\x80\x00", 80)
            with self.assertRaisesRegex(session.Refused, "hover_lead_not_quiet"):
                session.untouched_lead(raw.fileno(), session.MIN_LEAD)

    def test_only_one_hover_and_visible_edge_afterwards(self):
        m = Mock()
        states = iter([session.BEFORE,session.BEFORE,session.AFTER,session.AFTER,session.AFTER])
        gate = session.TitleEdge(lambda:next(states), m, True)
        gate.observe()
        gate.trigger_once()
        gate.observe()
        gate.observe()
        gate.finish()
        m.assert_called_once()
        with self.assertRaisesRegex(session.Refused, "hover_repeated_edge"):
            gate.trigger_once()

    def test_idle_control_never_moves_and_stale_hover_is_not_valid(self):
        m = Mock()
        quiet = session.TitleEdge(lambda:session.BEFORE,m,False)
        quiet.trigger_once()
        quiet.observe()
        quiet.finish()
        m.assert_not_called()
        bad = session.TitleEdge(lambda:session.BEFORE,m,True)
        with patch.object(session.time,"monotonic",side_effect=[1.0,1.41]):
            bad.trigger_once()
            with self.assertRaisesRegex(session.Refused,"hover_visual_edge_unverified"):
                bad.observe()
