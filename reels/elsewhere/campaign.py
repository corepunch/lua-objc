#!/usr/bin/env python3
"""Render Elsewhere's vertical family campaign from shared footage and localized graphics."""

from __future__ import annotations

import argparse
from dataclasses import dataclass
from functools import lru_cache
from itertools import zip_longest
import json
from math import pi, sin
import os
from pathlib import Path
import shutil
import subprocess
from tempfile import TemporaryDirectory

from PIL import Image, ImageChops, ImageDraw, ImageFont, ImageOps

from campaign_audio import mix


HERE = Path(__file__).resolve().parent
APP = HERE.parents[1] / 'apps/adventure-arena'
ICON = APP / 'Assets.xcassets/AppIcon.appiconset/AppIcon.png'
W, H, FPS = 1080, 1920, 30
SIZE = W, H
SYSTEM_FONT = '/System/Library/Fonts/SFNS.ttf'
REGULAR, SANS, HEAVY = 'Regular', 'Semibold', 'Bold'
WHITE = (217, 217, 222)
MUTED = (142, 142, 147)
ACCENT = (10, 132, 255)
BORDER = (44, 44, 46)
PAGE = (0, 0, 0)
COMPOSER = (22, 22, 24)
FULL_LOG = (0, 0, W, H)
COMPACT_LOG = (82, 1470, 998, 1760)
LOG_HEADER = 183
LOG_TOP_PADDING = 28
COMPOSER_TOP = 1692
SEND_DURATION = .62
LIBRARY_VIEWPORT = (367, 1400)
LIBRARY_ROW_HEIGHT = 450


def bound(value):
    return max(0, min(1, value))


def ease(t):
    t = bound(t)
    return t * t * (3 - 2 * t)


def cue(t, start, duration):
    return ease((t - start) / duration)


def rgba(color, opacity=1):
    return color + (round(255 * bound(opacity)),)


@lru_cache(maxsize=256)
def font(face, size):
    system_face = ImageFont.truetype(SYSTEM_FONT, max(1, round(size)))
    system_face.set_variation_by_name(face)
    return system_face


def fit(draw, lines, face, size, width):
    while size > 1:
        candidate = font(face, size)
        if all(draw.textlength(line, font=candidate) <= width for line in lines):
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


def label(draw, x, y, text, color=MUTED, size=28, alpha=1):
    face = font(SANS, size)
    for letter in text:
        draw.text((x, y), letter, font=face, fill=rgba(color, alpha), anchor='lt')
        x += draw.textlength(letter, font=face) + 2


def titles(draw, lines, y, size, face, color, x=92, width=896, alpha=1):
    typeface = fit(draw, lines, face, size, width)
    for i, line in enumerate(lines):
        draw.text((x, y + i * round(typeface.size * 1.05)), line, font=typeface,
                  fill=rgba(color, alpha), anchor='lt')


@lru_cache(maxsize=1)
def headline_scrim():
    strip = Image.new('RGBA', (1, H))
    strip.putdata([rgba((13, 11, 9), .46 * (1 - ease(y/460))) for y in range(H)])
    return strip.resize(SIZE)


@dataclass(frozen=True)
class Line:
    text: str
    kind: str = 'story'
    start: float | None = None
    duration: float = .85
    send: float | None = None


LINE_STYLES = {
    'story': (REGULAR, 61, WHITE),
    'scene': (SANS, 75, WHITE),
    'action': (REGULAR, 56, MUTED),
    'reply': (REGULAR, 63, WHITE),
    'item': (REGULAR, 47, MUTED),
}


@lru_cache(maxsize=128)
def log_entry(text, kind, panel_width):
    face_type,size,color = LINE_STYLES[kind]
    face = font(face_type,size)
    # A saved command has a small chevron, as in Transcript.etlua.
    margin = 223 if kind == 'action' else 185
    lines = wrap(text,face,panel_width-margin)
    return face,color,lines,round(size*1.30)*len(lines)+35


def printed_characters(text, t, start, duration):
    if start is None:
        return len(text)
    return int(len(text) * bound((t-start)/duration))


def print_line(draw, lines, t, row, x, y, face, color, shadow=False, indent=0):
    remaining = printed_characters(row.text, t, row.start, row.duration)
    for index,line in enumerate(lines):
        if remaining <= 0:
            break
        draw.text((x+(indent if index == 0 else 0),y),line[:remaining],font=face,fill=color,anchor='lt',
                  stroke_width=2 if shadow else 0,stroke_fill=(0,0,0,205))
        remaining -= len(line)+1
        y += round(face.size*1.30)


def fade_log_edges(body):
    width, height = body.size
    stripe = Image.new('L',(1,36))
    stripe.putdata([round(255*ease(i/35)) for i in range(36)])
    stripe = stripe.resize((width,36))
    alpha = body.getchannel('A')
    alpha.paste(ImageChops.multiply(alpha.crop((0,0,width,36)),stripe),(0,0))
    alpha.paste(ImageChops.multiply(alpha.crop((0,height-36,width,height)),ImageOps.flip(stripe)),(0,height-36))
    body.putalpha(alpha)


def chevron(draw,x,y,color,points_right=True):
    direction = 1 if points_right else -1
    draw.line(((x,y-12),(x+11*direction,y),(x,y+12)),fill=color,width=5,joint='curve')


def command_center(face, first_line, top):
    _, ink_top, _, ink_bottom = face.getbbox(first_line,anchor='lt')
    return round(top+(ink_top+ink_bottom)/2)


def reader_toolbar(draw,chapter):
    draw.ellipse((66,63,167,164), fill=COMPOSER,outline=BORDER,width=2)
    chevron(draw,123,114,WHITE,False)
    draw.text((540,107),chapter,font=font(SANS,52),fill=WHITE,anchor='mm')
    draw.ellipse((913,63,1014,164), fill=COMPOSER,outline=BORDER,width=2)
    draw.text((963,114),'aA',font=font(SANS,40),fill=WHITE,anchor='mm')


def composer_bar(draw,placeholder,active):
    draw.rounded_rectangle((56,COMPOSER_TOP,1024,COMPOSER_TOP+147),radius=73,
                           fill=COMPOSER,outline=BORDER,width=3)
    y = COMPOSER_TOP + 74
    if active:
        draw.ellipse((904,y-45,994,y+45),fill=ACCENT)
        draw.line(((929,y-1),(949,y-22),(969,y-1)),fill='white',width=6,joint='curve')
        draw.line((949,y-22,949,y+23),fill='white',width=6)
    else:
        draw.text((105,COMPOSER_TOP+46),placeholder,font=font(REGULAR,48),fill=MUTED,anchor='lt')
        draw.rounded_rectangle((942,y-25,960,y+8),radius=9,outline=WHITE,width=4)
        draw.arc((932,y-11,970,y+21),0,180,fill=WHITE,width=4)
        draw.line((951,y+20,951,y+29),fill=WHITE,width=4)


def log_layer(chapter, placeholder, rows, bounds, t, scroll=0):
    """Use the reader's prose, chevrons and composition field on the video timeline."""
    left, top, right, bottom = bounds
    width,height = right-left,bottom-top
    full_screen = bounds == FULL_LOG
    panel = Image.new('RGBA',(width,height))
    draw = ImageDraw.Draw(panel)
    body_top = LOG_HEADER if full_screen else 0
    body_height = COMPOSER_TOP-body_top-20 if full_screen else height
    body = Image.new('RGBA',(width,body_height))
    content = ImageDraw.Draw(body)
    margin = 86 if full_screen else 22
    y = (LOG_TOP_PADDING if full_screen else 15) - scroll
    floating = None
    for row in rows:
        if row.start is not None and t < row.start:
            break
        face,color,lines,entry_height = log_entry(row.text,row.kind,width)
        command = row.kind == 'action'
        traveling = row.send is not None and t < row.send+SEND_DURATION
        if traveling:
            progress = cue(t,row.send,SEND_DURATION)
            dock_y = COMPOSER_TOP+42 if full_screen else min(height-108,len(lines)*35+100)
            x = round((108 if full_screen else margin+31)+(margin+35-(108 if full_screen else margin+31))*progress)
            y_target = round(dock_y+(body_top+y-dock_y)*progress)
            floating = (row,face,lines,x,y_target)
        elif y+entry_height > 0 and y < body_height:
            if not full_screen:
                color = WHITE
            if command:
                chevron(content,margin+5,command_center(face,lines[0],round(y)),color)
            indent = 36 if full_screen and row.kind in ('story','reply') else 0
            print_line(content,lines,t,row,margin+(35 if command else 0),round(y),face,color,
                       shadow=not full_screen,indent=indent)
        y += entry_height
    if full_screen:
        fade_log_edges(body)
        reader_toolbar(draw,chapter)
        composer_bar(draw,placeholder,floating is not None and t < floating[0].send)
    panel.alpha_composite(body,(0,body_top))
    if floating:
        row,face,lines,x,y = floating
        print_line(draw,lines,t,row,x,y,face,WHITE,shadow=not full_screen)
        if t < row.send:
            visible = printed_characters(row.text,t,row.start,row.duration)
            for line in lines:
                if visible <= len(line):
                    caret = round(x+draw.textlength(line[:visible],font=face)+6)
                    draw.line((caret,y,caret,y+face.size),fill=rgba(ACCENT,.65+.32*sin(t*16)),width=4)
                    break
                visible -= len(line)+1
                y += round(face.size*1.30)
    return panel


def transcript(frame,copy,chapter,rows,bounds,t,scroll=0):
    layer = log_layer(chapter,copy['placeholder'],rows,bounds,t,scroll)
    frame.paste(layer,bounds[:2],layer)
    return frame


def actor_frame(frame, scene, t, copy, speech):
    if scene == 'payoff' and t >= 2.3:
        return frame
    frame = frame.copy()
    if scene == 'hero':
        hook = 1 - cue(t, 2.45, .35)
        if hook:
            overlay = headline_scrim().copy()
            draw = ImageDraw.Draw(overlay)
            draw.text((92,72),'Elsewhere',font=font(SANS,34),fill=rgba(WHITE,hook),anchor='lt')
            titles(draw,copy['hook'],138,74,SANS,WHITE,alpha=hook)
            frame.paste(overlay,(0,0),overlay)
    if scene == 'solo':
        rows = [Line(copy['solo_move'],'action',.28,1.34,1.73),
                Line(copy['solo_reply'],'reply',2.30,.83)]
        if t >= rows[0].start:
            panel_top = 1298 - round(173*cue(t,1.73,.50))
            return transcript(frame,copy,copy['solo_room'],rows,(72,panel_top,1008,1743),t)
        return frame

    cues = [line for line in speech if line['shot'] == scene and t >= line['start']]
    if cues:
        current = cues[-1]
        entry = Line(copy['lines'][current['id']],start=current['start'],
                     duration=min(1.38,(current['until']-current['start'])*.87))
        room = copy['prophecy_room'] if scene == 'payoff' else copy['door_title']
        return transcript(frame,copy,room,[entry],COMPACT_LOG,t)
    return frame


def door_frame(t, copy, answered):
    rows = [Line(text,kind) for kind,text in copy['door_history']]
    if answered:
        rows.extend([Line(copy['lines']['whisper']),
                     Line(copy['door_move'],'action',.06,.53,.69),
                     Line(copy['lines']['outcome'],'reply',1.14,1.10)])
        scroll = 186 + round(340*cue(t,.45,1.22))
    else:
        rows.append(Line(copy['lines']['whisper'],start=.64,duration=1.12))
        scroll = round(186*cue(t,.10,1.83))
    return transcript(Image.new('RGB',SIZE,PAGE),copy,copy['door_title'],rows,FULL_LOG,t,scroll)


def prophecy_frame(t, copy):
    rows = [Line(copy['prophecy_story']),
            Line(copy['prophecy_action'],'action',.08,.44,.60),
            Line(copy['prophecy_reply'],'reply',.97,.83)]
    return transcript(Image.new('RGB',SIZE,PAGE),copy,copy['prophecy_room'],rows,FULL_LOG,t)


def demo_frame(t, copy):
    rows = [Line(text,kind) for kind,text in copy['weather_history']]
    rows.extend([Line(copy['demo_move'],'action',.59,2.47,3.40),
                 Line(copy['demo_reply'],'reply',4.38,.63),
                 Line(copy['item'],'item',5.75,.65)])
    width = FULL_LOG[2]-FULL_LOG[0]
    height = COMPOSER_TOP-LOG_HEADER-20
    sizes = [log_entry(row.text,row.kind,width)[3] for row in rows]
    # Bring the submitted command and response into view as a single scroll.
    input_scroll = 131
    end_scroll = max(input_scroll+85,LOG_TOP_PADDING+sum(sizes)-height+164)
    scroll = round(input_scroll*cue(t,.04,.55) + (end_scroll-input_scroll)*cue(t,3.49,1.10))
    room = copy['reader_room']
    if t >= 6.65:
        later = [Line(text,kind) for kind,text in copy['weather_scroll']]
        rows.extend(later)
        added_height = sum(log_entry(row.text,row.kind,width)[3] for row in later)
        # Browse two stretches of the story log and settle on the result of the trade.
        depth = .51*cue(t,6.65,1.95) + .49*cue(t,8.79,1.76)
        scroll += round(added_height*depth)
        if t >= 8.79:
            room = next(row.text for row in reversed(later) if row.kind == 'scene')
    return transcript(Image.new('RGB',SIZE,PAGE),copy,room,rows,FULL_LOG,t,scroll)


@lru_cache(maxsize=1)
def app_mark():
    source = ImageOps.fit(Image.open(ICON).convert('RGBA'), (112,112), Image.Resampling.LANCZOS)
    cut = Image.new('L',source.size)
    ImageDraw.Draw(cut).rounded_rectangle((0,0,111,111),radius=26,fill=255)
    source.putalpha(cut)
    return source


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
    result = subprocess.run([lua,'-',module],input=program,cwd=HERE.parents[1],text=True,
                            capture_output=True,check=True)
    books = {}
    for line in result.stdout.splitlines():
        story, filename = line.split('\t',1)
        cover = (HERE.parents[1]/filename).relative_to(APP)
        books[story.split('.',1)[1]] = cover.as_posix()
    # Give the stories featured in the reel the first row of the collection.
    featured = ('pocket-weather','borrowed-tomorrows','house-of-the-ebb')
    return [books.pop(story) for story in featured if story in books] + list(books.values())


@lru_cache(maxsize=24)
def shelf_cover(filename):
    with Image.open(APP/filename) as art:
        cover = ImageOps.fit(art.convert('RGBA'),(280,420),Image.Resampling.LANCZOS)
    mask = Image.new('L',cover.size)
    ImageDraw.Draw(mask).rounded_rectangle((0,0,279,419),radius=16,fill=255)
    cover.putalpha(mask)
    return cover


def mixed_shelf(locale):
    primary = load_catalog(locale)
    other = load_catalog('de-DE' if locale == 'en-US' else 'en-US')
    # Offset the second catalog so translated versions of a cover don't pop in as a pair.
    other = other[-1:]+other[:-1]
    ordered = primary[:3] + [cover for pair in zip_longest(primary[3:],other) for cover in pair if cover]
    return tuple(ordered+ordered[:(-len(ordered))%3]+ordered[1:3]+ordered[:1])


def library_scroll(t, duration, rows):
    content_height = 230 + (rows-1)*LIBRARY_ROW_HEIGHT + 210
    distance = max(0,content_height-LIBRARY_VIEWPORT[1]+24)
    return round(distance*bound(t/duration))


def library_frame(t, copy, covers, duration):
    frame = Image.new('RGB',SIZE,PAGE)
    draw = ImageDraw.Draw(frame)
    draw.text((89,105),copy['discover'],font=font(SANS,48),fill=MUTED,anchor='lt')
    titles(draw,(copy['library_title'],),182,103,HEAVY,WHITE)
    draw.line((91,329,989,329),fill=BORDER,width=2)

    viewport_top, height = LIBRARY_VIEWPORT
    viewport = Image.new('RGBA',(W,height))
    scroll = library_scroll(t,duration,len(covers)//3)
    for index,name in enumerate(covers):
        row,column = divmod(index,3)
        center = 230 + row*LIBRARY_ROW_HEIGHT - scroll
        top = center - 210
        if top >= height or center+219 <= 0:
            continue
        # Delay each entrance by its column, without pausing or restarting the shelf.
        progress = 1 if row < 3 else cue(height-top-column*47, 0, 130)
        if progress == 0:
            continue
        cover = shelf_cover(name)
        if progress < 1:
            scale = .84+.16*progress
            size = tuple(round(side*scale) for side in cover.size)
            cover = cover.resize(size,Image.Resampling.BICUBIC)
            cover.putalpha(cover.getchannel('A').point(lambda alpha: round(alpha*bound(progress*1.4))))
        x = 221+column*319
        y = center+round(22*(1-progress))
        viewport.alpha_composite(cover,(x-cover.width//2,y-cover.height//2))
    fade_log_edges(viewport)
    frame.paste(viewport,(0,viewport_top),viewport)
    return frame


def laughing_close(source, copy):
    frame = Image.new('RGB',SIZE,PAGE)
    draw = ImageDraw.Draw(frame)
    mark = app_mark()
    frame.paste(mark,(92,142),mark)
    draw.text((232,167),'Elsewhere',font=font(SANS,72),fill=WHITE,anchor='lt')
    # The tighter crop keeps all three faces and places the obscured arm outside the frame.
    photo = source.crop((0,305,W,964))
    frame.paste(photo,(0,420))
    titles(draw,copy['ending'],1246,105,SANS,WHITE)
    draw.line((92,1620,988,1620),fill=BORDER,width=2)
    label(draw,93,1671,copy['cta'],WHITE,size=29)
    return frame


def paint(frame, shot, instant, locale, config):
    copy = config['locales'][locale]
    name = shot['id']
    if name == 'demo':
        return demo_frame(instant, copy)
    if name in ('door-choice', 'door-answer'):
        return door_frame(instant, copy, name == 'door-answer')
    if name == 'prophecy-page':
        return prophecy_frame(instant,copy)
    if name == 'library':
        return library_frame(instant,copy,copy['catalog'],shot['duration'])
    if name == 'close':
        return laughing_close(frame,copy)
    return actor_frame(frame, name, instant, copy, config['speech'])


def timeline(config):
    starts = {}
    frame = 0
    for shot in config['shots']:
        starts[shot['id']] = frame / FPS
        frame += round(FPS * shot['duration'])
    return starts, frame / FPS


def video_frames(ffmpeg, shot, clips):
    """Decode the shared source in edit order without writing intermediate stills."""
    count = round(FPS * shot['duration'])
    if 'file' not in shot:
        for _ in range(count):
            yield None
        return
    filename = clips / shot['file']
    command = [ffmpeg,'-nostdin','-v','error','-ss',str(shot['in']),'-i',str(filename),'-map','0:v:0','-an',
               '-vf',f'fps={FPS},scale={W}:{H}:flags=lanczos,setsar=1','-frames:v',str(count),
               '-f','rawvideo','-pix_fmt','rgb24','-']
    with subprocess.Popen(command, stdout=subprocess.PIPE) as stream:
        for _ in range(count):
            pixels = stream.stdout.read(W * H * 3)
            if len(pixels) != W * H * 3:
                raise ValueError(f'{filename} ends before the selected cut')
            yield Image.frombytes('RGB',SIZE,pixels)
        if stream.wait():
            raise RuntimeError(f'Cannot decode {filename}')


def stills(ffmpeg, clips, config, locale, output, times):
    starts, duration = timeline(config)
    output.mkdir(parents=True,exist_ok=True)
    for t in times:
        if not 0 <= t < duration:
            raise ValueError(f'Frame time {t} is outside the campaign')
        shot = next(shot for shot in reversed(config['shots']) if starts[shot['id']] <= t)
        local = t - starts[shot['id']]
        frame = None
        if 'file' in shot:
            pixels = subprocess.check_output([ffmpeg,'-nostdin','-v','error','-ss',str(shot['in']+local),
                         '-i',str(clips/shot['file']),'-map','0:v:0','-frames:v','1','-vf',f'scale={W}:{H}:flags=lanczos',
                         '-f','rawvideo','-pix_fmt','rgb24','-'])
            frame = Image.frombytes('RGB', SIZE, pixels)
        paint(frame, shot, local, locale, config).save(output/f'{locale}-{t:05.2f}.jpg',quality=91)


def render(ffmpeg, clips, config, locale, output):
    target = output / f'Elsewhere-Family-Campaign-{locale}.mp4'
    if target.exists():
        raise FileExistsError(f'Choose a new output directory to preserve {target}')
    starts, duration = timeline(config)
    output.mkdir(parents=True, exist_ok=True)
    with TemporaryDirectory(prefix='elsewhere-campaign-', dir=output) as temp:
        temporary = Path(temp)
        audio = mix(ffmpeg, clips, config, starts, duration, temporary)
        intermediate = temporary / 'campaign.mp4'
        command = [ffmpeg,'-nostdin','-v','error','-f','rawvideo','-pixel_format','rgb24','-video_size',
                   f'{W}x{H}','-framerate',str(FPS),'-i','pipe:0','-i',str(audio),'-map','0:v:0','-map','1:a:0',
                   '-c:v','libx264','-preset','fast','-threads','4','-crf','17','-pix_fmt','yuv420p',
                   '-color_primaries','bt709','-color_trc','bt709','-colorspace','bt709',
                   '-c:a','aac','-b:a','224k','-movflags','+faststart',str(intermediate)]
        with subprocess.Popen(command, stdin=subprocess.PIPE) as encoder:
            try:
                for shot in config['shots']:
                    for index, source in enumerate(video_frames(ffmpeg,shot,clips)):
                        frame = paint(source, shot, index/FPS, locale, config)
                        encoder.stdin.write(frame.tobytes())
            finally:
                encoder.stdin.close()
            if encoder.wait():
                raise RuntimeError(f'Cannot encode {target}')
        subprocess.run([ffmpeg,'-nostdin','-v','error','-xerror','-i',str(intermediate),
                        '-map','0:v:0','-map','0:a:0','-f','null','-'],check=True)
        intermediate.rename(target)
    print(target, flush=True)


def main():
    config = json.loads((HERE/'campaign.json').read_text())
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--out',type=Path,default=HERE.parents[1]/'build/videos/elsewhere')
    parser.add_argument('--locale',choices=config['locales'],action='append')
    parser.add_argument('--ffmpeg',default=os.getenv('FFMPEG') or shutil.which('ffmpeg') or 'ffmpeg')
    parser.add_argument('--stills',nargs='+',type=float,help='render proof stills at these output times instead of MP4s')
    args = parser.parse_args()
    for locale in args.locale or config['locales']:
        config['locales'][locale]['catalog'] = mixed_shelf(locale)
        if args.stills:
            stills(args.ffmpeg, HERE/'videos', config, locale, args.out, args.stills)
        else:
            render(args.ffmpeg, HERE/'videos', config, locale, args.out)


if __name__ == '__main__':
    main()
