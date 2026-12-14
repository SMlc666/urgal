"""Asset-free tests for the virtual-desktop scope and app-only receiver."""
from pathlib import Path
from types import SimpleNamespace
from unittest import TestCase
from unittest.mock import MagicMock, Mock, patch

import wine_virtual_desktop as vd


REG = (b'[Software\\\\Wine\\\\Explorer] 123\n"Desktop"="UrgalOpening"\n\n'
       b'[Software\\\\Wine\\\\Explorer\\\\Desktops] 124\n"UrgalOpening"="640x480"\n')
ROOT, DESKTOP, APP = 0x50D, 0x20001c, 0x40001c


class VirtualDesktop(TestCase):
    def test_registry_requires_both_exact_values_in_their_own_sections(self):
        self.assertTrue(vd._matches_user_reg(REG))
        self.assertFalse(vd._matches_user_reg(REG.replace(b"640x480", b"800x600")))
        self.assertFalse(vd._matches_user_reg(REG + b'"UrgalOpening"="800x600"\n'))
        self.assertFalse(vd._matches_user_reg(REG.replace(b"Explorer\\\\Desktops", b"Explorer")))

    def test_only_exact_private_prefix_is_configured(self):
        env = {"WINEPREFIX": "/work/wine16", "DISPLAY": ":97"}
        obs = SimpleNamespace(STOP=SimpleNamespace(checkpoint=Mock()), wine_cleanup=Mock(return_value=[]))
        with patch.object(Path, "is_symlink", return_value=False), patch.object(
            Path, "lstat", return_value=SimpleNamespace(st_uid=vd.os.getuid(), st_mode=0o040700)
        ), patch.object(vd.subprocess, "run") as run, patch.object(Path, "open") as read:
            reader = MagicMock()
            reader.__enter__.return_value.read.return_value = REG
            read.return_value = reader
            vd.configure(Path("/work"), obs, env)
            self.assertEqual(run.call_count, 2)
            keys = [c.args[0] for c in run.call_args_list]
            self.assertEqual(keys[0][-4:], ["REG_SZ", "/d", "640x480", "/f"])
            self.assertEqual(keys[1][-4:], ["REG_SZ", "/d", "UrgalOpening", "/f"])
            obs.wine_cleanup.assert_called_once_with(Path("/work/wine16"))
            run.reset_mock()
            with self.assertRaisesRegex(vd.UnverifiedDesktop, "^" + vd.UNAVAILABLE + "$"):
                vd.configure(Path("/work"), obs, dict(env, WINEPREFIX="/unrelated/wine16"))
            run.assert_not_called()

    def _owner_tree(self, client_parent=DESKTOP, desktop_parent=ROOT, title=vd.TITLE,
                    width=640):
        def read(cmd, _):
            if cmd[0] == "xdotool":
                return title.encode("ascii") + b"\n"
            xid = int(cmd[2])
            if cmd[-1] == "-tree":
                parent = client_parent if xid == APP else desktop_parent
                return (f"  Root window id: {ROOT:#x} (root)\n"
                        f"  Parent window id: {parent:#x} (parent)\n").encode()
            return ("  Absolute upper-left X:  0\n  Absolute upper-left Y:  0\n"
                    f"  Width: {width}\n  Height: 480\n  Map State: IsViewable\n").encode()
        return read

    def test_distinct_app_child_and_named_top_level_desktop_required(self):
        with patch.object(vd, "_x", side_effect=self._owner_tree()):
            self.assertEqual(vd.verify_parent(APP, ROOT, {}), DESKTOP)
        for change in ({"client_parent": ROOT}, {"client_parent": APP},
                       {"desktop_parent": APP}, {"title": "Other Wine desktop"},
                       {"width": 639}):
            with self.subTest(change=change), patch.object(vd, "_x", side_effect=self._owner_tree(**change)):
                with self.assertRaisesRegex(vd.UnverifiedDesktop, "^" + vd.NO_CHILD + "$"):
                    vd.verify_parent(APP, ROOT, {})
