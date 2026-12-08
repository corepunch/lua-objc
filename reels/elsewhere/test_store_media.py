import json
from pathlib import Path
from tempfile import TemporaryDirectory
import unittest

from PIL import Image, ImageChops

from store_media import COPY, FLIGHT_FRAMES, camera_filter, capture_files, flight_frames, gallery_card, timing


class StoreMediaTest(unittest.TestCase):
    def test_requires_five_distinct_slots(self):
        with TemporaryDirectory() as work:
            path = Path(work)
            for index in range(1, 6):
                (path / f'{index:02}-capture.png').touch()
            self.assertEqual(len(capture_files(path)), 5)
            (path / '03-extra.png').touch()
            with self.assertRaisesRegex(ValueError, 'shot 3'):
                capture_files(path)

    def test_gallery_uses_distinct_compositions(self):
        native = Image.new('RGB', (132, 287), '#F9EEDF')
        size = (660, 1434)
        for copy in COPY.values():
            cards = [gallery_card(native, size, copy, i) for i in range(5)]
            self.assertTrue(all(card.size == size for card in cards))
            # The reader is presented above its headline while the library
            # is below it, even with synthetic captures of equal geometry.
            self.assertNotEqual(cards[0].getpixel((330, 100)), cards[1].getpixel((330, 100)))
            self.assertIsNotNone(ImageChops.difference(cards[2], cards[3]).getbbox())

    def test_camera_uses_one_recording_and_keeps_cue_order(self):
        expression, _, _ = camera_filter((886, 1920), 4, 7, 7.65)
        self.assertIn('zoompan=', expression)
        self.assertEqual(expression.count('[0:v]'), 1)
        self.assertNotIn('overlay=', expression)
        with TemporaryDirectory() as work:
            source = Path(work)
            (source / 'timing.json').write_text(json.dumps({'typing': 4, 'submit': 7}))
            self.assertEqual(timing(source, 18), (4, 7, 7.65, 18))
            self.assertEqual(timing(source, 40), (4, 7, 7.65, 26))
            (source / 'timing.json').write_text(json.dumps({'typing': 9, 'submit': 7}))
            with self.assertRaises(ValueError):
                timing(source, 18)

    def test_command_lifts_and_lands(self):
        with TemporaryDirectory() as work:
            path = Path(work)
            flight_frames(path, (480, 600), 'Take a card', (25, 510), (27, 160), 21)
            self.assertEqual(len(list(path.glob('*.png'))), FLIGHT_FRAMES)
            first, middle, last = (Image.open(path / f'{i:03}.png').getchannel('A').getbbox()
                                   for i in (0, FLIGHT_FRAMES // 2, FLIGHT_FRAMES - 1))
            self.assertGreater(first[1], middle[1])
            self.assertGreater(middle[1], last[1])
            self.assertGreater(middle[0], first[0])


if __name__ == '__main__':
    unittest.main()
