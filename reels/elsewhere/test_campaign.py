import json
import unittest
from unittest.mock import patch

from PIL import Image, ImageChops

from campaign import (APP, BAR, BEAT, BORDER, CARD, COMPOSER, CARD_SHOTS, DEMO, DOOR, FPS, HERE, PAGE_SHEET, SIZE, SOLO, WALL,
                      Line, column_covers, entry, game_card, ink_center, load_catalog, paint, shelf, sound_cues,
                      timeline, transcript_layer, wall_frame, wall_speed, wall_travel)
from campaign_audio import section


CONFIG = json.loads((HERE / 'campaign.json').read_text())
SHOTS = {shot['id']: shot for shot in CONFIG['shots']}
BACKGROUND = (53, 74, 89)
CHROME = (COMPOSER, BORDER)


def on_grid(seconds, step):
    return abs(seconds / step - round(seconds / step)) < 1e-6


class CampaignTest(unittest.TestCase):
    def test_thirty_second_edit_cuts_on_bars(self):
        starts, duration = timeline(CONFIG)
        self.assertEqual(round(duration * FPS), 30 * FPS)
        self.assertTrue(all(on_grid(start, BAR) for start in starts.values()))
        for shot in CONFIG['shots']:
            if 'file' in shot:
                self.assertTrue((HERE / 'videos' / shot['file']).is_file())
        for cue in CONFIG['speech']:
            shot = SHOTS[cue['shot']]
            self.assertGreaterEqual(cue['at'] - shot['in'], 0)
            self.assertLessEqual(cue['until'] - shot['in'], shot['duration'])
        for copy in CONFIG['locales'].values():
            self.assertEqual(set(copy['lines']) - {'outcome'}, {cue['id'] for cue in CONFIG['speech']})

    def test_interface_moves_land_on_eighth_notes(self):
        moments = [DOOR['send'], DOOR['reply'], SOLO['send'], DEMO['send'], DEMO['reply'], DEMO['item'],
                   DEMO['points'], *DEMO['montage']]
        self.assertTrue(all(on_grid(moment, BEAT / 2) for moment in moments))
        starts, _ = timeline(CONFIG)
        cues = sound_cues(CONFIG, starts)
        for name, script in (('door', DOOR), ('prophecy-page', DOOR), ('demo', DEMO), ('solo', SOLO)):
            self.assertIn(('send', starts[name] + script['send']), cues)
        whooshes = [at for kind, at in cues if kind == 'whoosh']
        self.assertEqual(len(whooshes), len(CONFIG['shots']) - 1)

    def test_score_sections_follow_the_edit(self):
        starts, _ = timeline(CONFIG)
        self.assertEqual(section(0, starts), 'intro')
        self.assertEqual(section(starts['demo'], starts), 'drop')
        self.assertEqual(section(starts['solo'], starts), 'break')
        self.assertEqual(section(starts['library'], starts), 'peak')
        self.assertEqual(section(starts['close'] + BAR, starts), 'end')

    def test_command_flies_from_composer_into_the_log(self):
        row = Line('Nimm die Wetterkarte', 'action', 0, .5, .6)
        tops = []
        for t in (.55, .72, 1.0):
            layer = transcript_layer(PAGE_SHEET, [row], t, 'Was tust du?')
            tops.append(next(y for y in range(190, 1850)
                             if any(layer.getpixel((x, y))[3] > 200 and layer.getpixel((x, y))[:3] not in CHROME
                                    for x in range(140, 650, 2))))
        self.assertGreater(tops[0], 1600)
        self.assertGreater(tops[0], tops[1])
        self.assertGreater(tops[1], tops[2])
        self.assertLess(tops[2], 300)

    def test_command_chevron_centers_on_the_first_line(self):
        row = Line('Öffne das Fenster mit den Dietrichen und schau in den Garten hinaus', 'action')
        with patch('campaign.chevron') as chevron:
            transcript_layer(PAGE_SHEET, [row], 0, 'Was tust du?')
        face, _, lines, _ = entry(PAGE_SHEET, row.text, row.kind)
        self.assertGreater(len(lines), 1)
        self.assertEqual(chevron.call_args_list[0].args[2], ink_center(face, lines[0], PAGE_SHEET.pad[0]))

    def test_card_holds_one_place_over_all_footage(self):
        starts, _ = timeline(CONFIG)
        index = {shot['id']: i for i, shot in enumerate(CONFIG['shots'])}
        for locale in CONFIG['locales']:
            for name in CARD_SHOTS:
                background = Image.new('RGB', SIZE, BACKGROUND)
                last = SHOTS[name]['duration'] - 1 / FPS
                frame = paint(background.copy(), index[name], last, locale, CONFIG, starts)
                box = ImageChops.difference(background, frame).getbbox()
                self.assertEqual(box, CARD, (locale, name))

    def test_card_continues_through_the_cut_into_the_kids_answer(self):
        copy = CONFIG['locales']['en-US']
        background = Image.new('RGB', SIZE, BACKGROUND)
        before = game_card(background.copy(), 'hero', SHOTS['hero']['duration'] - 1 / FPS, CONFIG, copy)
        after = game_card(background.copy(), 'choice', 0, CONFIG, copy)
        self.assertIsNone(ImageChops.difference(before, after).getbbox())
        entering = game_card(background.copy(), 'payoff', .1, CONFIG, copy)
        self.assertNotEqual(ImageChops.difference(background, entering).getbbox(), CARD)

    def test_shelf_has_one_edition_of_each_story(self):
        english, german = load_catalog('en-US'), load_catalog('de-DE')
        for locale in CONFIG['locales']:
            covers = shelf(locale)
            self.assertEqual(len(covers), len(set(covers)))
            self.assertEqual(len(covers), len(set(english) | set(german)))
            self.assertTrue(all((APP / cover).is_file() for cover in covers))
        self.assertEqual(set(shelf('en-US')), set(english.values()))
        self.assertTrue(set(german.values()) <= set(shelf('de-DE')))

    def test_neighboring_wall_columns_never_line_up_the_same_cover(self):
        covers = shelf('de-DE')
        columns = [column_covers(covers, column) for column in range(WALL['columns'])]
        for column in columns:
            self.assertTrue(all(a != b for a, b in zip(column, column[1:] + column[:1])))
        for left, right in zip(columns, columns[1:]):
            self.assertTrue(all(a != b for a, b in zip(left, right)))

    def test_wall_rushes_in_settles_for_the_heading_then_floors_it(self):
        self.assertGreater(wall_speed(0), 3000)
        self.assertLess(wall_speed(2), 700)
        self.assertGreater(wall_speed(5.9), 5000)
        travel = [wall_travel(frame) for frame in range(0, 180, 15)]
        self.assertTrue(all(b > a for a, b in zip(travel, travel[1:])))
        covers = shelf('en-US')
        first, second = wall_frame(2, covers), wall_frame(2 + 1 / FPS, covers)
        self.assertIsNotNone(ImageChops.difference(first, second).getbbox())


if __name__ == '__main__':
    unittest.main()
