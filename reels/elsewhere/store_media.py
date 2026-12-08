#!/usr/bin/env python3
"""Render Elsewhere's localized App Store gallery and interactive-book preview.

Each <locale>/<device> capture directory needs five native PNGs in story order
(Discover, reader, typing, reply, book detail) named 01-*.png through 05-*.png.
For video, add source.mp4 and optionally timing.json with typing, submit, land,
and end times in seconds. Set land to the first settled transcript frame.
Rendering uses Pillow, plus FFmpeg for video.
"""

import argparse
from hashlib import md5
import json
from math import pi, sin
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
FLIGHT_FRAMES = 18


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


def callout(width, label, text, accent):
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
    land = float(points.get('land', submit + .65))
    if not 0 < start < submit < land < duration - 1:
        raise ValueError(f'{source}: expected typing, submit, and settled transcript in that order')
    return start, submit, land, duration


def camera_filter(size, start, submit, land):
    w, h = size
    phone = w == 886
    sw, sh, sy = (812, 1760, 144) if phone else (1110, 1480, 109)
    sx = (w - sw) // 2
    typing_scale = .92 if phone else 1.38
    reply_scale = .60 if phone else .92
    reply_anchor = .44 if phone else .02

    def ease(at, seconds):
        progress = f'clip((on/{FPS}-{at})/{seconds},0,1)'
        return f'({progress})*({progress})*(3-2*({progress}))'

    arrival = ease(round(start - .30, 2), .55)
    departure = ease(round(submit - .72, 2), .50)
    reply_start = round(land + .16, 2)
    reply_in = ease(reply_start, .45)
    reply_out = ease(round(land + 2.4, 2), .5)
    # Keep the composer in view as the real keyboard pushes it up. A crop
    # anchored to the bottom follows the field in both keyboard states.
    zoom = f'1+{typing_scale}*({arrival})*(1-({departure}))+{reply_scale}*({reply_in})*(1-({reply_out}))'
    x = '(iw-iw/zoom)*.012'
    y = f'(ih-ih/zoom)*if(gte(on/{FPS},{reply_start}),{reply_anchor},1)'
    return (f'[0:v]setpts=PTS-STARTPTS,fps={FPS},scale={sw*2}:{sh*2}:flags=lanczos,'
            f"zoompan=z='{zoom}':x='{x}':y='{y}':d=1:s={sw}x{sh}:fps={FPS},"
            f'setsar=1,pad={w}:{h}:{sx}:{sy}:color=0x1A1023[base]'), sx, sy


def flight_geometry(size, locale):
    if size[0] == 886:
        return (88, 1241, 362, 54), (92, 1268), (108, 1072), 32
    target_y = 615 if locale == 'de-DE' else 584
    return (71, 1104, 251, 42), (75, 1127), (84, target_y), 21


def flight_frames(directory, size, command, origin, destination, base_size):
    width, _ = size

    def point(t):
        p = t * t * (3 - 2 * t)
        arc = sin(pi * t)
        return (origin[0] + (destination[0] - origin[0]) * p + width * .133 * arc,
                origin[1] + (destination[1] - origin[1]) * p - 36 * arc)

    for frame in range(FLIGHT_FRAMES):
        t = frame / (FLIGHT_FRAMES - 1)
        lift = sin(pi * t)
        x, y = point(t)
        image = Image.new('RGBA', size)
        draw = ImageDraw.Draw(image)
        for delay, radius in ((.18, 3), (.09, 5)):
            if t > delay:
                tx, ty = point(t - delay)
                draw.ellipse((tx-radius, ty-radius, tx+radius, ty+radius), fill=(240, 188, 135, round(165 * lift)))
        font = face(SERIF, base_size + round(21 * lift))
        bounds = draw.textbbox((x, y), command, font=font, anchor='lm')
        padding = round(12 * lift)
        chip = (bounds[0]-padding, bounds[1]-padding, bounds[2]+padding, bounds[3]+padding)
        if padding:
            draw.rounded_rectangle(chip, radius=padding, fill=(37, 26, 47, round(239 * lift)),
                                   outline=(240, 188, 135, round(236 * lift)), width=2)
        draw.text((x, y), command, font=font, fill=PAPER, anchor='lm')
        image.save(directory / f'{frame:03}.png')


def preview(source, output, size, locale, ffmpeg):
    copy = COPY[locale]
    video = source / 'source.mp4'
    metadata = subprocess.run([ffmpeg, '-hide_banner', '-i', str(video)], capture_output=True, text=True).stderr
    match = re.search(r'Duration: (\d+):(\d+):(\d+(?:\.\d+)?)', metadata)
    if not match:
        raise ValueError(f'Cannot read recording {video}')
    hours, minutes, seconds = map(float, match.groups())
    start, submit, land, source_end = timing(source, hours * 3600 + minutes * 60 + seconds)
    send_at = round(submit - .06, 2)
    arrival = send_at + FLIGHT_FRAMES / FPS
    duration = min(30, source_end - land + arrival)
    final = output / 'Elsewhere-App-Preview.mp4'
    output.mkdir(parents=True, exist_ok=True)
    base, x, height = camera_filter(size, start, submit, land)
    with TemporaryDirectory(prefix='elsewhere-preview-') as scratch:
        work = Path(scratch)
        mask, origin, destination, letter_size = flight_geometry(size, locale)
        flight_frames(work, size, copy['input'][1], origin, destination, letter_size)
        mx, my, mw, mh = mask
        inputs = [ffmpeg, '-nostdin', '-v', 'error', '-n', '-i', str(video),
                  '-framerate', str(FPS), '-i', str(work / '%03d.png')]
        # Stretch a short portion of the live pre-send clip while the command
        # moves. Cut back once the native transcript has scrolled into place.
        filters = [base, '[base]split=3[ready][transition][result]',
                   f'[ready]trim=end={send_at},setpts=PTS-STARTPTS[before]',
                   f'[transition]trim=start={submit-.20}:end={send_at},setpts=4*(PTS-STARTPTS),fps={FPS},'
                   f'tpad=stop_mode=clone:stop_duration=0.3,trim=end_frame={FLIGHT_FRAMES},'
                   f'drawbox=x={mx}:y={my}:w={mw}:h={mh}:color=0x19191B:t=fill[clear]',
                   '[clear][1:v]overlay=0:0:shortest=1[flight]',
                   f'[result]trim=start={land}:end={source_end},setpts=PTS-STARTPTS[after]',
                   '[before][flight][after]concat=n=3:v=1:a=0[edit]']
        previous = 'edit'
        reply_end = min(arrival + 4, duration)
        beats = ((0, start, copy['headlines'][1]), (start, arrival, copy['headlines'][2]),
                 (arrival, reply_end, copy['headlines'][3]), (reply_end, duration + 1, copy['headlines'][4]))
        for i, (begin, end, headline) in enumerate(beats, 2):
            path = work / f'caption-{i}.png'
            caption = Image.new('RGBA', (size[0], height))
            draw = ImageDraw.Draw(caption)
            draw.text((x, round(height * .13)), copy['badge'], font=face(UI, 24), fill=GOLD, anchor='lt')
            draw.text((x, round(height * .43)), headline, font=face(SERIF, 51), fill=PAPER, anchor='lt')
            caption.save(path)
            inputs += ['-i', str(path)]
            current = f'caption{i}'
            filters.append(f"[{previous}][{i}:v]overlay=0:0:enable='gte(t,{begin})*lt(t,{end})'[{current}]")
            previous = current
        subprocess.run(inputs + [
                        '-f', 'lavfi', '-i', 'anullsrc=r=44100:cl=stereo', '-filter_complex_threads', '2',
                        '-filter_complex', ';'.join(filters), '-map', f'[{previous}]',
                        '-map', f'{len(beats) + 2}:a', '-t', str(duration), '-shortest', '-r', str(FPS), '-fps_mode', 'cfr',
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
    parser.add_argument('--kind', choices=('gallery', 'preview', 'all'), default='gallery')
    parser.add_argument('--ffmpeg', default='ffmpeg')
    args = parser.parse_args()
    for locale in args.locale or COPY:
        for family in args.family or FAMILIES:
            source = args.captures / locale / family
            target = args.out / locale / family
            gallery_size, video_size = FAMILIES[family]
            if args.kind != 'preview':
                gallery(source, target, gallery_size, COPY[locale])
            if args.kind != 'gallery':
                preview(source, target, video_size, locale, args.ffmpeg)


if __name__ == '__main__':
    main()
