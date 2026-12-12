#!/usr/bin/env python3
"""Show portfolio metrics from App Store Connect Analytics."""

import argparse
from concurrent.futures import ThreadPoolExecutor
import csv
from datetime import date, timedelta
from decimal import Decimal
import gzip
import json
from pathlib import Path
import subprocess
import sys
import unicodedata


DISCOVERY = 'App Store Discovery and Engagement Standard'
DOWNLOADS = 'App Downloads Standard'
PURCHASES = 'App Store Purchases Standard'
REPORTS = {
    DISCOVERY: ('Event', 'Page Type', 'Counts'),
    DOWNLOADS: ('Download Type', 'Counts'),
    PURCHASES: ('Proceeds in USD',),
}
CACHE = Path(__file__).resolve().parents[2] / 'build' / 'app-store-analytics'
WORKERS = 4
WEB_HISTORY_START = date(2024, 1, 1)
WEB_MEASURES = ('impressionsTotal', 'pageViewCount', 'units', 'redownloads', 'proceeds')


class AnalyticsError(Exception):
    pass


class Analytics:
    def __init__(self, profile, cache):
        self.command = ['asc', '--profile', profile]
        self.cache = cache

    def run(self, *args, web=False):
        command = ['asc', '--read-only', 'web'] if web else self.command
        try:
            result = subprocess.run([*command, *args], capture_output=True,
                                    text=True, timeout=120, stdin=subprocess.DEVNULL)
        except FileNotFoundError as error:
            raise AnalyticsError('Install the App Store Connect CLI (asc) to continue.') from error
        except subprocess.TimeoutExpired as error:
            raise AnalyticsError(f"asc {' '.join(args[:3])} timed out.") from error
        if result.returncode:
            raise AnalyticsError(result.stderr.strip() or f'asc exited with status {result.returncode}.')
        return result.stdout

    def list(self, *args):
        return json.loads(self.run(*args, '--paginate', '--output', 'json'))['data']

    def web_session_active(self):
        try:
            return json.loads(self.run('auth', 'status', '--output', 'json', web=True)).get('authenticated') is True
        except (AnalyticsError, ValueError):
            return False

    def web_totals(self, app_id, start, end):
        start = start or WEB_HISTORY_START
        # Monthly buckets can include activity after the requested end date.
        result = json.loads(self.run('analytics', 'metrics', '--app', app_id, '--start', start.isoformat(),
                                     '--end', end.isoformat(), '--frequency', 'day',
                                     '--measures', ','.join(WEB_MEASURES), '--output', 'json', web=True),
                            parse_float=Decimal)
        if (result['appId'], result['startDate'], result['endDate']) != (app_id, start.isoformat(), end.isoformat()):
            raise AnalyticsError('App Store Connect returned a different app or date range.')
        totals = {metric['measure']: metric['total'] for metric in (result['result']['results'] or ())
                  if metric.get('meetsThreshold') is True and metric.get('total') is not None}
        downloads = [totals[key] for key in ('units', 'redownloads') if key in totals]
        cells = format_metrics((totals.get('impressionsTotal'), totals.get('pageViewCount'),
                                sum(downloads) if downloads else None, totals.get('proceeds')))
        if len(downloads) == 1:
            cells[2] = '≥' + ('0' if cells[2] == '-' else cells[2])
        return cells

    def segments(self, path, request_id, instance_id):
        # asc publishes a complete instance directory atomically. Instance IDs
        # identify immutable batches, including when Apple publishes corrections.
        if not path.is_dir():
            if request_id is None:
                raise AnalyticsError(f'Archived report disappeared during the run: {path}')
            path.parent.mkdir(parents=True, exist_ok=True)
            try:
                self.run('analytics', 'download', '--request-id', request_id,
                         '--instance-id', instance_id, '--all-segments', '--output-dir', str(path))
            except AnalyticsError:
                if not path.is_dir():
                    raise
        files = sorted(path.glob('*.gz'))
        if not files:
            raise AnalyticsError(f'No report segments in {path}.')
        return files


def row_metrics(report, row):
    if report == DISCOVERY:
        page = row['Event'] == 'Page view' and row['Page Type'] in ('Product page', 'Store sheet')
        count = int(row['Counts'])
        return count if page or row['Event'] == 'Impression' else 0, count if page else 0
    if report == DOWNLOADS:
        count = int(row['Counts']) if row['Download Type'] in ('First-time download', 'Redownload') else 0
        return (count,)
    return (Decimal(row['Proceeds in USD']),)


def read_batches(report, segments, start, end):
    batches = {}
    required = {'Date', *REPORTS[report]}
    for path in segments:
        with gzip.open(path, 'rt', encoding='utf-8-sig', newline='') as stream:
            rows = csv.DictReader(stream, delimiter='\t')
            missing = required.difference(rows.fieldnames or ())
            if missing:
                raise AnalyticsError(f"{report} is missing columns {', '.join(sorted(missing))}.")
            for row in rows:
                day = date.fromisoformat(row['Date'])
                if day <= end and (start is None or day >= start):
                    metrics = row_metrics(report, row)
                    batches[day] = tuple(a + b for a, b in zip(batches.get(day, (0,) * len(metrics)), metrics))
    return batches


def latest_batches(client, app_id, sources, report_name, start, end):
    archive = client.cache / app_id / report_name
    # Apple expires instances after 35 days. Keep previously downloaded batches
    # in the totals even when that instance or request drops out of the API.
    instances = {path.name: None for path in archive.glob('????-??-??_[01]_*') if path.is_dir()}
    for ongoing, request_id, report_id in sources:
        for instance in client.list('analytics', 'instances', 'list', '--report-id',
                                    report_id, '--granularity', 'DAILY'):
            processing = instance['attributes']['processingDate']
            key = f"{processing}_{int(ongoing)}_{instance['id']}"
            instances[key] = request_id

    # A newer processing date supersedes all rows for the affected activity day.
    # Ongoing exports take precedence over a snapshot from the same processing day.
    batches = {}
    for key in sorted(instances, reverse=True):
        processing, _, instance_id = key.split('_', 2)
        if start is not None and date.fromisoformat(processing) < start:
            break
        files = client.segments(archive / key, instances[key], instance_id)
        for day, metrics in read_batches(report_name, files, start, end).items():
            batches.setdefault(day, metrics)
        if start is not None and len(batches) == (end - start).days + 1:
            break
    return batches


def format_metrics(totals, offset=0, suffix=''):
    cells = []
    for column, total in enumerate(totals, offset):
        if total is None:
            cells.append('—')
        elif total == 0 or (column == 3 and round(total, 2) == 0):
            cells.append('-')
        elif column == 3:
            amount = f'-${abs(total):,.2f}' if total < 0 else f'${total:,.2f}'
            cells.append(amount + suffix)
        else:
            cells.append(f'{total:,}' + suffix)
    return cells


def summarize_app(client, app, start, end, enable, live=False):
    name = app['attributes']['name']
    app_id = app['id']
    cells = ['—'] * 4
    errors = []
    notes = []
    if live:
        try:
            return name, client.web_totals(app_id, start, end), notes, errors, False
        except (AnalyticsError, KeyError, TypeError, ValueError, ArithmeticError) as error:
            return name, cells, notes, [f'Live Analytics unavailable — {error}'], False

    try:
        requests = client.list('analytics', 'requests', '--app', app_id)
        active_requests = [(request['id'], request['attributes']['accessType']) for request in requests
                           if not request['attributes']['stoppedDueToInactivity']]
        active_types = {access for _, access in active_requests}
        for access, label in (('ONGOING', 'ongoing export'), ('ONE_TIME_SNAPSHOT', 'historical export')):
            if enable and access not in active_types:
                try:
                    request = json.loads(client.run('analytics', 'request', '--app', app_id,
                                                    '--access-type', access, '--reuse-existing',
                                                    '--output', 'json'))
                    active_requests.append((request['requestId'], access))
                    active_types.add(access)
                    if request['created']:
                        notes.append(f'{name} — {label} requested. Apple is preparing reports.')
                except AnalyticsError as error:
                    errors.append(f'Could not request {label} — {error}')
        sources = {report: [] for report in REPORTS}
        for request_id, access in active_requests:
            reports = client.list('analytics', 'reports', 'list', '--request-id', request_id,
                                  '--name', ','.join(REPORTS))
            for report in reports:
                if report['attributes']['name'] in sources:
                    sources[report['attributes']['name']].append((access == 'ONGOING', request_id, report['id']))
    except (AnalyticsError, KeyError, ValueError) as error:
        return name, cells, notes, [*errors, str(error)], False

    for report, offset in ((DISCOVERY, 0), (DOWNLOADS, 2), (PURCHASES, 3)):
        try:
            batches = latest_batches(client, app_id, sources[report], report, start, end)
            if batches:
                totals = tuple(map(sum, zip(*batches.values())))
                cells[offset:offset + len(totals)] = format_metrics(totals, offset, '*')
        except (AnalyticsError, OSError, KeyError, ValueError, ArithmeticError, csv.Error) as error:
            errors.append(f'{report} — {error}')
    return name, cells, notes, errors, len(active_types) < 2


def display_width(text):
    return sum(2 if unicodedata.east_asian_width(char) in ('W', 'F') else 1
               for char in text if unicodedata.category(char) not in ('Mn', 'Me', 'Cf'))


def render_table(apps):
    header = ('App', 'Shows', 'PgViews', 'DnLoads', 'Revenue')
    rows = [header, *[(' '.join(name.split()), *cells) for name, cells in apps]]
    widths = [max(map(display_width, column)) for column in zip(*rows)]

    def border(left, joint, right):
        return left + joint.join('─' * (width + 2) for width in widths) + right

    def line(values):
        cells = []
        for index, (value, width) in enumerate(zip(values, widths)):
            pad = ' ' * (width - display_width(value))
            cells.append(' ' + (pad + value if index else value + pad) + ' ')
        return '│' + '│'.join(cells) + '│'

    return '\n'.join([border('┌', '┬', '┐'), line(header), border('├', '┼', '┤'),
                      *map(line, rows[1:]), border('└', '┴', '┘')])


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--profile', default='corepunch', help='asc profile (default: corepunch)')
    parser.add_argument('--days', type=int, help='limit to this many calendar days (default: all available history)')
    parser.add_argument('--end', type=date.fromisoformat, default=date.today() - timedelta(days=1),
                        help='last day to include in YYYY-MM-DD format (default: yesterday)')
    parser.add_argument('--enable', action='store_true',
                        help='request missing ongoing and historical Apple exports (requires Admin)')
    parser.add_argument('--exports', action='store_true', help='read and archive downloadable reports')
    args = parser.parse_args(argv)
    if args.days is not None and not 1 <= args.days <= args.end.toordinal():
        parser.error('--days must be positive and within the calendar')
    if args.end >= date.today():
        parser.error('--end must be before today')
    start = args.end - timedelta(days=args.days - 1) if args.days is not None else None

    exports = args.exports or args.enable
    if not exports and args.profile != 'corepunch':
        parser.error('the live web session is not scoped by --profile; use corepunch or explicitly select --exports')
    if not exports and (args.end < WEB_HISTORY_START or (start is not None and start < WEB_HISTORY_START)):
        parser.error(f'this command supports live Analytics from {WEB_HISTORY_START}; choose a later date range')

    try:
        CACHE.mkdir(mode=0o700, parents=True, exist_ok=True)
        client = Analytics(args.profile, CACHE)
        if not exports and not client.web_session_active():
            raise AnalyticsError('Live Analytics requires an authenticated Apple web session. '
                                 'Run `asc web auth status` and, if needed, `asc web auth login`; '
                                 'use --exports only if incomplete downloadable reports are acceptable.')
        apps = client.list('apps', 'list')
    except (AnalyticsError, OSError, KeyError, ValueError) as error:
        print(error, file=sys.stderr)
        return 1
    if not apps:
        print('No apps found in App Store Connect.')
        return 0

    live = not exports
    source = 'the live dashboard' if live else 'downloadable reports'
    print(f'Fetching analytics for {len(apps)} apps from {source}…', file=sys.stderr, flush=True)
    apps.sort(key=lambda app: app['attributes']['name'].casefold())
    with ThreadPoolExecutor(max_workers=WORKERS) as pool:
        futures = [pool.submit(summarize_app, client, app, start, args.end, args.enable, live) for app in apps]
        summaries = [future.result() for future in futures]

    period = (start or WEB_HISTORY_START).isoformat() if live else (start.isoformat() if start else 'Available report history')
    print(f'App Store Analytics | {period} through {args.end} | Worldwide')
    print(render_table((name, cells) for name, cells, *_ in summaries))
    print('Revenue is estimated App Store proceeds. Apple may revise recent figures.')
    if any('*' in cell for _, cells, *_ in summaries for cell in cells):
        print('* Downloadable report totals may be incomplete and can lag behind the live dashboard.')
    elif exports:
        print('Downloadable reports may be incomplete and can lag behind the live dashboard.')
    if any(cell.startswith('≥') for _, cells, *_ in summaries for cell in cells):
        print('≥ Apple supplied only one of first-time downloads and redownloads.')
    if any('—' in cells for _, cells, *_ in summaries):
        print('— Apple did not supply a usable value for the selected period.')
    missing = sum(needs_enable for _, _, _, _, needs_enable in summaries)
    if missing and not args.enable:
        print(f'{missing} apps are missing an ongoing or historical export. Run again with --enable to request them.')

    for name, _, notes, errors, _ in summaries:
        for note in notes:
            print(note, file=sys.stderr)
        for error in errors:
            print(f'{name} — {error}', file=sys.stderr)
    return int(any(errors for _, _, _, errors, _ in summaries))


if __name__ == '__main__':
    sys.exit(main())
