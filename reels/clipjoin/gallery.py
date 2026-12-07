#!/usr/bin/env python3
"""Compose the Clip Join App Store gallery from unaltered in-app captures.

Capture input: <root>/<iphone|ipad>/<slot>.<png|jpg|jpeg>.
A whole real app capture, including each tool's UI, is scaled to fit. The
headline and background are the only marketing elements added above/behind it.
Use --full-bleed to overlay copy on the edge-to-edge editor capture instead.
"""
import argparse
from dataclasses import dataclass
import hashlib
import json
from pathlib import Path

from PIL import Image, ImageColor, ImageDraw, ImageFont, ImageOps

FONT_DEFAULT = Path("/System/Library/Fonts/Avenir Next.ttc")


@dataclass(frozen=True)
class Card:
    slot: str
    lines: tuple[str, str]
    dark: str
    bright: str


CARDS = (
    Card("join", ("Merge clips", "into one video"), "#0D1938", "#80D1FF"),
    Card("text", ("Add your", "own text"), "#271438", "#E1ADFF"),
    Card("stickers", ("Decorate with", "stickers"), "#2D1226", "#FFABC6"),
    Card("filters", ("Choose from", "23 filters"), "#142B25", "#A9F0B7"),
    Card("trim", ("Trim to the", "best bits"), "#251B11", "#FFCE7B"),
    Card("format", ("Frame it", "your way"), "#161D3D", "#A9B6FF"),
)
SIZES = {"iphone": (1320, 2868), "ipad": (2048, 2732)}


def color(value):
    return ImageColor.getrgb(value)


def background(size, card, num):
    """Build a smooth spotlight with two RGB stops; no screenshot used as wallpaper."""
    w, h = size
    sw, sh = 132, round(132 * h / w)
    dark, accent = color(card.dark), color(card.bright)
    origin = 0.29 if num % 2 else 0.71
    dark_corner = (5, 9, 20)
    pixels = []
    for y in range(sh):
        ty = y / (sh - 1)
        for x in range(sw):
            tx = x / (sw - 1)
            spot = max(0, 1 - ((tx - origin) / .99) ** 2 - ((ty - .67) / .69) ** 2)
            spot *= spot
            top = max(0, 1 - abs(.21 - ty) * 1.15)
            pixels.append(tuple(round(dark_corner[k] + (dark[k] - dark_corner[k]) * top
                                      + (accent[k] - dark[k]) * (spot * .25))
                                for k in range(3)))
    image = Image.new("RGB", (sw, sh))
    image.putdata(pixels)
    return image.resize(size, Image.Resampling.BICUBIC)


def display_font(path, point_size):
    return ImageFont.truetype(str(path), point_size, index=8 if path == FONT_DEFAULT else 0)


def place_headline(image, card, family, font_path):
    w, h = image.size
    draw = ImageDraw.Draw(image)
    # Keep both tablet and phone above-the-fold lines large and count words,
    # not characters, when splitting a headline.
    max_width = .88 * w
    fs = round(h * (.059 if family == "ipad" else .067))
    font = display_font(font_path, fs)
    while max(draw.textlength(line, font=font) for line in card.lines) > max_width:
        fs -= 2
        font = display_font(font_path, fs)

    header_center = h * (.115 if family == "ipad" else .113)
    advance = fs * .96
    for i, (line, fill) in enumerate(zip(card.lines, ("#F9FAFE", card.bright))):
        x0, y0, x1, y1 = draw.textbbox((0, 0), line, font=font)
        top = round(header_center - advance / 2 + i * advance - (y1 - y0) / 2)
        left = round((w - (x1 - x0)) / 2)
        draw.text((left - x0, top - y0), line, fill=fill, font=font)


def capture_box(size, capture_size, family):
    w, h = size
    top = round(h * (.227 if family == "ipad" else .205))
    bottom = round(h * (.029 if family == "ipad" else .027))
    max_w = round(w * (.883 if family == "ipad" else .917))
    max_h = h - top - bottom
    source_w, source_h = capture_size
    scale = min(max_w / source_w, max_h / source_h)
    cw, ch = round(source_w * scale), round(source_h * scale)
    left = (w - cw) // 2
    top += (max_h - ch) // 2
    return left, top, cw, ch


def place_capture(image, capture, card, family):
    left, top, cw, ch = capture_box(image.size, capture.size, family)
    capture = capture.resize((cw, ch), resample=Image.Resampling.LANCZOS)
    # The edge belongs to the mockup, not to the captured UI. Keep the capture
    # itself rectangular and complete so all tool rows stay visible.
    draw = ImageDraw.Draw(image)
    outline = tuple(round(v * .55) for v in color(card.bright))
    draw.rounded_rectangle((left - 7, top - 7, left + cw + 6, top + ch + 6),
                           radius=10, outline=outline, width=3, fill="#070C15")
    image.paste(capture, (left, top))


def resolve_capture(root, family, slot):
    matches = [p for p in (root / family).glob(slot + ".*")
               if p.suffix.lower() in {".png", ".jpg", ".jpeg"}]
    if len(matches) != 1:
        raise ValueError(f"{family}/{slot}: expected exactly one capture; found {matches}")
    return matches[0]


def render(capture, family, card, number, font_path):
    image = background(SIZES[family], card, number)
    place_headline(image, card, family, font_path)
    place_capture(image, capture, card, family)
    return image


STORE_CAPTIONS = json.loads(Path(__file__).with_name("store-captions.json").read_text())
LOCALES = tuple(STORE_CAPTIONS)
FONT_DIR = FONT_DEFAULT.parent
STORE_FONT_CHOICES = {
    "ru": (Path("/Library/Fonts/SF-Compact-Display-Heavy.otf"), 0),
    "ja": (next(FONT_DIR.glob("* W8.ttc"), FONT_DIR / "Hiragino Sans GB.ttc"), 0),
    "ko": (FONT_DIR / "AppleSDGothicNeo.ttc", 16),
    "zh-Hans": (FONT_DIR / "Hiragino Sans GB.ttc", 2),
}


def store_font(locale, size, override=FONT_DEFAULT):
    if override != FONT_DEFAULT:
        return display_font(override, size)
    if locale not in STORE_FONT_CHOICES:
        return display_font(FONT_DEFAULT, size)
    path, index = STORE_FONT_CHOICES[locale]
    return ImageFont.truetype(str(path), size, index=index)


def render_full_bleed(capture, family, card, font_path, locale="en-US"):
    """Use the real editor as the canvas, preserving the whole tool area."""
    w, h = SIZES[family]
    # If the capture is from a taller portrait screen, place the difference at
    # the top of the editor preview, never at the bottom rows of tool controls.
    scale = w / capture.width
    filled_height = round(capture.height * scale)
    if filled_height >= h:
        scaled = capture.resize((w, filled_height), Image.Resampling.LANCZOS)
        image = scaled.crop((0, filled_height - h, w, filled_height))
    else:
        # Keep the entire width (including edge tools) with minor adaptation
        # rather than cropping a device whose screen aspect is slightly wider.
        image = capture.resize((w, h), Image.Resampling.LANCZOS)
    lines = STORE_CAPTIONS[locale][card.slot]
    scrim_height = round(h * .23)
    opacity = Image.new("L", (1, scrim_height))
    opacity.putdata([round(208 * (1 - 3 * t * t + 2 * t * t * t))
                     for t in (y / (scrim_height - 1) for y in range(scrim_height))])
    image.paste(Image.new("RGB", (w, scrim_height), card.dark), (0, 0),
                opacity.resize((w, scrim_height)))
    draw = ImageDraw.Draw(image)
    fs = round(w * (.093 if family == "ipad" else .113))
    font = store_font(locale, fs, font_path)
    while max(draw.textlength(line, font=font) for line in lines) > w * .87:
        fs -= 2
        font = store_font(locale, fs, font_path)
    start = round(h * .037)
    for i, (line, fill) in enumerate(zip(lines, ("#F9FAFE", card.bright))):
        x0, y0, x1, _ = draw.textbbox((0, 0), line, font=font)
        position = (round((w - (x1 - x0)) / 2) - x0, start - y0 + round(i * fs * .91))
        draw.text((position[0], position[1] + round(fs * .034)), line,
                  fill="#070C15", font=font, stroke_width=max(1, round(fs * .026)))
        draw.text(position, line, fill=fill, font=font)
    return image


def sha(contents):
    return hashlib.sha256(contents).hexdigest()


def read_inputs(root, families, cards):
    inputs = []
    for family in families:
        fingerprints = {}
        for number, card in cards:
            source = resolve_capture(root, family, card.slot)
            blob = source.read_bytes()
            with Image.open(source) as handle:
                capture = ImageOps.exif_transpose(handle).convert("RGB")
            cw, ch = capture.size
            w, h = SIZES[family]
            # An 11-inch iPad capture is slightly taller than the 12.9-inch
            # upload canvas; contain it as-is rather than stretching it.
            tolerance = .12 if family == "ipad" else .08
            if abs((cw / ch) / (w / h) - 1) > tolerance or min(cw, ch) < 600:
                raise ValueError(f"{source}: capture must be a portrait {family} app screen, got {cw}×{ch}")
            fingerprint = sha(capture.tobytes())
            if fingerprint in fingerprints:
                raise ValueError(f"{source}: identical capture already used for {fingerprints[fingerprint]}")
            fingerprints[fingerprint] = source
            inputs.append((family, number, card, source, blob, capture))
    return inputs


def make_contact_sheet(outputs, path):
    thumb_width = 183
    gap = 18
    previews = []
    for paths in outputs.values():
        sizes = []
        for output in paths:
            with Image.open(output) as image:
                sizes.append(ImageOps.contain(image, (thumb_width, 400), Image.Resampling.LANCZOS))
        previews.append(sizes)
    sheet = Image.new("RGB", (max(map(len, previews)) * (thumb_width + gap) + gap,
                              sum(max(im.height for im in row) + gap for row in previews) + gap),
                      "#111621")
    top = gap
    for row in previews:
        for i, image in enumerate(row):
            x = gap + i * (thumb_width + gap) + (thumb_width - image.width) // 2
            sheet.paste(image, (x, top))
        top += max(im.height for im in row) + gap
    sheet.save(path, quality=92, optimize=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--captures", type=Path, required=True)
    parser.add_argument("--out", type=Path, required=True)
    parser.add_argument("--family", choices=tuple(SIZES), action="append")
    parser.add_argument("--slot", choices=[card.slot for card in CARDS], action="append",
                        help="Restrict to selected slots for QA; omit for App Store delivery")
    parser.add_argument("--font", type=Path, default=FONT_DEFAULT, help="Override with a bold .ttf")
    parser.add_argument("--locale", choices=LOCALES, default="en-US", help="App Store locale of the native captures")
    parser.add_argument("--full-bleed", action="store_true", help="Overlay headlines on full native editor captures")
    args = parser.parse_args()
    if args.locale != "en-US" and not args.full_bleed:
        parser.error("--locale requires --full-bleed")
    families = tuple(dict.fromkeys(args.family or SIZES))
    cards = [(i, card) for i, card in enumerate(CARDS, 1)
             if not args.slot or card.slot in args.slot]
    try:
        inputs = read_inputs(args.captures, families, cards)
    except ValueError as exc:
        parser.error(str(exc))
    manifests = {family: [] for family in families}
    outputs = {family: [] for family in families}
    for family, number, card, source, blob, capture in inputs:
        target = args.out / family / f"{number:02d}-{card.slot}.jpg"
        target.parent.mkdir(parents=True, exist_ok=True)
        image = (render_full_bleed(capture, family, card, args.font, args.locale) if args.full_bleed
                 else render(capture, family, card, number, args.font))
        image.save(target, quality=95, subsampling=0, optimize=True)
        outputs[family].append(target)
        manifests[family].append({
            "filename": target.name, "caption": " ".join(
                STORE_CAPTIONS[args.locale][card.slot] if args.full_bleed else card.lines),
            "size": list(SIZES[family]), "locale": args.locale, "sha256": sha(target.read_bytes()),
            "capture": str(source.relative_to(args.captures)), "capture_sha256": sha(blob),
        })
    make_contact_sheet(outputs, args.out / "contact-sheet.jpg")
    (args.out / "gallery.json").write_text(json.dumps(manifests, indent=2) + "\n")


if __name__ == "__main__":
    main()
