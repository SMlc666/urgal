"""Policy-only screen/chooser validation. These do not attest a real Android run."""
from PIL import Image, ImageDraw
import unittest
import xml.etree.ElementTree as ET

from run_ethornell_playable_preview import (
    FOLDER, PALETTES, RED, GREEN, UiTree, WitnessError, game_color,
    primary_button, private_file_paths, selected_tree,
)


class DriverControls(unittest.TestCase):
    def test_primary_is_top_real_filled_control(self):
        for paper, (primary, hover) in PALETTES:
            img = Image.new("RGB", (720, 1280), paper)
            draw = ImageDraw.Draw(img)
            # Header text, tiny badge, and thin card outline must not win.
            draw.rectangle((40, 40, 180, 46), fill=primary)
            draw.rounded_rectangle((40, 290, 500, 380), radius=20, fill=hover)
            draw.rectangle((170, 325, 370, 345), fill=paper)
            draw.rectangle((40, 220, 500, 221), fill=primary)
            draw.rounded_rectangle((40, 570, 250, 645), radius=12, fill=primary)
            point = primary_button(img)
            self.assertIsNotNone(point)
            self.assertTrue(40 < point[0] < 500 and 290 < point[1] < 380, point)

    def test_no_primary_when_only_text_or_game(self):
        paper, (primary, _) = PALETTES[0]
        img = Image.new("RGB", (720, 1280), paper)
        ImageDraw.Draw(img).rectangle((30, 90, 500, 92), fill=primary)
        self.assertIsNone(primary_button(img))
        self.assertIsNone(primary_button(Image.new("RGB", (1280, 720), RED)))
        self.assertIsNone(primary_button(Image.new("RGB", (720, 1280), primary)))

    def test_full_central_game_samples_not_single_pixel(self):
        img = Image.new("RGB", (1600, 720), (30, 30, 30))
        draw = ImageDraw.Draw(img)
        draw.rectangle((320, 0, 1280, 719), fill=RED)
        self.assertTrue(game_color(img, RED))
        self.assertFalse(game_color(img, GREEN))
        tiny = Image.new("RGB", (1600, 720), (30, 30, 30))
        ImageDraw.Draw(tiny).rectangle((790, 350, 810, 370), fill=GREEN)
        self.assertFalse(game_color(tiny, GREEN))

    def test_documentsui_exact_clickable_parent(self):
        ui = UiTree(ET.fromstring(
            '<hierarchy><node package="com.google.android.documentsui" clickable="true" enabled="true" bounds="[10,20][110,80]">'
            '<node text="' + FOLDER + '" clickable="false" enabled="true" bounds="[12,25][100,70]"/>'
            '</node></hierarchy>'
        ))
        self.assertTrue(ui.picker)
        self.assertEqual(ui.action(FOLDER), (60, 50))
        self.assertIsNone(ui.action("Other folder"))
        self.assertTrue(ui.text_contains(FOLDER))
        node = '<node text="Allow" clickable="true" enabled="true" bounds="{bounds}"/>'
        ambiguous = UiTree(ET.fromstring('<hierarchy>' + node.format(bounds="[1,1][11,11]") +
                                        node.format(bounds="[20,20][40,40]") + '</hierarchy>'))
        with self.assertRaises(WitnessError):
            ambiguous.action("Allow")

    def test_exact_tree_and_safe_private_paths(self):
        uri = "content://com.android.externalstorage.documents/tree/primary%3ADocuments%2F" + FOLDER
        self.assertEqual(selected_tree('[game]\n\ntree="' + uri + '"\n'), uri)
        for bad in (uri + "%2Fchild", uri + "#fragment", uri.replace("primary", "other"),
                    uri.replace("com.android.externalstorage.documents", "elsewhere")):
            with self.assertRaises(WitnessError):
                selected_tree('tree="' + bad + '"')
        with self.assertRaises(WitnessError):
            selected_tree('tree="' + uri + '"\ntree="' + uri + '"')
        self.assertEqual(private_file_paths("files/urgal/save/BGI.gdb"), ["files/urgal/save/BGI.gdb"])
        for bad in ("files/../other", "files/a;false", "files/a b", "/data/user/0/other"):
            with self.assertRaises(WitnessError):
                private_file_paths(bad)


if __name__ == "__main__":
    unittest.main()
