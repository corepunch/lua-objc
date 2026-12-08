import json
from pathlib import Path
from tempfile import TemporaryDirectory
import unittest

from PIL import Image, ImageChops

from store_media import COPY, callout, capture_files, gallery_card, timing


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

    def test_typing_changes_the_overlay_and_cannot_follow_submit(self):
        for copy in COPY.values():
            label, command = copy['input']
            initial = callout(760, label, command[:3], '#F0BC87', active=True)
            finished = callout(760, label, command, '#F0BC87')
            self.assertIsNotNone(ImageChops.difference(initial.convert('RGB'), finished.convert('RGB')).getbbox())
        with TemporaryDirectory() as work:
            source = Path(work)
            (source / 'timing.json').write_text(json.dumps({'typing': 4, 'submit': 7}))
            self.assertEqual(timing(source, 18), (4, 7, 10, 18))
            self.assertEqual(timing(source, 40), (4, 7, 10, 26))
            (source / 'timing.json').write_text(json.dumps({'typing': 9, 'submit': 7}))
            with self.assertRaises(ValueError):
                timing(source, 18)


if __name__ == '__main__':
    unittest.main()
