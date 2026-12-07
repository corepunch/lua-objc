from pathlib import Path
import tempfile
import unittest

from gallery import STORE_CAPTIONS
from preview import BEATS, H, W, headline, render


class PreviewTest(unittest.TestCase):
    def test_all_locales_have_complete_headlines(self):
        for locale, captions in STORE_CAPTIONS.items():
            self.assertEqual(set(captions), set(BEATS), locale)
            for beat in BEATS:
                with self.subTest(locale=locale, beat=beat):
                    self.assertEqual(len(captions[beat]), 2)
                    layer = headline(locale, beat)
                    self.assertEqual(layer.size, (W, H))
                    self.assertEqual(layer.mode, "RGBA")
                    self.assertGreater(layer.getchannel("A").getbbox()[3], H * .20)
                    self.assertLessEqual(layer.getchannel("A").getbbox()[3], H * .24)

    def test_never_publishes_without_finished_native_footage(self):
        with tempfile.TemporaryDirectory() as work:
            folder = Path(work)
            with self.assertRaisesRegex(ValueError, "missing completed native capture"):
                render("ffmpeg", folder / "captures", folder / "out", "en-US")
            self.assertFalse((folder / "out").exists())


if __name__ == "__main__":
    unittest.main()
