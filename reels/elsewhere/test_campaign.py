import json
import unittest
from unittest.mock import patch

from PIL import Image, ImageChops, ImageDraw

from campaign import (APP, BAR, BEAT, BORDER, COMPOSER, DEMO, DEMO_NEXT, FOCUS_HALF, FPS, HERE, LISTEN, OVERLAY,
                      OVERLAY_SHEET, OVERLAY_SHOTS, PAGE_SHEET, SIZE, SOLO, SOLO_NEXT, WALL, Line, column_covers, door_page,
                      door_rows, ensure_footage, entry, focus_mix, follow, footage_rows, footage_transcript, ink_center, load_catalog, paint_scene,
                      reader_boundary, shelf, sound_cues,
                      timeline, transcript_layer, wall_frame, wall_speed, wall_travel)
from campaign_audio import section


CONFIG = json.loads((HERE / 'campaign.json').read_text())
SHOTS = {shot['id']: shot for shot in CONFIG['shots']}
BACKGROUND = (53, 74, 89)
CHROME = (COMPOSER, BORDER)


def on_grid(seconds, step):
    return abs(seconds / step - round(seconds / step)) < 1e-6


class CampaignTest(unittest.TestCase):
    def test_thirty_second_edit_cuts_on_beats(self):
        ensure_footage(CONFIG)
        starts, duration = timeline(CONFIG)
        self.assertEqual(round(duration * FPS), 30 * FPS)
        self.assertTrue(all(on_grid(start, BEAT) for start in starts.values()))
        for shot in CONFIG['shots']:
            if 'file' in shot:
                self.assertTrue((HERE / 'videos' / shot['file']).is_file())
        for cue in CONFIG['speech']:
            shot = SHOTS[cue['shot']]
            self.assertGreaterEqual(cue['at'] - shot['in'], 0)
            self.assertLessEqual(cue['until'] - shot['in'], shot['duration'])
        first_cue = next(cue for cue in CONFIG['speech'] if cue['id'] == 'whisper')
        self.assertGreaterEqual(first_cue['at'] - SHOTS['hero']['in'], 1.0)
        for copy in CONFIG['locales'].values():
            self.assertEqual(set(copy['lines']), {'whisper', 'prophecy', 'outcome'})

    def test_interface_moves_land_on_eighth_notes(self):
        turns = [('door', LISTEN), ('demo', DEMO), ('demo', DEMO_NEXT), ('solo', SOLO), ('solo', SOLO_NEXT)]
        moments = [script[key] for _, script in turns for key in ('send', 'reply')]
        self.assertTrue(all(on_grid(moment, BEAT / 2) for moment in moments))
        starts, _ = timeline(CONFIG)
        cues = sound_cues(CONFIG, starts)
        for name, script in turns:
            self.assertIn(('send', starts[name] + script['send']), cues)
        whooshes = [at for kind, at in cues if kind == 'whoosh']
        self.assertEqual(len(whooshes), len(CONFIG['shots']) - 1)

    def test_door_reveal_follows_the_command_in_the_same_scrolling_transcript(self):
        for copy in CONFIG['locales'].values():
            rows = door_rows(copy)
            listen, reply, reveal = rows[-3:]
            self.assertEqual(listen.text, copy['door_move'])
            self.assertLess(listen.arrival, reply.arrival)
            self.assertLess(reply.arrival, reveal.arrival)
            self.assertGreater(follow(PAGE_SHEET, rows, 2.5), follow(PAGE_SHEET, rows, 1.0))
            self.assertEqual(footage_rows('payoff', CONFIG, copy)[0].text, reveal.text)

    def test_solo_shot_has_time_for_two_turns_and_their_replies(self):
        self.assertEqual(SHOTS['solo']['duration'], 5.0)
        self.assertEqual(SHOTS['demo']['duration'], 3.0)
        self.assertEqual(SHOTS['library']['duration'], 3.0)
        for copy in CONFIG['locales'].values():
            rows = footage_rows('solo', CONFIG, copy)
            self.assertEqual([row.text for row in rows if row.send is not None],
                             [copy['solo_move'], copy['solo_next_move']])
            self.assertEqual(rows[-1].text, copy['solo_next_reply'])
            self.assertLess(rows[-1].start + rows[-1].duration, SHOTS['solo']['duration'])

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

    def test_transcript_stays_in_its_region_over_all_footage(self):
        for locale, copy in CONFIG['locales'].items():
            for name in OVERLAY_SHOTS:
                background = Image.new('RGB', SIZE, BACKGROUND)
                moment = 2 if name == 'payoff' else SHOTS[name]['duration'] - 1 / FPS
                frame = footage_transcript(background.copy(), name, moment, CONFIG, copy)
                box = ImageChops.difference(background, frame).getbbox()
                self.assertIsNotNone(box, (locale, name))
                self.assertGreaterEqual(box[0], OVERLAY[0])
                self.assertGreaterEqual(box[1], OVERLAY[1])
                self.assertLessEqual(box[2], OVERLAY[2])
                self.assertLessEqual(box[3], OVERLAY[3])

    def test_payoff_text_clears_for_the_family_reaction(self):
        copy = CONFIG['locales']['en-US']
        background = Image.new('RGB', SIZE, BACKGROUND)
        reaction = footage_transcript(background.copy(), 'payoff', 3, CONFIG, copy)
        self.assertIsNone(ImageChops.difference(background, reaction).getbbox())

    def test_opening_poster_has_the_wordmark(self):
        starts, _ = timeline(CONFIG)
        background = Image.new('RGB', SIZE, BACKGROUND)
        frame = paint_scene(background.copy(), 0, 0, 'en-US', CONFIG, starts)
        change = ImageChops.difference(background, frame).getbbox()
        self.assertIsNotNone(change)
        self.assertLess(change[3], 200)

    def test_transcript_continues_through_the_cut_into_the_kids_answer(self):
        copy = CONFIG['locales']['en-US']
        background = Image.new('RGB', SIZE, BACKGROUND)
        before = footage_transcript(background.copy(), 'hero', SHOTS['hero']['duration'] - 1 / FPS, CONFIG, copy)
        after = footage_transcript(background.copy(), 'choice', 0, CONFIG, copy)
        self.assertIsNone(ImageChops.difference(before, after).getbbox())

    def test_overlay_leaves_footage_visible_behind_the_text_and_composer(self):
        copy = CONFIG['locales']['en-US']
        background = Image.new('RGB', SIZE, (80, 120, 160))
        ImageDraw.Draw(background).rectangle((540, 0, SIZE[0], SIZE[1]), fill=(200, 220, 240))
        frame = footage_transcript(background.copy(), 'choice', 1, CONFIG, copy)
        diff = ImageChops.difference(background, frame)
        self.assertIsNone(diff.crop((48, 1476, 1032, 1520)).getbbox())
        self.assertIsNone(diff.crop((48, 1698, 1032, 1800)).getbbox())
        typed = transcript_layer(OVERLAY_SHEET, footage_rows('solo', CONFIG, copy), 1.15, copy['placeholder'])
        self.assertIsNotNone(typed.getbbox())
        self.assertEqual(typed.getpixel((900, 510))[3], 0)

    def test_family_overlay_keeps_story_and_reader_types_the_action(self):
        for copy in CONFIG['locales'].values():
            for name in ('hero', 'choice'):
                self.assertEqual([row.text for row in footage_rows(name, CONFIG, copy)], [copy['lines']['whisper']])
            with patch('campaign.reader_page') as reader:
                door_page(.5, copy)
            rows = reader.call_args.args[0]
            row = next(row for row in rows if row.send is not None)
            self.assertEqual(row.text, copy['door_move'])
            self.assertLess(row.start, FOCUS_HALF)
            self.assertGreater(row.start + row.duration, FOCUS_HALF)

    def test_focus_dissolves_between_footage_and_reader(self):
        shots = CONFIG['shots']
        boundaries = [shot['id'] for i, shot in enumerate(shots) if reader_boundary(shots, i)]
        self.assertEqual(boundaries, ['door', 'payoff', 'demo', 'solo'])
        outgoing = Image.new('RGB', SIZE, (240, 0, 0))
        ImageDraw.Draw(outgoing).rectangle((540, 0, SIZE[0], SIZE[1]), fill=(0, 0, 0))
        incoming = Image.new('RGB', SIZE, (0, 0, 200))
        self.assertIs(focus_mix(outgoing, incoming, -FOCUS_HALF), outgoing)
        self.assertIs(focus_mix(outgoing, incoming, FOCUS_HALF), incoming)
        blurred = focus_mix(outgoing, incoming, -.1)
        self.assertLess(blurred.getpixel((530, 960))[0], outgoing.getpixel((530, 960))[0])
        middle = focus_mix(outgoing, incoming, 0)
        self.assertEqual(middle.getpixel((300, 960)), (120, 0, 100))

    def test_shelf_has_one_edition_of_each_story(self):
        english, german = load_catalog('en-US'), load_catalog('de-DE')
        for locale in CONFIG['locales']:
            covers = shelf(locale)
            self.assertEqual(len(covers), len(set(covers)))
            self.assertEqual(len(covers), len(english))
            self.assertTrue(all((APP / cover).is_file() for cover in covers))
        self.assertEqual(set(shelf('en-US')), set(english.values()))
        self.assertEqual(set(shelf('de-DE')), {german.get(story, cover) for story, cover in english.items()})

    def test_neighboring_wall_columns_never_line_up_the_same_cover(self):
        covers = shelf('de-DE')
        columns = [column_covers(covers, column) for column in range(WALL['columns'])]
        for column in columns:
            self.assertTrue(all(a != b for a, b in zip(column, column[1:] + column[:1])))
        for left, right in zip(columns, columns[1:]):
            self.assertTrue(all(a != b for a, b in zip(left, right)))

    def test_wall_rushes_in_settles_for_the_heading_then_floors_it(self):
        self.assertGreater(wall_speed(0), 3000)
        self.assertLess(wall_speed(1.4), 700)
        self.assertGreater(wall_speed(2.9), 5000)
        travel = [wall_travel(frame) for frame in range(0, 90, 15)]
        self.assertTrue(all(b > a for a, b in zip(travel, travel[1:])))
        covers = shelf('en-US')
        first, second = wall_frame(2, covers), wall_frame(2 + 1 / FPS, covers)
        self.assertIsNotNone(ImageChops.difference(first, second).getbbox())


if __name__ == '__main__':
    unittest.main()
