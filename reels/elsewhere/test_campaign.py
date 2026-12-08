import json
import unittest
from unittest.mock import patch

from PIL import Image, ImageChops

from campaign import (APP, COMPACT_LOG, COMPOSER_TOP, FULL_LOG, HERE, LOG_HEADER, LOG_TOP_PADDING,
                      MUTED, SIZE, WHITE, Line, actor_frame, demo_frame, door_frame, library_frame,
                      library_scroll, load_catalog, log_entry, log_layer, mixed_shelf, paint,
                      printed_characters, timeline)


CONFIG = json.loads((HERE / 'campaign.json').read_text())


class CampaignTest(unittest.TestCase):
    def test_shared_edit_and_localized_lines(self):
        starts, duration = timeline(CONFIG)
        self.assertEqual(round(starts['demo']*30),640)
        self.assertEqual(round(duration*30),1432)
        for shot in CONFIG['shots']:
            if 'file' in shot:
                self.assertTrue((HERE / 'videos' / shot['file']).is_file())
        for before, after in zip(CONFIG['shots'], CONFIG['shots'][1:]):
            self.assertFalse('file' in before and 'file' in after)
        for copy in CONFIG['locales'].values():
            self.assertEqual(set(copy['lines'])-{'outcome'}, {cue['id'] for cue in CONFIG['speech']})
        payoff = next(shot for shot in CONFIG['shots'] if shot['id'] == 'payoff')
        self.assertEqual((payoff['in'],round(payoff['duration']*30)),(0,181))
        self.assertEqual(CONFIG['shots'][-1]['file'],'family-payoff.mp4')

    def test_command_moves_from_input_to_log(self):
        row = Line('Nimm die Wetterkarte', 'action', 0, 1, 1.2)
        heights = []
        for t in (1.1, 1.48, 1.9):
            layer = log_layer('Wetterpost', 'Was tust du?', [row], FULL_LOG, t)
            heights.append(next(y for y in range(220,1780)
                                if any(layer.getpixel((x,y))[:3] in (WHITE,MUTED) for x in range(140,650,2))))
        self.assertGreater(heights[0] - heights[2], 80)
        self.assertGreater(heights[0], heights[1])
        self.assertGreater(heights[1], heights[2])

    def test_quotes_print_in_the_shared_transcript(self):
        background = Image.new('RGB', SIZE)
        for copy in CONFIG['locales'].values():
            with patch('campaign.transcript') as transcript:
                actor_frame(background, 'hero', 1.4, copy, CONFIG['speech'])
                _, _, _, rows, bounds, t = transcript.call_args.args
                self.assertEqual(bounds, COMPACT_LOG)
                self.assertEqual(rows[0].text, copy['lines']['whisper'])
                quote = rows[0]
                self.assertLess(0, printed_characters(quote.text, t, quote.start, quote.duration))
                self.assertLess(printed_characters(quote.text, t, quote.start, quote.duration), len(quote.text))
                door_frame(0.9, copy, True)
                self.assertEqual(transcript.call_args.args[4], FULL_LOG)
                self.assertGreater(transcript.call_args.args[6], 186)

    def test_opening_and_closer_title_the_full_frame(self):
        background = Image.new('RGB',SIZE,(53,74,89))
        for locale in CONFIG['locales']:
            for scene in ('hero','close'):
                frame = paint(background.copy(),{'id': scene},0,locale,CONFIG)
                diff = ImageChops.difference(background,frame)
                wordmark = diff.crop((0,0,SIZE[0],500)).getbbox()
                self.assertIsNotNone(wordmark)
                self.assertLess(wordmark[2],SIZE[0]/3)
                left, top, right, bottom = diff.crop((0,500,*SIZE)).getbbox()
                self.assertAlmostEqual((left+right)/2,SIZE[0]/2,delta=12)
                self.assertGreater(top+500,800)
                self.assertLess(bottom+500,1600)

    def test_platform_line_types_in_the_closer(self):
        background = Image.new('RGB',SIZE,(53,74,89))
        for locale in CONFIG['locales']:
            before, partial, complete = [paint(background.copy(),{'id':'close'},t,locale,CONFIG)
                                         for t in (0,1.1,2.4)]
            early = ImageChops.difference(before,partial).getbbox()
            full = ImageChops.difference(before,complete).getbbox()
            self.assertEqual(early[0],full[0])
            self.assertLess(early[2],full[2])
            self.assertAlmostEqual((full[0]+full[2])/2,SIZE[0]/2,delta=8)

    def test_weather_response_stays_above_the_composer(self):
        for copy in CONFIG['locales'].values():
            with patch('campaign.transcript') as transcript:
                demo_frame(5.1, copy)
            _, _, _, rows, bounds, _, scroll = transcript.call_args.args
            width = bounds[2]-bounds[0]
            heights = [log_entry(row.text,row.kind,width)[3] for row in rows[:-1]]
            bottom = LOG_HEADER + LOG_TOP_PADDING + sum(heights) - scroll
            self.assertLess(bottom,COMPOSER_TOP)

    def test_weather_scroll_reveals_later_rooms_and_the_trade(self):
        for copy in CONFIG['locales'].values():
            with patch('campaign.transcript') as transcript:
                demo_frame(6.6,copy)
                initial = transcript.call_args.args[6]
                demo_frame(11,copy)
                _, _, room, rows, bounds, _, final = transcript.call_args.args
            width = bounds[2]-bounds[0]
            height = sum(log_entry(row.text,row.kind,width)[3] for row in rows)
            self.assertGreater(final-initial,COMPOSER_TOP-LOG_HEADER)
            self.assertLess(LOG_HEADER+LOG_TOP_PADDING+height-final,COMPOSER_TOP)
            self.assertEqual(room,next(row.text for row in reversed(rows) if row.kind == 'scene'))
            self.assertEqual(rows[-1].text,copy['weather_scroll'][-1][1])

    def test_command_chevron_aligns_with_the_first_line(self):
        row = Line('Öffne das Fenster mit den Dietrichen', 'action')
        for bounds, top in ((FULL_LOG,LOG_TOP_PADDING),(COMPACT_LOG,15)):
            face, _, lines, _ = log_entry(row.text,row.kind,bounds[2]-bounds[0])
            self.assertGreater(len(lines),1)
            _, ink_top, _, ink_bottom = face.getbbox(lines[0],anchor='lt')
            with patch('campaign.chevron') as chevron:
                log_layer('Wetterpost','Was tust du?', [row], bounds, 0)
            self.assertEqual(chevron.call_args_list[0].args[2],round(top+(ink_top+ink_bottom)/2))

    def test_shelf_contains_all_release_covers_and_repeats_the_featured_row(self):
        available = set(load_catalog('en-US')+load_catalog('de-DE'))
        for locale,copy in CONFIG['locales'].items():
            covers = mixed_shelf(locale)
            self.assertEqual(set(covers),available)
            self.assertEqual(len(covers)%3,0)
            self.assertTrue(all((APP/cover).is_file() for cover in covers))
            self.assertEqual(covers[:3],tuple(load_catalog(locale)[:3]))
            self.assertEqual(set(covers[-3:]),set(covers[:3]))
            before,after = [library_frame(t,copy,covers,7.2) for t in (0,7)]
            self.assertIsNotNone(ImageChops.difference(before,after).getbbox())

    def test_covers_enter_in_sequence_while_the_shelf_keeps_moving(self):
        copy = CONFIG['locales']['en-US']
        covers = mixed_shelf('en-US')
        with patch('campaign.shelf_cover',return_value=Image.new('RGBA',(280,420),'white')) as cover:
            before = library_frame(.25,copy,covers,7.2)
            visible = {call.args[0] for call in cover.call_args_list}
            self.assertTrue(set(covers[9:11]).issubset(visible))
            self.assertNotIn(covers[11],visible)
            cover.reset_mock()
            after = library_frame(.52,copy,covers,7.2)
            self.assertIn(covers[11],{call.args[0] for call in cover.call_args_list})
            self.assertIsNone(ImageChops.difference(before.crop((0,0,1080,350)),after.crop((0,0,1080,350))).getbbox())
        steps = [library_scroll(t,7.2,len(covers)//3) for t in (3.4,3.5,3.6,3.7,3.8)]
        self.assertTrue(all(24 <= b-a <= 25 for a,b in zip(steps,steps[1:])))


if __name__ == '__main__':
    unittest.main()
