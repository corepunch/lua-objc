from contextlib import redirect_stderr, redirect_stdout
from datetime import date
from decimal import Decimal
import gzip
from io import StringIO
import json
from pathlib import Path
from tempfile import TemporaryDirectory
import unittest
from unittest.mock import Mock, call, patch

import store_analytics as analytics


START = date(2026, 12, 4)
END = date(2026, 12, 5)


class StoreAnalyticsTests(unittest.TestCase):
    def setUp(self):
        directory = TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.directory = Path(directory.name)

    def segment(self, name, columns, rows):
        path = self.directory / f'{name}.txt.gz'
        with gzip.open(path, 'wt', encoding='utf-8-sig') as file:
            for row in [('Date', *columns), *rows]:
                file.write('\t'.join(row) + '\n')
        return path

    def test_discovery_uses_total_events_and_product_pages(self):
        columns = ('Event', 'Page Type', 'Counts', 'Unique Counts')
        segments = [
            self.segment('one', columns, [
                ('2026-12-04', 'Impression', 'No page', '10', '7'),
                ('2026-12-04', 'Page view', 'Product page', '5', '3'),
                ('2026-12-04', 'Tap', 'Product page', '9', '8'),
                ('2026-12-03', 'Impression', 'No page', '99', '99'),
            ]),
            self.segment('two', columns, [
                ('2026-12-04', 'Page view', 'Store sheet', '2', '1'),
                ('2026-12-04', 'Page view', 'In-app event', '6', '5'),
            ]),
        ]
        self.assertEqual(analytics.read_batches(analytics.DISCOVERY, segments, START, END),
                         {START: (17, 7)})

    def test_latest_processing_date_replaces_the_activity_day(self):
        client = Mock(cache=self.directory)
        client.list.side_effect = [
            [{'id': 'old', 'attributes': {'processingDate': '2026-12-06'}}],
            [{'id': 'new', 'attributes': {'processingDate': '2026-12-08'}}],
        ]
        columns = analytics.REPORTS[analytics.DOWNLOADS]
        old = self.segment('old', columns, [
            ('2026-12-04', 'First-time download', '7'),
            ('2026-12-05', 'Redownload', '1'),
        ])
        new = self.segment('new', columns, [
            ('2026-12-04', 'First-time download', '9'),
            ('2026-12-04', 'Redownload', '2'),
            ('2026-12-04', 'Auto-update', '30'),
            ('2026-12-04', 'Restore', '3'),
        ])
        client.segments.side_effect = lambda path, request, instance: [dict(old=old, new=new)[instance]]
        sources = [(False, 'snapshot', 'snap-downloads'), (True, 'ongoing', 'daily-downloads')]
        self.assertEqual(analytics.latest_batches(client, '12', sources, analytics.DOWNLOADS, START, END),
                         {START: (11,), END: (1,)})

    def test_all_time_default_counts_expired_history_alongside_new_data(self):
        client = analytics.Analytics('corepunch', self.directory)
        columns = analytics.REPORTS[analytics.DOWNLOADS]
        archive = self.directory / '12' / analytics.DOWNLOADS
        fixtures = {
            '2025-10-04_0_snapshot': [('2024-01-08', 'First-time download', '120'),
                                      ('2025-10-01', 'Redownload', '7')],
            '2025-11-30_1_daily': [('2025-10-01', 'Redownload', '8'),
                                   ('2025-11-29', 'First-time download', '4')],
        }
        for key, rows in fixtures.items():
            path = archive / key
            path.mkdir(parents=True)
            self.segment(key, columns, rows).rename(path / 'report.txt.gz')
        app = {'id': '12', 'attributes': {'name': 'Game'}}
        ongoing = {'id': 'new-request', 'attributes': {
            'accessType': 'ONGOING', 'stoppedDueToInactivity': False,
        }}
        report = {'id': 'new-report', 'attributes': {'name': analytics.DOWNLOADS}}
        current = {'id': 'daily', 'attributes': {'processingDate': '2025-11-30'}}
        stdout, stderr = StringIO(), StringIO()
        with patch.object(analytics, 'Analytics', return_value=client), \
                patch.object(analytics, 'CACHE', self.directory), \
                patch.object(client, 'list', side_effect=[[app], [ongoing], [report], [current]]), \
                redirect_stdout(stdout), redirect_stderr(stderr):
            self.assertEqual(analytics.main(['--exports', '--end', '2025-12-05']), 0, stderr.getvalue())
        self.assertIn('Available report history through 2025-12-05', stdout.getvalue())
        self.assertIn('may be incomplete', stdout.getvalue())
        game_row = next(line for line in stdout.getvalue().splitlines() if line.startswith('│ Game '))
        self.assertEqual(game_row.split('│')[4].strip(), '132')
        self.assertNotIn('*', stdout.getvalue())

    def test_live_metrics_show_zero_as_a_dash(self):
        client = analytics.Analytics('corepunch', self.directory)
        app = {'id': '12', 'attributes': {'name': 'Game'}}
        metrics = [
            {'measure': 'impressionsTotal', 'total': 2893, 'meetsThreshold': True},
            {'measure': 'pageViewCount', 'total': 88, 'meetsThreshold': True},
            {'measure': 'units', 'total': 29, 'meetsThreshold': True},
            {'measure': 'redownloads', 'total': 5, 'meetsThreshold': True},
            {'measure': 'proceeds', 'total': 0, 'meetsThreshold': True},
        ]
        result = {'appId': '12', 'startDate': '2024-01-01', 'endDate': END.isoformat(),
                  'result': {'results': metrics}}
        with patch.object(client, 'run', return_value=json.dumps(result)) as run:
            name, cells, notes, errors, _ = analytics.summarize_app(client, app, None, END, False, live=True)
            self.assertEqual((name, cells, notes, errors), ('Game', ['2,893', '88', '34', '-'], [], []))
            run.assert_called_once_with('analytics', 'metrics', '--app', '12',
                                        '--start', '2024-01-01', '--end', END.isoformat(),
                                        '--frequency', 'day', '--measures',
                                        'impressionsTotal,pageViewCount,units,redownloads,proceeds',
                                        '--output', 'json', web=True)

        metrics[3]['meetsThreshold'] = False
        metrics[4]['meetsThreshold'] = False
        with patch.object(client, 'run', return_value=json.dumps(result)):
            self.assertEqual(client.web_totals('12', None, END), ['2,893', '88', '≥29', '—'])

        for metric in metrics[:3]:
            metric['total'] = 0
        with patch.object(client, 'run', return_value=json.dumps(result)):
            self.assertEqual(client.web_totals('12', None, END), ['-', '-', '≥0', '—'])

    def test_exports_use_asc_environment_without_web_or_named_profile(self):
        app = {'id': '12', 'attributes': {'name': 'Game'}}
        with patch.object(analytics.subprocess, 'run') as run, \
                patch.object(analytics, 'CACHE', self.directory), \
                redirect_stdout(StringIO()), redirect_stderr(StringIO()):
            run.side_effect = [Mock(returncode=0, stdout=json.dumps({'data': data}))
                               for data in ([app], [])]
            self.assertEqual(analytics.main(['--exports']), 0)
        self.assertEqual([args[0] for args, _ in run.call_args_list], [
            ['asc', 'apps', 'list', '--paginate', '--output', 'json'],
            ['asc', 'analytics', 'requests', '--app', '12', '--paginate', '--output', 'json'],
        ])

    def test_default_requires_web_session_without_accessing_exports(self):
        client = Mock()
        client.web_session_active.return_value = False
        stderr = StringIO()
        with patch.object(analytics, 'Analytics', return_value=client), \
                patch.object(analytics, 'CACHE', self.directory), redirect_stderr(stderr):
            self.assertEqual(analytics.main(['--end', '2025-12-05']), 1)
        client.list.assert_not_called()
        self.assertIn('asc web auth login', stderr.getvalue())
        self.assertIn('--exports', stderr.getvalue())

    def test_live_failure_does_not_read_exports(self):
        client = Mock()
        client.web_totals.side_effect = analytics.AnalyticsError('session expired')
        app = {'id': '12', 'attributes': {'name': 'Game'}}
        name, cells, notes, errors, needs_enable = analytics.summarize_app(client, app, None, END, False, live=True)
        self.assertEqual((name, cells, notes, needs_enable), ('Game', ['—'] * 4, [], False))
        self.assertIn('session expired', errors[0])
        client.list.assert_not_called()

    def test_live_output_names_actual_start_and_propagates_errors(self):
        client = Mock()
        client.web_session_active.return_value = True
        client.list.return_value = [{'id': '12', 'attributes': {'name': 'Game'}}]
        client.web_totals.side_effect = analytics.AnalyticsError('session expired')
        stdout, stderr = StringIO(), StringIO()
        with patch.object(analytics, 'Analytics', return_value=client), \
                patch.object(analytics, 'CACHE', self.directory), \
                redirect_stdout(stdout), redirect_stderr(stderr):
            self.assertEqual(analytics.main(['--end', '2025-12-05']), 1)
        self.assertIn('2024-01-01 through 2025-12-05', stdout.getvalue())
        self.assertIn('session expired', stderr.getvalue())
        client.list.assert_called_once_with('apps', 'list')

    def test_export_formatting_shows_plain_counts_and_proceeds(self):
        self.assertEqual(analytics.format_metrics((0, None, 2, Decimal('-0.004'))),
                         ['-', '—', '2', '-'])
        self.assertEqual(analytics.format_metrics((Decimal('-2.50'),), offset=3),
                         ['-$2.50'])

    def test_proceeds_sum_refunds_without_multiplying_by_purchases(self):
        segment = self.segment('purchases', ('Proceeds in USD', 'Purchases'), [
            ('2026-12-04', '10.23', '2'),
            ('2026-12-04', '-0.43', '0'),
        ])
        self.assertEqual(analytics.read_batches(analytics.PURCHASES, [segment], START, END),
                         {START: (Decimal('9.80'),)})

    def test_missing_export_can_be_enabled_without_inventing_totals(self):
        client = Mock(cache=self.directory)
        client.list.side_effect = [[], [], []]
        client.run.side_effect = [json.dumps({'requestId': access, 'accessType': access, 'created': True})
                                  for access in ('ONGOING', 'ONE_TIME_SNAPSHOT')]
        app = {'id': '12', 'attributes': {'name': '銀河'}}
        name, cells, notes, errors, needs_enable = analytics.summarize_app(client, app, START, END, True)
        self.assertEqual(client.run.call_args_list, [
            call('analytics', 'request', '--app', '12', '--access-type', access,
                 '--reuse-existing', '--output', 'json')
            for access in ('ONGOING', 'ONE_TIME_SNAPSHOT')
        ])
        self.assertEqual(cells, ['—'] * 4)
        self.assertTrue(notes)
        self.assertFalse(errors)
        self.assertFalse(needs_enable)

    def test_table_shortens_metric_headers_and_keeps_full_app_names(self):
        long_name = 'Kestrel Frontier: Space Combat'
        table = analytics.render_table([('銀河', ['—'] * 4),
                                        (long_name, ['99', '42', '3', '$2.00'])])
        lines = table.splitlines()
        headers = [label.strip() for label in lines[1].split('│')[1:-1]]
        self.assertEqual(headers, ['App', 'Shows', 'PgViews', 'DnLoads', 'Revenue'])
        self.assertTrue(all(analytics.display_width(label) <= 8 for label in headers[1:]))
        self.assertEqual(lines[4].split('│')[1].strip(), long_name)
        self.assertEqual(len({analytics.display_width(line) for line in lines}), 1)


if __name__ == '__main__':
    unittest.main()
