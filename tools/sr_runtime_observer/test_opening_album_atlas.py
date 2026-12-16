"""Generated, non-game EXIT source crops and RGB565 screen samples."""
from pathlib import Path
from tempfile import TemporaryDirectory
import unittest

from PIL import Image, ImageDraw

from opening_album_atlas import ExitAtlas, ORIGIN, optional_exit_atlas


CURSOR=(499,441)
HOVER=(16,214,130)
PRESSED=(238,28,90)


def sheet(hover=HOVER, held=PRESSED):
    atlas=Image.new("RGBA",(60,56))
    draw=ImageDraw.Draw(atlas)
    draw.rectangle((16,14,44,27), fill=(*hover,255))
    draw.rectangle((16,28,44,41), fill=(*held,255))
    return atlas


def rendered(color):
    image=Image.new("RGB",(640,480),(100,200,100))
    ImageDraw.Draw(image).rectangle((485,434,513,447),fill=color)
    return image


class Atlas(unittest.TestCase):
    def test_fixed_opaque_styles_have_separate_color_projections(self):
        ref=ExitAtlas(sheet(),CURSOR)
        self.assertEqual(ref.classify(rendered(HOVER)),"hover_tile")
        self.assertEqual(ref.classify(rendered(PRESSED)),"pressed_tile")
        unrelated=rendered((140,150,180))
        self.assertEqual(ref.classify(unrelated),"unclassified")
        darkened=rendered(tuple(v//2 for v in PRESSED))
        self.assertEqual(ref.classify(darkened),"unclassified")
        self.assertEqual(ref.classify(Image.new("RGBA",(640,480))),"unverified")

    def test_cursor_or_translucent_cells_cannot_supply_reference(self):
        for box in ((28,19,59,27), (28,33,59,41)):
            with self.subTest(box=box):
                atlas=Image.new("RGBA",(60,56))
                ImageDraw.Draw(atlas).rectangle(box,fill=(*PRESSED,255))
                with self.assertRaisesRegex(ValueError,"weak opaque atlas"):
                    ExitAtlas(atlas,CURSOR)
        translucent=sheet()
        ImageDraw.Draw(translucent).rectangle((16,28,44,41),fill=(*PRESSED,254))
        with self.assertRaisesRegex(ValueError,"weak opaque atlas"):
            ExitAtlas(translucent,CURSOR)
        with self.assertRaisesRegex(ValueError,"weak opaque atlas"):
            ExitAtlas(sheet(HOVER,HOVER),CURSOR)
        ref=ExitAtlas(sheet(),CURSOR)
        image=rendered(HOVER)
        ImageDraw.Draw(image).rectangle((497,439,528,470),fill=PRESSED)
        self.assertEqual(ref.classify(image),"hover_tile")

    def test_optional_anchor_accepts_only_valid_independent_png(self):
        with TemporaryDirectory() as folder:
            path=Path(folder)/"exit_atlas.png"
            self.assertIsNone(optional_exit_atlas(path,CURSOR))
            path.write_bytes(b"not a PNG")
            self.assertIsNone(optional_exit_atlas(path,CURSOR))
            Image.new("RGBA",(90,56)).save(path)
            self.assertIsNone(optional_exit_atlas(path,CURSOR))
            sheet().save(path)
            self.assertIsNotNone(optional_exit_atlas(path,CURSOR))
            link=Path(folder)/"link.png"
            link.symlink_to(path)
            self.assertIsNone(optional_exit_atlas(link,CURSOR))
