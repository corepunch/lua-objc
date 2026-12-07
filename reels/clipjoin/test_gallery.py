#!/usr/bin/env python3
"""Fast, offline layout and duplicate-input checks for the App Store gallery."""
import tempfile
import unittest
from pathlib import Path

from PIL import Image, ImageChops

import gallery


class GalleryTest(unittest.TestCase):
    def test_variant_assets_stay_within_promo_canvas(self):
        for family, size in gallery.SIZES.items():
            raw = Image.new("RGB", size, "#D56A54")
            for number, card in enumerate(gallery.CARDS, 1):
                with self.subTest(family=family, slot=card.slot):
                    image = gallery.render(raw, family, card, number, gallery.FONT_DEFAULT)
                    x, y, w, h = gallery.capture_box(size, raw.size, family)
                    self.assertEqual(image.size, size)
                    self.assertGreater(x, 12)
                    self.assertGreater(y, size[1] // 6)
                    self.assertLess(x + w, size[0] - 12)
                    self.assertLess(y + h, size[1] - 12)
                    # The composer must not obscure or redraw any real UI.
                    self.assertIsNone(ImageChops.difference(
                        image.crop((x, y, x + w, y + h)), raw.resize((w, h))
                    ).getbbox())

    def test_full_bleed_preserves_bottom_controls_and_corners(self):
        for family, size in gallery.SIZES.items():
            raw = Image.new("RGB", size, "#D56A54")
            w, h = size
            # Simulate trim or export controls all the way to the corner.
            raw.paste("#173341", (0, h * 4 // 5, w, h))
            out = gallery.render_full_bleed(raw, family, gallery.CARDS[4], gallery.FONT_DEFAULT)
            self.assertEqual(out.size, size)
            self.assertIsNone(ImageChops.difference(
                out.crop((0, h // 4, w, h)), raw.crop((0, h // 4, w, h)),
            ).getbbox())
            self.assertIsNotNone(ImageChops.difference(out, raw).getbbox())

    def test_localized_copy_has_every_slot_and_correct_font(self):
        slots = {card.slot for card in gallery.CARDS}
        self.assertEqual(len(gallery.LOCALES), 10)
        for locale, captions in gallery.STORE_CAPTIONS.items():
            self.assertEqual(set(captions), slots)
            font = gallery.store_font(locale, 96)
            unsupported = bytes(font.getmask("\u0378"))
            for slot, lines in captions.items():
                with self.subTest(locale=locale, slot=slot):
                    self.assertEqual(len(lines), 2)
                    self.assertTrue(all(font.getbbox(line)[2] > 0 for line in lines))
                    for char in set("".join(lines)) - {" "}:
                        self.assertNotEqual(bytes(font.getmask(char)), unsupported, char)
            if locale != "en-US":
                self.assertNotEqual(captions, gallery.STORE_CAPTIONS["en-US"])

    def test_identical_captures_are_rejected(self):
        with tempfile.TemporaryDirectory() as output:
            root = Path(output)
            folder = root / "iphone"
            folder.mkdir()
            image = Image.new("RGB", (660, 1434), "#D56A54")
            image.save(folder / "join.png", compress_level=1)
            image.save(folder / "text.png", compress_level=9)
            cards = list(enumerate(gallery.CARDS[:2], 1))
            with self.assertRaisesRegex(ValueError, "identical capture already used"):
                gallery.read_inputs(root, ["iphone"], cards)

    def test_device_family_mismatch_is_rejected(self):
        with tempfile.TemporaryDirectory() as output:
            root = Path(output)
            folder = root / "ipad"
            folder.mkdir()
            Image.new("RGB", (660, 1434), "#D56A54").save(folder / "join.png")
            with self.assertRaisesRegex(ValueError, "must be a portrait ipad"):
                gallery.read_inputs(root, ["ipad"], [(1, gallery.CARDS[0])])


if __name__ == "__main__":
    unittest.main()
