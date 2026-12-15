import sys
from types import SimpleNamespace
import unittest
from unittest.mock import Mock, patch

import opening_x11_diagnostic as diag


BLACK = bytes(640 * 480 * 3)
COLORED = b"\xff" + BLACK[1:]


class Fixture:
    def __init__(self, virtual=True):
        self.root, self.desktop, self.app = 1, 2 if virtual else None, 3
        self.trees = {1: (1, 0, (2 if virtual else 3,)), 3: (1, 2 if virtual else 1, ())}
        if virtual:
            self.trees[2] = (1, 1, (3,))
        self.attributes = {node: diag.Attributes(root=1, width=640, height=480,
                           map_state=2, window_class=1, depth=16) for node in self.trees}
        self.origins = {node: (0, 0) for node in self.trees}
        self.grabs = {1: iter((BLACK, BLACK)), 3: iter((BLACK,))}
        self.called = []

    def attrs(self, node):
        return self.attributes[node]

    def tree(self, node):
        return self.trees[node]

    def origin(self, node, root):
        self.assert_root(root)
        return self.origins[node]

    def assert_root(self, root):
        assert root == self.root

    def grab(self, node):
        self.called.append(node)
        return next(self.grabs[node])

    def cover(self, parent=1, *, above=True, shape=(0, 0, 640, 480), cls=1, state=2):
        root, elder, children = self.trees[parent]
        self.trees[parent] = root, elder, (children + (4,) if above else (4,) + children)
        self.trees[4] = (root, parent, ())
        x, y, w, h = shape
        self.attributes[4] = diag.Attributes(root=1, width=w, height=h,
                                            map_state=state, window_class=cls, depth=16)
        self.origins[4] = x, y

    def sample(self, expected=BLACK):
        return diag._sample(self, self.root, self.desktop, self.app, expected)


class X11Diagnostics(unittest.TestCase):
    def test_uncovered_and_child_pixels(self):
        for virtual in (False, True):
            with self.subTest(virtual=virtual):
                f = Fixture(virtual)
                self.assertEqual(f.sample(), diag.Result.BOTH_FLAT_UNCOVERED)
                self.assertEqual(f.called, [1, 3, 1])
                f = Fixture(virtual)
                f.grabs[3] = iter((COLORED,))
                self.assertEqual(f.sample(), diag.Result.ROOT_FLAT_APP_NONFLAT)

    def test_mapped_sibling_or_app_inferior_can_obscure_but_never_proves_black_source(self):
        for parent in (1, 2, 3):
            with self.subTest(parent=parent):
                f = Fixture()
                f.cover(parent=parent)
                self.assertEqual(f.sample(), diag.Result.COVER_POSSIBLE)
                self.assertEqual(f.called, [1, 1])  # Unspecified child pixels never consulted.
        f = Fixture(False)
        f.cover()
        self.assertEqual(f.sample(), diag.Result.COVER_POSSIBLE)

    def test_overlapping_input_only_unmapped_below_or_nonoverlapping_do_not_cover(self):
        for args in ({"cls": 2}, {"state": 0}, {"state": 1}, {"above": False},
                     {"shape": (640, 240, 128, 128)}):
            with self.subTest(args=args):
                f = Fixture()
                f.cover(**args)
                self.assertEqual(f.sample(), diag.Result.BOTH_FLAT_UNCOVERED)

    def test_mismatched_bracket_precedes_cover_and_color(self):
        for covered in (False, True):
            with self.subTest(covered=covered):
                f = Fixture()
                if covered:
                    f.cover()
                f.grabs[1] = iter((BLACK, COLORED))
                self.assertEqual(f.sample(), diag.Result.ROOT_CHANGED)
                f = Fixture()
                f.grabs[1] = iter((COLORED, COLORED))
                self.assertEqual(f.sample(), diag.Result.ROOT_CHANGED)
                f = Fixture()
                f.grabs[1] = iter((COLORED, COLORED))
                self.assertEqual(f.sample(None), diag.Result.NOT_FLAT)

    def test_unbound_parent_unmapped_client_and_wrong_depth_fail_closed(self):
        for rule in ("parent", "unmapped", "depth"):
            with self.subTest(rule=rule):
                f = Fixture()
                if rule == "parent":
                    f.trees[3] = (1, 1, ())
                elif rule == "unmapped":
                    f.attributes[3].map_state = 0
                else:
                    f.attributes[3].depth = 24
                self.assertEqual(f.sample(), diag.Result.UNKNOWN)

    def test_x_error_after_positive_probe_fails_closed_and_releases_every_resource(self):
        class Owned:
            role, depth, xid, display = "original", 16, 3, ":10"
            check = Mock()

        class Virtual(Owned):
            desktop_binding = 1, 2
            verify_input_boundary = Mock()

        api = Mock()
        api.XOpenDisplay.return_value = 100
        api.XDefaultRootWindow.return_value = 1
        api.XSetErrorHandler.return_value = 77
        handlers = []
        api.XSetErrorHandler.side_effect = lambda cb: handlers.append(cb) or 77
        api.XSync.side_effect = lambda *_: diag.ERROR_HANDLER(handlers[0].value)(None, None)
        f = Fixture()
        with patch.dict(sys.modules, {"opening_first_route": SimpleNamespace(
                     OwnedOpeningWindow=Owned, VirtualOpeningWindow=Virtual)}), \
             patch.object(diag, "_bind", return_value=api), patch.object(diag, "Display", return_value=f):
            self.assertEqual(diag.probe(Virtual(), expected_black=BLACK), diag.Result.UNKNOWN)
        api.XGrabServer.assert_called_once_with(100)
        api.XUngrabServer.assert_called_once_with(100)
        api.XCloseDisplay.assert_called_once_with(100)
        self.assertEqual(handlers[1], 77)
        self.assertEqual(f.called, [1, 3, 1])


if __name__ == "__main__":
    unittest.main()

