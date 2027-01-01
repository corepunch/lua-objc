#!/usr/bin/env python3
"""Render Elsewhere's 30-second vertical campaign: footage, the recreated reader and a beat-matched score."""

from __future__ import annotations

import argparse
from dataclasses import dataclass
from functools import lru_cache
import json
from math import cos, exp, floor, radians, sin
import os
from pathlib import Path
import shutil
import subprocess
from tempfile import TemporaryDirectory

from PIL import Image, ImageChops, ImageDraw, ImageFilter, ImageFont, ImageOps

from campaign_audio import mix


HERE = Path(__file__).resolve().parent
APP = HERE.parents[1] / 'apps/adventure-arena'
ICON = APP / 'Assets.xcassets/AppIcon.appiconset/AppIcon.png'
W, H, FPS = 1080, 1920, 30
SIZE = W, H
# Cuts land on beats and major interface changes can use eighth notes.
BPM = 120
BEAT = 60 / BPM
BAR = 4 * BEAT
SYSTEM_FONT = '/System/Library/Fonts/SFNS.ttf'
REGULAR, MEDIUM, SANS, HEAVY = 'Regular', 'Medium', 'Semibold', 'Bold'
WHITE = (217, 217, 222)
BRIGHT = (246, 246, 248)
MUTED = (142, 142, 147)
ACCENT = (10, 132, 255)
BORDER = (44, 44, 46)
PAGE = (0, 0, 0)
COMPOSER = (22, 22, 24)
TOOLBAR_HEIGHT = 183
# The kinetic titles of the opening, the library and the closer share one center line.
TITLE_CENTER = 880
OVERLAY = (48, 1228, 1032, 1800)
OVERLAY_SHOTS = ('hero', 'choice', 'payoff', 'solo')
FLIGHT = .32
SCROLL = .38
WHIP = {'in': .2, 'out': .1}
READER_SHOTS = ('door', 'demo')
FOCUS_HALF = .30
FOCUS_BLEND_HALF = .10
FOCUS_BLUR = 34
WALL = {'columns': 6, 'cover': (300, 450), 'pitch': (330, 480), 'canvas': (1980, 2640), 'angle': -12}


def bound(value):
    return max(0, min(1, value))


def progress(t, start, duration):
    return bound((t - start) / duration)


def smooth(p):
    return p * p * (3 - 2 * p)


def out_cubic(p):
    return 1 - (1 - bound(p)) ** 3


def in_cubic(p):
    return bound(p) ** 3


def out_back(p, overshoot=1.70158):
    p = bound(p) - 1
    return 1 + (overshoot + 1) * p ** 3 + overshoot * p ** 2


def rgba(color, opacity=1):
    return color + (round(255 * bound(opacity)),)


def fade(image, opacity):
    if opacity >= 1:
        return image
    image = image.copy()
    image.putalpha(image.getchannel('A').point(lambda alpha: round(alpha * bound(opacity))))
    return image


@lru_cache(maxsize=256)
def font(face, size):
    system_face = ImageFont.truetype(SYSTEM_FONT, max(1, round(size)))
    system_face.set_variation_by_name(face)
    return system_face


def fit(lines, face, size, width):
    while size > 1:
        candidate = font(face, size)
        if all(candidate.getlength(line) <= width for line in lines):
            return candidate
        size -= 2
    raise ValueError(f'Text does not fit within {width}px: {lines}')


def wrap(text, face, width):
    lines = ['']
    for word in text.split():
        trial = f'{lines[-1]} {word}'.strip()
        if lines[-1] and face.getlength(trial) > width:
            lines.append(word)
        else:
            lines[-1] = trial
    return lines


def rounded_mask(size, radius):
    mask = Image.new('L', size)
    ImageDraw.Draw(mask).rounded_rectangle((0, 0, size[0] - 1, size[1] - 1), radius=radius, fill=255)
    return mask


# Kinetic type ---------------------------------------------------------------

@lru_cache(maxsize=96)
def sprite(text, face, size, color=BRIGHT, shadow=.6):
    """A title word or line with a soft drop shadow, centered on its baseline midpoint."""
    typeface = font(face, size)
    ascent, descent = typeface.getmetrics()
    pad = round(size * .45)
    width = round(typeface.getlength(text)) + 2 * pad
    height = ascent + descent + 2 * pad
    ink = Image.new('L', (width, height))
    ImageDraw.Draw(ink).text((width / 2, pad + ascent), text, font=typeface, fill=255, anchor='ms')
    image = Image.new('RGBA', (width, height), PAGE + (0,))
    image.putalpha(ink.filter(ImageFilter.GaussianBlur(size * .16)).point(lambda a: round(a * shadow)))
    image.paste(Image.new('RGBA', image.size, color + (255,)), (0, round(size * .04)), ink)
    return image, pad + ascent


def place(frame, art, x, baseline, scale=1, opacity=1):
    image, origin = art
    if opacity <= 0 or scale <= 0:
        return
    if abs(scale - 1) > .004:
        image = image.resize((max(1, round(image.width * scale)), max(1, round(image.height * scale))),
                             Image.Resampling.BICUBIC)
        origin *= scale
    image = fade(image, opacity)
    frame.paste(image, (round(x - image.width / 2), round(baseline - origin)), image)


def slam(t, at, leave=None):
    """Scale and opacity of a title that punches in on a beat and blows out on another."""
    if t < at:
        return 0, 0
    scale = 1.55 - .55 * out_back(progress(t, at, .34), 2.2)
    opacity = progress(t, at, .1)
    if leave is not None and t >= leave:
        exit = in_cubic(progress(t, leave, .24))
        scale *= 1 + .35 * exit
        opacity *= 1 - exit
    return scale, opacity


def title_block(frame, lines, t, beats, leave=None, size=124, face=HEAVY, center=TITLE_CENTER):
    typeface = fit(lines, face, size, 940)
    step = round(typeface.size * 1.08)
    top = center - step * (len(lines) - 1) / 2 + typeface.size * .36
    for index, (line, at) in enumerate(zip(lines, beats)):
        scale, opacity = slam(t, at, leave)
        place(frame, sprite(line, face, typeface.size), W / 2, top + index * step, scale, opacity)


# Camera ---------------------------------------------------------------------

def zoomed(image, scale):
    if abs(scale - 1) < .001:
        return image
    width, height = W / scale, H / scale
    left, top = (W - width) / 2, (H - height) / 2
    return image.resize(SIZE, Image.Resampling.BILINEAR, box=(left, top, left + width, top + height))


def camera(image, scale, blur):
    """Zoom the base layer; a radial zoom blur sells the whip between shots."""
    if blur < .04:
        return zoomed(image, scale)
    result = zoomed(image, scale)
    for step in range(1, 5):
        result = Image.blend(result, zoomed(image, scale * (1 + .0125 * blur * step)), 1 / (step + 1))
    return result


def whip(t, duration, enter, leave):
    scale, blur = 1, 0
    if enter and t < WHIP['in']:
        p = out_cubic(t / WHIP['in'])
        scale *= 1.16 - .16 * p
        blur = max(blur, 1 - p)
    last = duration - 1 / FPS
    if leave and t > last - WHIP['out']:
        p = in_cubic((t - (last - WHIP['out'])) / WHIP['out'])
        scale *= 1 + .14 * p
        blur = max(blur, p)
    return scale, blur


def reader_boundary(shots, index):
    if not 0 < index < len(shots):
        return False
    outgoing, incoming = shots[index - 1:index + 1]
    return (('file' in outgoing and incoming['id'] in READER_SHOTS)
            or ('file' in incoming and outgoing['id'] in READER_SHOTS))


def defocus(image, amount):
    if amount <= 0:
        return image
    return zoomed(image, 1 + .08 * amount).filter(ImageFilter.GaussianBlur(FOCUS_BLUR * amount))


def focus_mix(outgoing, incoming, delta):
    """Defocus the outgoing shot, dissolve at peak blur, then refocus the incoming shot."""
    ramp = FOCUS_HALF - FOCUS_BLEND_HALF
    mix = smooth(progress(delta, -FOCUS_BLEND_HALF, 2 * FOCUS_BLEND_HALF))
    if mix <= 0:
        return defocus(outgoing, smooth(progress(delta, -FOCUS_HALF, ramp)))
    if mix >= 1:
        return defocus(incoming, smooth(1 - progress(delta, FOCUS_BLEND_HALF, ramp)))
    return Image.blend(defocus(outgoing, 1), defocus(incoming, 1), mix)


def pulse(moment):
    """Footage breathes with the kick: a hard push on each bar and a lighter one mid-bar."""
    bar = moment - floor(moment / BAR) * BAR
    half = bar - 2 * BEAT if bar >= 2 * BEAT else None
    push = .016 * exp(-bar / .16)
    if half is not None:
        push += .008 * exp(-half / .14)
    return 1 + push


# Recreated reader -----------------------------------------------------------

@dataclass(frozen=True)
class Line:
    text: str
    kind: str = 'story'
    start: float | None = None
    duration: float = .5
    send: float | None = None

    @property
    def arrival(self):
        return self.send if self.send is not None else self.start


@dataclass(frozen=True)
class Sheet:
    """Transcript layout for the full-screen reader or text over footage."""
    width: int
    height: int
    body: tuple
    margin: int
    styles: tuple
    gap: int
    indent: int
    pad: tuple
    composer: tuple
    input_size: int
    anchor: str
    overlay: bool

    def style(self, kind):
        return dict(self.styles)[kind]


PAGE_SHEET = Sheet(W, H, (TOOLBAR_HEIGHT, 1672), 86,
                   (('story', (REGULAR, 61, WHITE)), ('scene', (SANS, 75, WHITE)),
                    ('action', (MEDIUM, 56, MUTED)), ('reply', (REGULAR, 63, WHITE)),
                    ('item', (REGULAR, 47, MUTED))),
                   35, 36, (28, 40), (56, 1692, 1024, 1839), 48, 'top', False)
OVERLAY_SHEET = Sheet(OVERLAY[2] - OVERLAY[0], OVERLAY[3] - OVERLAY[1], (22, 458), 44,
                      (('story', (HEAVY, 52, BRIGHT)), ('reply', (HEAVY, 52, BRIGHT)),
                       ('action', (HEAVY, 46, BRIGHT))),
                      12, 0, (4, 6), (24, 470, 960, 548), 46, 'bottom', True)


@lru_cache(maxsize=256)
def entry(sheet, text, kind):
    face_type, size, color = sheet.style(kind)
    face = font(face_type, size)
    marker = 35 if kind == 'action' else 0
    indent = sheet.indent if kind in ('story', 'reply') else 0
    lines = wrap(text, face, sheet.width - 2 * sheet.margin - marker - indent)
    return face, color, lines, round(size * 1.30) * len(lines) + sheet.gap


def chevron(draw, x, y, color, points_right=True, size=12, width=5):
    direction = 1 if points_right else -1
    draw.line(((x, y - size), (x + round(size * .92) * direction, y), (x, y + size)), fill=color, width=width,
              joint='curve')


def ink_center(face, text, top):
    _, ink_top, _, ink_bottom = face.getbbox(text, anchor='la')
    return round(top + (ink_top + ink_bottom) / 2)


def words_of(lines):
    for index, line in enumerate(lines):
        offset = 0
        for word in line.split(' '):
            yield index, offset, word
            offset += len(word) + 1


def reader_text(draw, sheet, position, text, face, color, anchor, opacity=1):
    draw.text(position, text, font=face, fill=rgba(color, opacity), anchor=anchor,
              stroke_width=3 if sheet.overlay else 0, stroke_fill=rgba((10, 10, 14), .8 * opacity))


def draw_entry(draw, sheet, row, t, y, opacity=1):
    """Prose arrives word by word, rising into place; saved commands keep their chevron."""
    face, color, lines, _ = entry(sheet, row.text, row.kind)
    command = row.kind == 'action'
    x = sheet.margin + (35 if command else 0)
    indent = sheet.indent if row.kind in ('story', 'reply') else 0
    leading = round(face.size * 1.30)
    words = list(words_of(lines))
    cascade = row.start is not None and row.send is None
    first = 1
    for order, (index, offset, word) in enumerate(words):
        shown, rise = 1, 0
        if cascade:
            at = row.start + row.duration * order / max(1, len(words) - 1)
            shown = out_cubic(progress(t, at, .2))
            rise = round(16 * (1 - shown))
            if order == 0:
                first = shown
        if shown <= 0:
            continue
        left = x + (indent if index == 0 else 0) + face.getlength(lines[index][:offset])
        reader_text(draw, sheet, (left, y + index * leading + rise), word, face, color, 'la', shown * opacity)
    if command:
        chevron(draw, sheet.margin + 5, ink_center(face, lines[0], y), rgba(color, first * opacity))


def fade_edges(body, top=36, bottom=36):
    width, height = body.size
    alpha = body.getchannel('A')
    for size, flip in ((top, False), (bottom, True)):
        if not size:
            continue
        stripe = Image.new('L', (1, size))
        stripe.putdata([round(255 * smooth(i / (size - 1))) for i in range(size)])
        stripe = stripe.resize((width, size))
        if flip:
            stripe = ImageOps.flip(stripe)
        y = height - size if flip else 0
        alpha.paste(ImageChops.multiply(alpha.crop((0, y, width, y + size)), stripe), (0, y))
    body.putalpha(alpha)


def follow(sheet, rows, t):
    """Scroll so the newest entry lands just above the composer, easing on each arrival."""
    heights = [entry(sheet, row.text, row.kind)[3] for row in rows]
    view = sheet.body[1] - sheet.body[0]

    def target(moment):
        total = sum(height for row, height in zip(rows, heights)
                    if row.arrival is None or row.arrival <= moment)
        offset = sheet.pad[0] + total + sheet.pad[1] - view
        return offset if sheet.anchor == 'bottom' else max(0, offset)

    scroll = previous = target(float('-inf'))
    for moment in sorted({row.arrival for row in rows if row.arrival is not None}):
        if t < moment:
            break
        following = target(moment)
        scroll += (following - previous) * out_cubic(progress(t, moment, SCROLL))
        previous = following
    return scroll


def composer(draw, sheet, placeholder, typed, t, send_at):
    left, top, right, bottom = sheet.composer
    height = bottom - top
    middle = (top + bottom) / 2
    if not sheet.overlay:
        draw.rounded_rectangle(sheet.composer, radius=height // 2, fill=COMPOSER, outline=BORDER, width=3)
    face = font(HEAVY if sheet.overlay else REGULAR, sheet.input_size)
    text_x = sheet.margin if sheet.overlay else left + round(height * .34)
    button = right - round(height * .52)
    radius = round(height * .31)
    if typed is not None:
        reader_text(draw, sheet, (text_x, middle), typed, face, BRIGHT, 'lm')
        caret = round(text_x + face.getlength(typed) + 5)
        draw.line((caret, middle - face.size * .52, caret, middle + face.size * .52),
                  fill=rgba(BRIGHT if sheet.overlay else ACCENT, .65 + .32 * sin(t * 16)), width=4)
        if sheet.overlay:
            return
        pop = 1 + .28 * sin(3.1416 * progress(t, send_at - .12, .24))
        r = round(radius * pop)
        draw.ellipse((button - r, middle - r, button + r, middle + r), fill=ACCENT)
        arrow = round(r * .5)
        draw.line(((button - arrow, middle), (button, middle - arrow), (button + arrow, middle)), fill='white',
                  width=6, joint='curve')
        draw.line((button, middle - arrow, button, middle + arrow), fill='white', width=6)
        return
    if sheet.overlay:
        return
    shown = progress(t, send_at + .05, .2) if send_at is not None and t >= send_at else 1
    reader_text(draw, sheet, (text_x, middle), placeholder, face, MUTED, 'lm', shown)
    stroke = 4
    mic = round(height * .14)
    draw.rounded_rectangle((button - mic * .45, middle - mic * 1.15, button + mic * .45, middle + mic * .25),
                           radius=mic, outline=rgba(BRIGHT, shown), width=stroke)
    draw.arc((button - mic, middle - mic * .6, button + mic, middle + mic * .95), 0, 180,
             fill=rgba(BRIGHT, shown), width=stroke)
    draw.line((button, middle + mic * .95, button, middle + mic * 1.45), fill=rgba(BRIGHT, shown), width=stroke)


def typed_text(row, t):
    return row.text[:int(len(row.text) * progress(t, row.start, row.duration))]


def transcript_layer(sheet, rows, t, placeholder):
    """Render the transcript body, composer and a command flying from the composer into the log."""
    layer = Image.new('RGBA', (sheet.width, sheet.height))
    body_top, body_bottom = sheet.body
    body = Image.new('RGBA', (sheet.width, body_bottom - body_top))
    draw = ImageDraw.Draw(body)
    y = sheet.pad[0] - follow(sheet, rows, t)
    flying = typing = None
    for row in rows:
        if row.send is not None and t < row.send:
            if t >= row.start:
                typing = row
            continue
        if row.arrival is not None and t < row.arrival:
            continue
        height = entry(sheet, row.text, row.kind)[3]
        if row.send is not None and t < row.send + FLIGHT:
            flying = row, y
        elif -height < y < body.height:
            draw_entry(draw, sheet, row, t, round(y))
        y += height
    fade_edges(body, 30, 0 if sheet.overlay else 36)
    layer.alpha_composite(body, (0, body_top))
    controls = ImageDraw.Draw(layer)
    sent = max((row.send for row in rows if row.send is not None and row.send <= t), default=None)
    composer(controls, sheet, placeholder, typed_text(typing, t) if typing else None, t,
             typing.send if typing else sent)
    if flying:
        row, slot = flying
        face, color, lines, _ = entry(sheet, row.text, row.kind)
        p = out_cubic(progress(t, row.send, FLIGHT))
        left, top, right, bottom = sheet.composer
        start = (sheet.margin if sheet.overlay else left + round((bottom - top) * .34), (top + bottom) / 2)
        end = (sheet.margin + 35, ink_center(face, lines[0], body_top + slot))
        size = sheet.input_size + (face.size - sheet.input_size) * p
        face_now = font(HEAVY if sheet.overlay else MEDIUM, size)
        x = start[0] + (end[0] - start[0]) * p
        middle = start[1] + (end[1] - start[1]) * p
        tint = tuple(round(a + (b - a) * p) for a, b in zip(BRIGHT, color))
        reader_text(controls, sheet, (x, middle), lines[0] if p > .5 else row.text, face_now, tint, 'lm')
        chevron(controls, sheet.margin + 5, end[1], rgba(color, progress(t, row.send + FLIGHT * .5, FLIGHT * .5)))
    return layer


def room_title(rows, default, t):
    """The room heading follows the newest scene and slides when it changes."""
    scenes = [(row.arrival, row.text) for row in rows
              if row.kind == 'scene' and row.arrival is not None and row.arrival <= t]
    if not scenes:
        return default, None, 1
    previous = scenes[-2][1] if len(scenes) > 1 else default
    return scenes[-1][1], previous, out_cubic(progress(t, scenes[-1][0], .3))


def header(draw, rows, default, t, x, y, face, color, anchor):
    current, previous, p = room_title(rows, default, t)
    if previous is not None and p < 1:
        draw.text((x, y - round(34 * p)), previous, font=face, fill=rgba(color, 1 - p), anchor=anchor)
    draw.text((x, y + round(34 * (1 - p))), current, font=face, fill=rgba(color, p), anchor=anchor)


def toolbar(layer, rows, room, t):
    draw = ImageDraw.Draw(layer)
    draw.ellipse((66, 63, 167, 164), fill=COMPOSER, outline=BORDER, width=2)
    chevron(draw, 123, 114, WHITE, False)
    draw.ellipse((913, 63, 1014, 164), fill=COMPOSER, outline=BORDER, width=2)
    draw.text((963, 114), 'aA', font=font(SANS, 40), fill=WHITE, anchor='mm')
    title = Image.new('RGBA', (700, 90))
    header(ImageDraw.Draw(title), rows, room, t, 350, 45, fit([room], SANS, 52, 680), WHITE, 'mm')
    layer.alpha_composite(title, (190, 69))


def reader_page(rows, room, placeholder, t):
    frame = Image.new('RGB', SIZE, PAGE)
    layer = transcript_layer(PAGE_SHEET, rows, t, placeholder)
    toolbar(layer, rows, room, t)
    frame.paste(layer, (0, 0), layer)
    return frame


# Each page types its command, sends it on a beat and answers on the next one.
LISTEN = {'type': (.25, .74), 'send': 1.0, 'reply': 1.5, 'reveal': 2.0}
DEMO = {'type': (.28, .74), 'send': 1.0, 'reply': 1.25, 'item': 1.5}
DEMO_NEXT = {'type': (1.71, 1.96), 'send': 2.0, 'reply': 2.25}
SOLO = {'type': (.68, 1.48), 'send': 1.75, 'reply': 2.25}
SOLO_NEXT = {'type': (3.0, 3.43), 'send': 3.5, 'reply': 4.0}
OVERLAY_ENTER = {'hero': .1, 'payoff': 0, 'solo': 0}
PAYOFF_TEXT_EXIT = (2.35, .35)


def command(text, script):
    start, end = script['type']
    return Line(text, 'action', start, end - start, script['send'])


def door_rows(copy):
    rows = [Line(text, kind) for kind, text in copy['door_history']]
    return rows + [Line(copy['lines']['whisper']), command(copy['door_move'], LISTEN),
                   Line(copy['lines']['outcome'], 'reply', LISTEN['reply'], .22),
                   Line(copy['door_reveal'], 'story', LISTEN['reveal'], .35)]


def door_page(t, copy):
    return reader_page(door_rows(copy), copy['door_title'], copy['placeholder'], t)


def demo_rows(copy):
    rows = [Line(text, kind) for kind, text in copy['weather_history']]
    return rows + [command(copy['demo_move'], DEMO), Line(copy['demo_reply'], 'reply', DEMO['reply'], .1),
                   Line(copy['item'], 'item', DEMO['item'], .18), command(copy['demo_next_move'], DEMO_NEXT),
                   Line(copy['demo_next_room'], 'scene', DEMO_NEXT['reply'], .12),
                   Line(copy['demo_next_reply'], 'story', DEMO_NEXT['reply'] + .10, .18)]


def demo_page(t, copy):
    return reader_page(demo_rows(copy), copy['reader_room'], copy['placeholder'], t)


# Transcript over footage ----------------------------------------------------

def speech_line(config, copy, name):
    cue = next(cue for cue in config['speech'] if cue['id'] == name)
    shot = next(shot for shot in config['shots'] if shot['id'] == cue['shot'])
    start = cue['at'] - shot['in']
    return Line(copy['lines'][name], 'story', start, .8 * (cue['until'] - cue['at']))


def footage_rows(name, config, copy):
    """The overlay carries game text. The family's discussion stays in the source audio."""
    if name == 'hero':
        return [speech_line(config, copy, 'whisper')]
    if name == 'choice':
        return [Line(copy['lines']['whisper'])]
    if name == 'payoff':
        return [Line(copy['door_reveal'], 'story'), speech_line(config, copy, 'prophecy')]
    return [Line(copy['solo_story'], 'story', .12, .36), command(copy['solo_move'], SOLO),
            Line(copy['solo_reply'], 'reply', SOLO['reply'], .36), command(copy['solo_next_move'], SOLO_NEXT),
            Line(copy['solo_next_reply'], 'reply', SOLO_NEXT['reply'], .42)]


def footage_transcript(frame, name, t, config, copy):
    """Composite only transcript ink over the footage."""
    enter = OVERLAY_ENTER.get(name)
    offset, opacity = 0, 1
    if enter is not None:
        if t < enter:
            return frame
        p = progress(t, enter, .42)
        offset = round(24 * (1 - out_cubic(p)))
        opacity = bound(p * 3)
    if name == 'payoff':
        opacity *= 1 - smooth(progress(t, *PAYOFF_TEXT_EXIT))
        if opacity == 0:
            return frame
    left, top, _, _ = OVERLAY
    layer = fade(transcript_layer(OVERLAY_SHEET, footage_rows(name, config, copy), t, copy['placeholder']), opacity)
    frame.paste(layer, (left, top + offset), layer)
    return frame


# Library wall ---------------------------------------------------------------

@lru_cache(maxsize=2)
def load_catalog(locale):
    module = ('apps.adventure-arena.zilscript.books-de.Catalog' if locale == 'de-DE'
              else 'apps.adventure-arena.OriginalCatalog')
    program = '''
local books = require(arg[1])
for _, book in ipairs(books) do
    print(book.id .. "\\t" .. book.cover)
end
'''
    lua = os.getenv('LUA') or shutil.which('lua') or 'lua'
    result = subprocess.run([lua, '-', module], input=program, cwd=HERE.parents[1], text=True,
                            capture_output=True, check=True)
    books = {}
    for line in result.stdout.splitlines():
        story, filename = line.split('\t', 1)
        books[story.split('.', 1)[1]] = (HERE.parents[1] / filename).relative_to(APP).as_posix()
    return books


def shelf(locale):
    """One cover per story, in the cut's language where an edition exists; featured stories lead."""
    books = load_catalog('en-US')
    localized = load_catalog(locale)
    featured = ('pocket-weather', 'borrowed-tomorrows', 'house-of-the-ebb')
    order = [story for story in featured if story in books]
    order += [story for story in books if story not in order]
    return tuple(localized.get(story, books[story]) for story in order)


def column_covers(covers, column):
    # Coprime offsets keep the same cover out of neighboring columns' rows.
    shift = column * 5 % len(covers)
    return covers[shift:] + covers[:shift]


@lru_cache(maxsize=32)
def wall_cover(filename):
    width, height = WALL['cover']
    with Image.open(APP / filename) as art:
        cover = ImageOps.fit(art.convert('RGB'), (width, height), Image.Resampling.LANCZOS)
    return cover


@lru_cache(maxsize=12)
def wall_strip(covers):
    """A column of covers, repeated so any window of the canvas height can be cropped from it."""
    width, height = WALL['cover']
    pitch = WALL['pitch'][1]
    strip = Image.new('RGB', (width, pitch * len(covers) * 2), PAGE)
    mask = rounded_mask((width, height), 18)
    for index, name in enumerate(covers * 2):
        strip.paste(wall_cover(name), (0, index * pitch), mask)
    return strip


def wall_speed(t):
    """Covers rush in, ease off while the heading reads, then floor it into the closer."""
    return 620 + 3100 * exp(-t / .23) + 6500 * in_cubic((t - 2.1) / .9)


@lru_cache(maxsize=512)
def wall_travel(frame):
    steps = 8
    return sum(wall_speed((i + .5) / (FPS * steps)) for i in range(frame * steps)) / (FPS * steps)


SPEEDS = (1.0, .78, 1.12, .9, 1.06, .84)


def wall_frame(t, covers):
    frame_index = round(t * FPS)
    travel = wall_travel(frame_index)
    speed = wall_speed(t)
    canvas_width, canvas_height = WALL['canvas']
    canvas = Image.new('RGB', WALL['canvas'], PAGE)
    for column in range(WALL['columns']):
        strip = wall_strip(column_covers(covers, column))
        period = strip.height // 2
        direction = 1 if column % 2 else -1
        offset = round(column * 157 + direction * travel * SPEEDS[column]) % period
        window = strip.crop((0, offset, strip.width, offset + canvas_height))
        # Shutter blur: half a frame of travel, as a 180-degree shutter would record it.
        smear = round(speed * SPEEDS[column] / FPS * .5)
        if smear > 2:
            window = window.resize((strip.width, max(1, canvas_height // smear)), Image.Resampling.BOX)
            window = window.resize((strip.width, canvas_height), Image.Resampling.BILINEAR)
        canvas.paste(window, (column * WALL['pitch'][0] + 15, 0))
    exit_progress = in_cubic((t - 2.2) / .8)
    zoom = 1 + 1.5 * exit_progress
    angle = radians(WALL['angle'] + 5 * exit_progress)
    a, b = cos(angle) / zoom, sin(angle) / zoom
    matrix = (a, b, canvas_width / 2 - a * W / 2 - b * H / 2,
              -b, a, canvas_height / 2 + b * W / 2 - a * H / 2)
    return canvas.transform(SIZE, Image.Transform.AFFINE, matrix, Image.Resampling.BILINEAR, fillcolor=PAGE)


def library_titles(frame, t, copy):
    leave = 2.5
    dim = .62 * smooth(progress(t, .18, .24)) * (1 - smooth(progress(t, leave, .33)))
    if dim:
        frame = Image.blend(frame, Image.new('RGB', SIZE, PAGE), dim)
    lines = wrap(copy['library_title'], font(HEAVY, 132), 940)
    face = fit(lines, HEAVY, 132, 940)
    step = round(face.size * 1.08)
    top = TITLE_CENTER - step * (len(lines) - 1) / 2 + face.size * .36
    _, opacity = slam(t, .14, leave)
    place(frame, sprite(copy['discover'].upper(), SANS, 40, (170, 205, 255)), W / 2, top - face.size * 1.05,
          1, opacity)
    order = 0
    for index, line in enumerate(lines):
        x = W / 2 - face.getlength(line) / 2
        for word in line.split():
            width = face.getlength(word)
            scale, opacity = slam(t, .3 + .2 * order, leave)
            place(frame, sprite(word, HEAVY, face.size), x + width / 2, top + index * step, scale, opacity)
            x += width + face.getlength(' ')
            order += 1
    return frame


# Closer ---------------------------------------------------------------------

@lru_cache(maxsize=1)
def icon_art():
    size = 360
    with Image.open(ICON) as art:
        icon = art.convert('RGB').resize((size, size), Image.Resampling.LANCZOS)
    pad = 60
    image = Image.new('RGBA', (size + 2 * pad, size + 2 * pad), PAGE + (0,))
    mask = rounded_mask((size, size), 82)
    shadow = Image.new('L', image.size)
    shadow.paste(mask, (pad, pad + 14))
    image.putalpha(shadow.filter(ImageFilter.GaussianBlur(26)).point(lambda a: round(a * .7)))
    image.paste(icon, (pad, pad), mask)
    return image, image.height / 2


END_CARD = {'at': 2.0, 'icon': 740, 'wordmark': 1070, 'cta': 1156}


def end_card(frame, t, copy):
    at = END_CARD['at']
    title_block(frame, copy['ending'], t, (0, BEAT), leave=at - .25)
    if t < at - .2:
        return frame
    settle = smooth(progress(t, at - .2, .5))
    frame = frame.filter(ImageFilter.GaussianBlur(28 * settle))
    frame = Image.blend(frame, Image.new('RGB', SIZE, PAGE), .5 * settle)
    scale = .45 + .55 * out_back(progress(t, at, .42), 2.0)
    place(frame, icon_art(), W / 2, END_CARD['icon'], scale, progress(t, at, .12))
    rise = out_cubic(progress(t, at + .18, .4))
    place(frame, sprite('Elsewhere', HEAVY, 104), W / 2, END_CARD['wordmark'] + 40 * (1 - rise), 1, rise)
    rise = out_cubic(progress(t, at + .4, .4))
    place(frame, sprite(copy['cta'], REGULAR, 50, (205, 205, 212), .4), W / 2, END_CARD['cta'] + 30 * (1 - rise),
          1, rise)
    return frame


# Edit -----------------------------------------------------------------------

def paint_scene(frame, index, local, locale, config, starts):
    shots = config['shots']
    shot = shots[index]
    name = shot['id']
    copy = config['locales'][locale]
    duration = shot['duration']
    if name == 'door':
        base = door_page(local, copy)
    elif name == 'demo':
        base = demo_page(local, copy)
    elif name == 'library':
        base = wall_frame(local, copy['catalog'])
    else:
        base = frame
    scale, blur = whip(local, duration, index > 0 and not reader_boundary(shots, index),
                       index < len(shots) - 1 and not reader_boundary(shots, index + 1))
    if 'file' in shot:
        scale *= (1 + .05 * local / duration) * pulse(starts[name] + local)
        if index == 0:
            scale *= 1 + .14 * (1 - out_cubic(local / .9))
    base = camera(base, scale, blur)
    if name in OVERLAY_SHOTS:
        base = footage_transcript(base, name, local, config, copy)
    if name == 'hero':
        wordmark = 'Elsewhere'
        size = 52
        x = OVERLAY[0] + OVERLAY_SHEET.margin + font(SANS, size).getlength(wordmark) / 2
        place(base, sprite(wordmark, SANS, size), x, 146)
        title_block(base, copy['hook'], local, (0, BEAT), leave=1.75)
    elif name == 'library':
        base = library_titles(base, local, copy)
    elif name == 'close':
        base = end_card(base, local, copy)
    return base


def paint(frame, index, local, locale, config, starts, edges):
    base = paint_scene(frame, index, local, locale, config, starts)
    if index in edges and local < FOCUS_HALF:
        outgoing, _ = edges[index]
        return focus_mix(outgoing, base, local)
    if index + 1 in edges:
        delta = local - config['shots'][index]['duration']
        if delta > -FOCUS_HALF:
            _, incoming = edges[index + 1]
            return focus_mix(base, incoming, delta)
    return base


def timeline(config):
    starts = {}
    frame = 0
    for shot in config['shots']:
        starts[shot['id']] = frame / FPS
        frame += round(FPS * shot['duration'])
    return starts, frame / FPS


def sound_cues(config, starts):
    """UI moments the score answers with a sound, in output seconds."""
    cues = []
    for shot in config['shots'][1:]:
        cues.append(('whoosh', starts[shot['id']] - .12))
    typing = [('door', LISTEN), ('demo', DEMO), ('demo', DEMO_NEXT), ('solo', SOLO), ('solo', SOLO_NEXT)]
    for name, script in typing:
        start, end = script['type']
        cues += [('type', starts[name] + start + (end - start) * i / 9) for i in range(10)]
        cues.append(('send', starts[name] + script['send']))
        cues.append(('reply', starts[name] + script['reply']))
    cues.append(('reply', starts['demo'] + DEMO['item']))
    for name, at in OVERLAY_ENTER.items():
        cues.append(('card', starts[name] + at))
    cues.append(('logo', starts['close'] + END_CARD['at']))
    return sorted(cues, key=lambda cue: cue[1])


def video_frames(ffmpeg, shot, clips, first=0, count=None):
    """Decode the shared source in edit order without writing intermediate stills."""
    if count is None:
        count = round(FPS * shot['duration']) - first
    if 'file' not in shot:
        for _ in range(count):
            yield None
        return
    filename = clips / shot['file']
    end = first + count
    command = [ffmpeg, '-nostdin', '-v', 'error', '-ss', str(shot['in']), '-i', str(filename), '-map', '0:v:0', '-an',
               '-vf', f'fps={FPS},scale={W}:{H}:flags=lanczos,setsar=1', '-frames:v', str(end),
               '-f', 'rawvideo', '-pix_fmt', 'rgb24', '-']
    with subprocess.Popen(command, stdout=subprocess.PIPE) as stream:
        for number in range(end):
            pixels = stream.stdout.read(W * H * 3)
            if len(pixels) != W * H * 3:
                raise ValueError(f'{filename} ends before the selected cut')
            if number >= first:
                yield Image.frombytes('RGB', SIZE, pixels)
        if stream.wait():
            raise RuntimeError(f'Cannot decode {filename}')


def focus_edges(ffmpeg, clips, config, locale, starts):
    """Keep the adjoining edge frames available while both shots are in the dissolve."""
    shots = config['shots']
    edges = {}
    for index in range(1, len(shots)):
        if not reader_boundary(shots, index):
            continue
        last = round(FPS * shots[index - 1]['duration']) - 1
        outgoing, = video_frames(ffmpeg, shots[index - 1], clips, first=last, count=1)
        incoming, = video_frames(ffmpeg, shots[index], clips, count=1)
        edges[index] = (paint_scene(outgoing, index - 1, last / FPS, locale, config, starts),
                        paint_scene(incoming, index, 0, locale, config, starts))
    return edges


def stills(ffmpeg, clips, config, locale, output, times):
    starts, duration = timeline(config)
    edges = focus_edges(ffmpeg, clips, config, locale, starts)
    output.mkdir(parents=True, exist_ok=True)
    for t in times:
        if not 0 <= t < duration:
            raise ValueError(f'Frame time {t} is outside the campaign')
        index = max(i for i, shot in enumerate(config['shots']) if starts[shot['id']] <= t)
        shot = config['shots'][index]
        local = t - starts[shot['id']]
        first = min(int(local * FPS), round(shot['duration'] * FPS) - 1)
        frame, = video_frames(ffmpeg, shot, clips, first=first, count=1)
        paint(frame, index, local, locale, config, starts, edges).save(output / f'{locale}-{t:05.2f}.jpg', quality=91)


def render(ffmpeg, clips, config, locale, output):
    target = output / f'Elsewhere-Family-Campaign-{locale}.mp4'
    if target.exists():
        raise FileExistsError(f'Choose a new output directory to preserve {target}')
    starts, duration = timeline(config)
    edges = focus_edges(ffmpeg, clips, config, locale, starts)
    output.mkdir(parents=True, exist_ok=True)
    with TemporaryDirectory(prefix='elsewhere-campaign-', dir=output) as temp:
        temporary = Path(temp)
        audio = mix(ffmpeg, clips, config, starts, duration, sound_cues(config, starts), temporary)
        intermediate = temporary / 'campaign.mp4'
        command = [ffmpeg, '-nostdin', '-v', 'error', '-f', 'rawvideo', '-pixel_format', 'rgb24', '-video_size',
                   f'{W}x{H}', '-framerate', str(FPS), '-i', 'pipe:0', '-i', str(audio), '-map', '0:v:0', '-map',
                   '1:a:0', '-c:v', 'libx264', '-preset', 'fast', '-threads', '4', '-crf', '17', '-pix_fmt',
                   'yuv420p', '-color_primaries', 'bt709', '-color_trc', 'bt709', '-colorspace', 'bt709',
                   '-c:a', 'aac', '-b:a', '224k', '-movflags', '+faststart', str(intermediate)]
        with subprocess.Popen(command, stdin=subprocess.PIPE) as encoder:
            try:
                for index, shot in enumerate(config['shots']):
                    for number, source in enumerate(video_frames(ffmpeg, shot, clips)):
                        frame = paint(source, index, number / FPS, locale, config, starts, edges)
                        encoder.stdin.write(frame.tobytes())
            finally:
                encoder.stdin.close()
            if encoder.wait():
                raise RuntimeError(f'Cannot encode {target}')
        subprocess.run([ffmpeg, '-nostdin', '-v', 'error', '-xerror', '-i', str(intermediate),
                        '-map', '0:v:0', '-map', '0:a:0', '-f', 'null', '-'], check=True)
        intermediate.rename(target)
    print(target, flush=True)


def ensure_footage(config):
    root = HERE.parents[1]
    clips = {HERE / 'videos' / shot['file'] for shot in config['shots'] if 'file' in shot}
    missing = [str(path.relative_to(root)) for path in clips if not path.is_file()]
    if missing:
        import sys
        subprocess.run([sys.executable, root / 'scripts/restore-media.py', *missing], check=True)


def main():
    config = json.loads((HERE / 'campaign.json').read_text())
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--out', type=Path, default=HERE.parents[1] / 'build/videos/elsewhere')
    parser.add_argument('--locale', choices=config['locales'], action='append')
    parser.add_argument('--ffmpeg', default=os.getenv('FFMPEG') or shutil.which('ffmpeg') or 'ffmpeg')
    parser.add_argument('--stills', nargs='+', type=float, help='render proof stills at these output times instead of MP4s')
    args = parser.parse_args()
    ensure_footage(config)
    for locale in args.locale or config['locales']:
        config['locales'][locale]['catalog'] = shelf(locale)
        if args.stills:
            stills(args.ffmpeg, HERE / 'videos', config, locale, args.out, args.stills)
        else:
            render(args.ffmpeg, HERE / 'videos', config, locale, args.out)


if __name__ == '__main__':
    main()
