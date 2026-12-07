import unittest

from PIL import Image

from store_media import BEATS, CARDS, DURATION, FAMILIES, FPS, STORY_CAPTIONS, STORY_TAKES, caption_frame, gallery_card
from store_media import IPAD_CARDS, crop_view, ipad_gallery_card, visible_view


class StoreMediaTest(unittest.TestCase):
    def test_gallery_order_and_dimensions(self):
        scenes = [card.scene for card in CARDS]
        self.assertEqual(scenes[:2], ["habit", "platformer"])
        self.assertEqual(len(set(scenes)), 8)
        for family, (size, _, _) in FAMILIES.items():
            native = Image.new("RGB", size, "#FF00FF")
            for card in (CARDS[0], CARDS[-1]):
                rendered = gallery_card(native, card, family)
                self.assertEqual(rendered.size, size)
                self.assertEqual(rendered.getpixel((size[0] // 2, size[1] // 2)), (255, 0, 255))

    def test_preview_captions_leave_native_footage_visible(self):
        self.assertEqual(BEATS[0][0], 0)
        self.assertEqual(BEATS[-1][1], DURATION)
        self.assertTrue(all(left[1] <= right[0] for left, right in zip(BEATS, BEATS[1:])))
        for _, size, _ in FAMILIES.values():
            for _, _, title, detail in BEATS:
                w, h = size
                overlay = caption_frame(size, title, detail)
                x0, y0, x1, y1 = overlay.getbbox()
                self.assertLess(x0, x1)
                self.assertLess(y0, y1)
                self.assertGreater(x0, 0)
                self.assertLess(x1, w)
                self.assertLess(y1, h * .14)

    def test_ipad_gallery_preserves_native_gameplay_crop_and_order(self):
        self.assertEqual([card.scene for card in IPAD_CARDS[:3]],
                         ["ipad-habit-chat", "platformer-cover", "racing-cover"])
        source = Image.new("RGB", (200, 150), "navy")
        source.paste("cyan", (20, 40, 100, 80))
        scene = {"window": "{{10, 20}, {40, 20}}", "identifier": "scene", "children": [], "hidden": False}
        layout = {"window": "{{0, 0}, {100, 75}}", "identifier": "", "hidden": False,
                  "children": [dict(scene, hidden=True), scene]}
        frame = crop_view(source, visible_view(layout, "scene"), layout)
        self.assertEqual(frame.size, (80, 40))
        self.assertEqual(frame.getcolors(), [(3200, (0, 255, 255))])
        icon = Image.new("RGB", (82, 82), "orange")
        slide = ipad_gallery_card(frame, IPAD_CARDS[1], icon)
        self.assertEqual(slide.size, FAMILIES["ipad"][0])
        self.assertEqual(slide.getpixel((185, 123)), (255, 165, 0))
        self.assertEqual(slide.getpixel((1376, 1165)), (0, 255, 255))

    def test_story_uses_the_native_tracker_and_both_game_chats(self):
        self.assertEqual([take[0] for take in STORY_TAKES],
                         ["store-tracker", "platformer-chat", "racing-chat", "racing-edited", "store-tracker"])
        duration = sum(take[2] for take in STORY_TAKES) / FPS
        self.assertLessEqual(15, duration)
        self.assertLessEqual(duration, 30)
        self.assertEqual(STORY_CAPTIONS[-1][1], duration)
        self.assertTrue(all(left[1] <= right[0] for left, right in zip(STORY_CAPTIONS, STORY_CAPTIONS[1:])))


if __name__ == "__main__":
    unittest.main()
