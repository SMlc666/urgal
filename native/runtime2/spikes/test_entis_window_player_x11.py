"""Generated-only exact physical XWD/receipt comparator unit controls."""
import importlib.util
from pathlib import Path
import tempfile
import unittest

HERE=Path(__file__).resolve().parent
def load(name,path):
    spec=importlib.util.spec_from_file_location(name,path)
    mod=importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod
entis=load("entis_x11",HERE/"entis-window-player-x11.py")
hy_tests=load("hy_x11_tests",HERE/"test_hy_window_player_x11.py")


class EntisWindowTest(unittest.TestCase):
    def test_source_anchors_and_full_nearest_rgb(self):
        for stage,color in enumerate((b"\x90\x30\x20",b"\x30\x60\x60",b"\x40\x70\x60")):
            rgb=entis.expected_pixels(400,240,stage)
            self.assertEqual(rgb[:3],b"\0\0\0")
            self.assertEqual(rgb[(120*400+200)*3:(120*400+200)*3+3],color)
            for order,bpp in ((0,32),(1,24)):
                data=hy_tests.capture(400,240,rgb,order,bpp)
                self.assertTrue(entis.hy.exact_rgb_xwd(data,400,240,rgb))
                wrong=bytearray(rgb);wrong[(120*400+200)*3]^=1
                self.assertFalse(entis.hy.exact_rgb_xwd(data,400,240,wrong))
                self.assertFalse(entis.hy.exact_rgb_xwd(data[:-1],400,240,rgb))
        self.assertNotEqual(entis.expected_pixels(400,240,0),entis.expected_pixels(400,240,2))

    def test_receipts_refuse_duplicate_or_wrong_revision(self):
        with tempfile.TemporaryDirectory() as work:
            path=Path(work)/"stdout"
            path.write_text(entis.EXPECTED[0]+"\n"+entis.EXPECTED[1][:18])
            self.assertTrue(entis.exact_prefix(path,entis.EXPECTED[:1]))
            self.assertFalse(entis.exact_prefix(path,entis.EXPECTED[:2]))
            path.write_text("\n".join(entis.EXPECTED)+"\n")
            self.assertTrue(entis.exact_prefix(path,entis.EXPECTED))
            path.write_text("\n".join(entis.EXPECTED+[entis.EXPECTED[2]])+"\n")
            with self.assertRaises(RuntimeError):
                entis.exact_prefix(path,entis.EXPECTED)
            path.write_text(entis.EXPECTED[0]+"\n"+entis.EXPECTED[2]+"\n")
            with self.assertRaises(RuntimeError):
                entis.exact_prefix(path,entis.EXPECTED)

if __name__=="__main__":
    unittest.main()
