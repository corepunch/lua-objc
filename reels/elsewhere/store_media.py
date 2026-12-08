#!/usr/bin/env python3
"""Render Elsewhere's localized App Store gallery and interactive-book preview.

Each <locale>/<device> capture directory needs five native PNGs in story order
(Discover, reader, typing, reply, book detail) named 01-*.png through 05-*.png.
For video, add source.mp4 and optionally timing.json with typing, submit, and
end times in seconds. Rendering uses Pillow, plus FFmpeg for video.
"""

import argparse
from hashlib import md5
import json
from pathlib import Path
import re
import subprocess
from tempfile import TemporaryDirectory

from PIL import Image, ImageChops, ImageDraw, ImageFont


FAMILIES = {
    'iphone': ((1320, 2868), (886, 1920)),
    'ipad': ((2064, 2752), (1200, 1600)),
}
COPY = {
    'en-US': {
        'badge': 'ELSEWHERE  /  INTERACTIVE STORIES',
        'headlines': ('Find your next story', 'Read together', 'You choose what happens',
                      'The story answers', 'Explore another world'),
        'input': ('YOU TYPE', 'Take the weather card'),
        'reply': ('THE STORY ANSWERS', 'Taken.'),
    },
    'de-DE': {
        'badge': 'ELSEWHERE  /  AUF DEUTSCH',
        'headlines': ('Geschichten auf Deutsch', 'Gemeinsam lesen', 'Ihr entscheidet',
                      'Die Geschichte antwortet', 'Neue Welten entdecken'),
        'input': ('DU SCHREIBST', 'Nimm die Wetterkarte'),
        'reply': ('DIE GESCHICHTE ANTWORTET', 'Genommen.'),
    },
}
PALETTES = ('#23162E', '#182538', '#392137', '#192D29', '#332520')
PAPER, GOLD, MINT = '#FFF7E9', '#F0BC87', '#A2E2C8'
FONT = Path('/System/Library/Fonts/Supplemental')
SERIF, UI = FONT / 'Georgia Bold.ttf', FONT / 'Arial Bold.ttf'
FPS = 30


def face(path, size):
    return ImageFont.truetype(str(path), size)


def fitting(draw, text, path, size, width):
    font = face(path, size)
    while draw.textlength(text, font=font) > width:
        size -= 2
        font = face(path, size)
    return font


def capture_files(directory):
    paths = []
    for i in range(1, 6):
        files = sorted(directory.glob(f'{i:02}-*.png'))
        if len(files) != 1:
            raise ValueError(f'{directory}: expected one PNG for shot {i}, found {len(files)}')
        paths.append(files[0])
    return paths


def callout(width, label, text, accent, *, active=False):
    height = round(width * .218)
    image = Image.new('RGBA', (width, height))
    draw = ImageDraw.Draw(image)
    draw.rounded_rectangle((1, 1, width - 2, height - 2), radius=round(width * .041),
                           fill=(24, 21, 39, 247), outline=accent, width=max(2, round(width * .004)))
    edge = round(width * .051)
    draw.text((edge, round(height * .20)), label, fill=accent, font=face(UI, round(width * .033)), anchor='lt')
    line = fitting(draw, text, SERIF, round(width * .080), width - 2 * edge - 12)
    baseline = round(height * .47)
    draw.text((edge, baseline), text, fill=PAPER, font=line, anchor='lt')
    if active:
        caret = edge + round(draw.textlength(text, font=line)) + 6
        draw.line((caret, baseline, caret, baseline + round(height * .35)), fill=accent, width=3)
    return image


def gallery_card(source, size, copy, index):
    w, h = size
    card = Image.new('RGB', size, PALETTES[index])
    draw = ImageDraw.Draw(card)
    inset = round(w * .065)
    headline = copy['headlines'][index]
    title = fitting(draw, headline, SERIF, round(w * .081), w - 2 * inset)
    badge = face(UI, round(w * .026))
    panel = index in (2, 3)
    bottom_title = index in (1, 4)
    if bottom_title:
        top, bottom = round(h * .027), round(h * .81)
        title_y = round(h * .895)
    else:
        top, bottom = round(h * .135), round(h * (.80 if panel else .973))
        title_y = round(h * .068)
    draw.text((inset, title_y - round(h * .031)), copy['badge'], fill=GOLD, font=badge, anchor='lt')
    draw.text((inset, title_y), headline, fill=PAPER, font=title, anchor='lt')

    ratio = min((w - inset * 2) / source.width, (bottom - top) / source.height)
    screen = source.resize((round(source.width * ratio), round(source.height * ratio)), Image.Resampling.LANCZOS)
    x = (w - screen.width) // 2
    y = top + (bottom - top - screen.height) // 2
    radius = round(w * .023)
    draw.rounded_rectangle((x - 3, y - 3, x + screen.width + 2, y + screen.height + 2), radius=radius,
                           fill='#78627F')
    mask = Image.new('L', screen.size)
    ImageDraw.Draw(mask).rounded_rectangle((0, 0, screen.width - 1, screen.height - 1), radius=radius, fill=255)
    card.paste(screen, (x, y), mask)
    if panel:
        label, text = copy['input' if index == 2 else 'reply']
        block = callout(w - 2 * inset, label, text, GOLD if index == 2 else MINT)
        card.paste(block, (inset, round(h * .85)), block)
    return card


def gallery(source, output, size, copy):
    dest = output / 'screenshots'
    dest.mkdir(parents=True, exist_ok=True)
    thumb_w = 220
    thumb_h = round(size[1] / size[0] * thumb_w)
    sheet = Image.new('RGB', (12 + 5 * (thumb_w + 12), thumb_h + 24), '#16101E')
    prior = []
    for i, path in enumerate(capture_files(source)):
        with Image.open(path) as original:
            screen = original.convert('RGB')
        if screen.size != size:
            raise ValueError(f'{path}: expected {size}, got {screen.size}')
        thumb = screen.resize((64, 64), Image.Resampling.BOX)
        if any(ImageChops.difference(thumb, other).getbbox() is None for other in prior):
            raise ValueError(f'{path}: capture is already used in this gallery')
        prior.append(thumb)
        card = gallery_card(screen, size, copy, i)
        card.save(dest / f'{path.stem}.jpg', quality=94, subsampling=0)
        sheet.paste(card.resize((thumb_w, thumb_h), Image.Resampling.LANCZOS), (12 + i * (thumb_w + 12), 12))
    sheet.save(output / 'Contact-Sheet.jpg', quality=94)


def timing(source, recording_duration):
    path = source / 'timing.json'
    points = json.loads(path.read_text()) if path.exists() else {'typing': 6.9, 'submit': 9.4}
    duration = float(points.get('end', min(recording_duration, 26)))
    if not 15 <= duration <= min(recording_duration, 30):
        raise ValueError(f'{source}: export must be 15–30 seconds and fit within the recording')
    start, submit = (float(points[key]) for key in ('typing', 'submit'))
    if not 0 < start < submit < duration - 1:
        raise ValueError(f'{source}: expected typing and submit within the recording')
    return start, submit, min(submit + 3, duration), duration


def preview(source, output, size, copy, ffmpeg):
    video = source / 'source.mp4'
    metadata = subprocess.run([ffmpeg, '-hide_banner', '-i', str(video)], capture_output=True, text=True).stderr
    match = re.search(r'Duration: (\d+):(\d+):(\d+(?:\.\d+)?)', metadata)
    if not match:
        raise ValueError(f'Cannot read recording {video}')
    hours, minutes, seconds = map(float, match.groups())
    start, submit, reply_end, duration = timing(source, hours * 3600 + minutes * 60 + seconds)

    w, h = size
    sw, sh, sy = (812, 1760, 144) if w == 886 else (1110, 1480, 109)
    sx = (w - sw) // 2
    width = round(w * .865)
    panel_y = round(h * .445)
    final = output / 'Elsewhere-App-Preview.mp4'
    with TemporaryDirectory(prefix='elsewhere-actions-') as scratch:
        work = Path(scratch)
        label, command = copy['input']
        for i in range(round((submit - start) * FPS)):
            visible = min(len(command), round(i / max(1, FPS * min(1.35, (submit - start) * .75)) * len(command)))
            callout(width, label, command[:visible], GOLD, active=visible < len(command)).save(work / f'{i:03}.png')
        label, reply = copy['reply']
        callout(width, label, reply, MINT).save(work / 'reply.png')
        headline = copy['headlines'][1]
        caption = Image.new('RGBA', (w, sy))
        draw = ImageDraw.Draw(caption)
        draw.text((sx, round(sy * .13)), copy['badge'], font=face(UI, 24), fill=GOLD, anchor='lt')
        draw.text((sx, round(sy * .43)), headline, font=face(SERIF, 51), fill=PAPER, anchor='lt')
        caption.save(work / 'headline.png')
        base = f'[0:v]setpts=PTS-STARTPTS,fps={FPS},scale={sw}:{sh}:flags=lanczos,setsar=1,pad={w}:{h}:{sx}:{sy}:color=0x1A1023[base]'
        slide = f'{panel_y}+20*max(0,1-(t-{start})/0.18)'
        filters = [base, '[base][3:v]overlay=0:0[title]', f'[1:v]setpts=PTS+{start}/TB[typing]',
                   f"[title][typing]overlay=(W-w)/2:y='{slide}':eof_action=pass:repeatlast=0:enable='gte(t,{start})*lt(t,{submit})'[action]",
                   f"[action][2:v]overlay=(W-w)/2:{panel_y}:enable='gte(t,{submit})*lt(t,{reply_end})'[out]"]
        subprocess.run([ffmpeg, '-nostdin', '-v', 'error', '-n', '-i', str(video), '-framerate', str(FPS),
                        '-i', str(work / '%03d.png'), '-i', str(work / 'reply.png'), '-i', str(work / 'headline.png'),
                        '-f', 'lavfi', '-i', 'anullsrc=r=44100:cl=stereo', '-filter_complex_threads', '2',
                        '-filter_complex', ';'.join(filters), '-map', '[out]', '-map', '4:a', '-t', str(duration), '-shortest',
                        '-c:v', 'libx264', '-threads', '4', '-preset', 'fast', '-profile:v', 'high', '-level:v', '4.0',
                        '-pix_fmt', 'yuv420p', '-b:v', '11M', '-maxrate', '12M', '-bufsize', '24M', '-c:a', 'aac',
                        '-b:a', '256k', '-movflags', '+faststart', str(final)], check=True)

    subprocess.run([ffmpeg, '-nostdin', '-v', 'error', '-xerror', '-i', str(final), '-map', '0:v:0',
                    '-map', '0:a:0', '-f', 'null', '-'], check=True)
    subprocess.run([ffmpeg, '-nostdin', '-v', 'error', '-n', '-i', str(final), '-frames:v', '1',
                    str(output / 'Poster.png')], check=True)
    (output / 'preview.json').write_text(json.dumps({
        'preview': final.name, 'dimensions': size, 'poster': '00:00:00:00',
        'checksum': md5(final.read_bytes(), usedforsecurity=False).hexdigest(),
    }, indent=2) + '\n')


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--captures', required=True, type=Path)
    parser.add_argument('--out', required=True, type=Path)
    parser.add_argument('--locale', choices=COPY, action='append')
    parser.add_argument('--family', choices=FAMILIES, action='append')
    parser.add_argument('--video', action='store_true', help='also render the App Preview and its frame-zero poster')
    parser.add_argument('--ffmpeg', default='ffmpeg')
    args = parser.parse_args()
    for locale in args.locale or COPY:
        for family in args.family or FAMILIES:
            source = args.captures / locale / family
            target = args.out / locale / family
            gallery_size, video_size = FAMILIES[family]
            gallery(source, target, gallery_size, COPY[locale])
            if args.video:
                preview(source, target, video_size, COPY[locale], args.ffmpeg)


if __name__ == '__main__':
    main()
