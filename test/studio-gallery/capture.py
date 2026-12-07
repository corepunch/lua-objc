#!/usr/bin/env python3
"""Capture Luapp's real UIKit screens and one continuous App Preview take."""

import argparse
import os
from pathlib import Path
import shutil
import signal
import subprocess
import time


SHOTS = {
    'habit': 'light', 'platformer': 'dark', 'racing': 'light', 'prompt': 'light',
    'stats': 'light', 'source': 'dark', 'templates': 'light', 'projects': 'light',
}
CHAT_SHOTS = {'chat-draft': 'light', 'chat-sent': 'light', 'chat-reply': 'light', 'chat-followup': 'dark'}
CHAT_SHOTS.update({f'chat-compact-{stage}': 'light' for stage in ('draft', 'sent', 'reply', 'tested')})
CHAT_SHOTS.update({'chat-full-reply': 'light', 'chat-full-tested': 'light'})
EXTRA_SHOTS = {'platformer-cover': 'light'}
IPAD_SHOTS = {'ipad-habit-chat': 'light', 'racing-cover': 'light'}
GAME_TAKES = ('platformer', 'platformer-edited', 'racing', 'racing-edited')


def sim(*args, **kwargs):
    return subprocess.check_output(['xcrun', 'simctl', *args], text=True, timeout=90, **kwargs).strip()


def wait_for(predicate, description, timeout=20):
    deadline = time.monotonic() + timeout
    while time.monotonic() < deadline:
        if predicate():
            return
        time.sleep(0.1)
    raise RuntimeError(f'Timed out waiting for {description}')


def launch(device, app, output, scene, **environment):
    sim('launch', '--terminate-running-process', '--stderr=' + str(output / f'{scene}.log'),
        device, app, env={**os.environ, 'SIMCTL_CHILD_LUAPP_GALLERY_SCENE': scene,
                          'SIMCTL_CHILD_LUA_OBJC_INTERNAL_CAPTURE_MANUAL': '1', **environment})


def stills(device, app, container, output, family, scenes):
    for scene in scenes:
        appearance = (SHOTS | CHAT_SHOTS | EXTRA_SHOTS | IPAD_SHOTS)[scene]
        target = output / f'{scene}.png'
        if target.is_file():
            continue
        image, layout = container / 'tmp' / f'{scene}.png', container / 'tmp' / f'{scene}.json'
        for path in (image, layout):
            path.unlink(missing_ok=True)
        sim('ui', device, 'appearance', appearance)
        environment = {'SIMCTL_CHILD_LUA_OBJC_INTERNAL_SCREENSHOT': str(image),
                       'SIMCTL_CHILD_LUA_OBJC_INTERNAL_LAYOUT': str(layout)}
        # A presented sheet is sized by the device scene and needs native bounds.
        if family == 'ipad' and scene != 'templates':
            environment['SIMCTL_CHILD_LUA_OBJC_INTERNAL_CAPTURE_SIZE'] = '1376x1032'
        launch(device, app, output, scene, **environment)
        wait_for(image.is_file, f'{family} {scene} still')
        shutil.copyfile(image, target)
        shutil.copyfile(layout, target.with_suffix('.json'))
        print(f'{family}: {scene}', flush=True)


def record(device, app, container, output, codec, scene='preview'):
    take = output / f'{scene}-take.mov'
    if take.is_file():
        return
    sync = container / 'tmp' / 'luapp-preview'
    markers = {key: sync.with_suffix('.' + key) for key in ('ready', 'go', 'playing', 'done')}
    for marker in markers.values():
        marker.unlink(missing_ok=True)
    sim('ui', device, 'appearance', 'light')
    launch(device, app, output, scene, SIMCTL_CHILD_LUAPP_GALLERY_SYNC=str(sync))
    wait_for(markers['ready'].is_file, 'native preview')
    partial, log = output / 'preview-partial.mov', output / 'recorder.log'
    with log.open('w') as stream:
        process = subprocess.Popen(['xcrun', 'simctl', 'io', device, 'recordVideo',
                                    f'--codec={codec}', '--mask=ignored', '--force', str(partial)],
                                   stdout=stream, stderr=subprocess.STDOUT)
        try:
            wait_for(lambda: 'Recording started' in log.read_text(), 'video recorder')
            markers['go'].touch()
            wait_for(markers['playing'].is_file, 'first video beat')
            wait_for(markers['done'].is_file, 'last video beat', timeout=30)
            time.sleep(0.6)
        finally:
            if process.poll() is None:
                process.send_signal(signal.SIGINT)
            process.wait(timeout=15)
    assert partial.stat().st_size > 100_000, 'Native recording is empty'
    partial.replace(take)
    print(f'{take}: recorded', flush=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--device', required=True)
    parser.add_argument('--app', required=True)
    parser.add_argument('--family', choices=('iphone', 'ipad'), required=True)
    parser.add_argument('--out', type=Path, required=True)
    parser.add_argument('--only', choices=('stills', 'video'))
    parser.add_argument('--shot', choices=SHOTS | CHAT_SHOTS | EXTRA_SHOTS | IPAD_SHOTS, action='append', help='Capture specific stills only')
    parser.add_argument('--motion-games', action='store_true', help='Record both games before and after the example changes')
    parser.add_argument('--store-tracker', action='store_true', help='Record the native tracker chat, test, and GitHub sheet')
    parser.add_argument('--store-games', action='store_true', help='Record the native game chats and live previews')
    parser.add_argument('--codec', choices=('h264', 'hevc'), default='h264')
    args = parser.parse_args()
    video_only = args.motion_games or args.store_tracker or args.store_games
    if args.family != 'iphone' and (video_only or any(shot in CHAT_SHOTS for shot in args.shot or ())):
        parser.error('Motion gameplay and chat close-ups use the iPhone capture layout')
    if args.family != 'ipad' and any(shot in IPAD_SHOTS for shot in args.shot or ()):
        parser.error('iPad gallery shots require the iPad capture layout')
    output = args.out.resolve() / args.family
    output.mkdir(parents=True, exist_ok=True)
    container = Path(sim('get_app_container', args.device, args.app, 'data'))
    original = sim('ui', args.device, 'appearance')
    try:
        if args.motion_games:
            for name in GAME_TAKES:
                record(args.device, args.app, container, output, args.codec, f'preview-{name}')
        elif args.store_tracker:
            record(args.device, args.app, container, output, args.codec, 'preview-store-tracker')
        elif args.store_games:
            for game in ('platformer', 'racing'):
                record(args.device, args.app, container, output, args.codec, f'preview-{game}-chat')
        elif args.only != 'video':
            stills(args.device, args.app, container, output, args.family, args.shot or SHOTS)
        if not video_only and args.only != 'stills' and not args.shot:
            record(args.device, args.app, container, output, args.codec)
    except RuntimeError as err:
        error_file = container / 'Documents' / 'gallery-error.txt'
        if error_file.is_file():
            raise RuntimeError(error_file.read_text()) from err
        raise
    finally:
        sim('ui', args.device, 'appearance', original)


if __name__ == '__main__':
    main()
