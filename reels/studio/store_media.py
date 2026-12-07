#!/usr/bin/env python3
"""Prepare Luapp's App Store gallery and device-specific App Previews."""

import argparse
from dataclasses import dataclass
import hashlib
import io
import json
from pathlib import Path
import re
import subprocess
from tempfile import TemporaryDirectory

from PIL import Image, ImageCms, ImageColor, ImageDraw, ImageFont, ImageOps


FONT = "/System/Library/Fonts/Avenir Next.ttc"
FPS, DURATION = 30, 24
SRGB = ImageCms.createProfile("sRGB")
PROFILE = ImageCms.ImageCmsProfile(SRGB).tobytes()
FAMILIES = {
    "iphone": ((1320, 2868), (886, 1920), "IPHONE_67"),
    "ipad": ((2752, 2064), (1200, 1600), "IPAD_PRO_3GEN_129"),
}


@dataclass(frozen=True)
class Card:
    scene: str
    title: tuple
    color: str


CARDS = (
    Card("habit", ("Build a", "habit tracker."), "#F5BEA5"),
    Card("platformer", ("Make a", "3D platformer."), "#9DDEF0"),
    Card("racing", ("Build a", "racing game."), "#BCE8A4"),
    Card("prompt", ("Ask AI for", "a change."), "#F9B8CB"),
    Card("stats", ("Give your app", "a stats screen."), "#C8BBFF"),
    Card("source", ("Edit any", "source file."), "#F8CC92"),
    Card("templates", ("Start with", "a template."), "#B4D3FE"),
    Card("projects", ("Keep your ideas", "in one place."), "#F2C2BB"),
)
IPAD_CARDS = (
    Card("ipad-habit-chat", ("Build and run with AI.",), "#DCC8FF"),
    Card("platformer-cover", ("Make a 3D platformer.",), "#A9E9FF"),
    Card("racing-cover", ("Build a racing game.",), "#C8F5A7"),
    Card("stats", ("Give your app", "a stats screen."), "#B6E9FF"),
    Card("source", ("Edit code. Run it live.",), "#FFD1AC"),
)
STUDIO_ROCKET = (Path(__file__).resolve().parents[2]
                 / "apps/studio/Assets.xcassets/AppIcon.appiconset/AppIcon.png")
BEATS = (
    (0, 4.05, "Build a habit tracker", ""),
    (4.7, 8.2, "Make a 3D platformer", ""),
    (8.75, 12.5, "Build a racing game", ""),
    (13.8, 17.15, "Ask AI for a change", "OpenRouter key required"),
    (18.2, 20.7, "Edit any source file", ""),
    (21.25, 24, "Run it on your device", ""),
)
POSTER_SECONDS = 12.4
POSTER_TIMECODE = "00:00:12:12"


def font(size, bold=True):
    return ImageFont.truetype(FONT, size, index=8 if bold else 0)


def sha(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def rgb_capture(path, sizes):
    with Image.open(path) as source:
        if source.size not in sizes:
            raise ValueError(f"{path}: expected one of {sizes}, got {source.size}")
        if profile := source.info.get("icc_profile"):
            return ImageCms.profileToProfile(source, io.BytesIO(profile), SRGB, outputMode="RGB")
        return source.convert("RGB")


def gallery_card(source, card, family):
    (w, h), _, _ = FAMILIES[family]
    phone = family == "iphone"
    image = Image.new("RGB", (w, h), "#162136")
    draw = ImageDraw.Draw(image)
    text_size = round(h * (0.057 if phone else 0.061))
    text_font = font(text_size)
    x = round(w * (0.075 if phone else 0.09))
    y = round(h * (0.035 if phone else 0.04))
    lines = card.title if phone else (" ".join(card.title),)
    while max(draw.textlength(line, font=text_font) for line in lines) > w - 2 * x:
        text_size -= 2
        text_font = font(text_size)
    for index, line in enumerate(lines):
        draw.text((x, y + index * round(text_size * .97)), line, font=text_font,
                  anchor="lt", fill="#F6F7FF" if index == 0 and phone else card.color)
    top = round(h * (0.177 if phone else 0.132))
    bottom = round(h * (0.024 if phone else 0.022))
    scale = min((w - 2 * x) / source.width, (h - top - bottom) / source.height)
    screen = source.resize((round(source.width * scale), round(source.height * scale)), Image.Resampling.LANCZOS)
    left = (w - screen.width) // 2
    top += (h - bottom - top - screen.height) // 2
    inset = max(3, round(w * .004))
    box = (left - inset, top - inset, left + screen.width + inset - 1, top + screen.height + inset - 1)
    draw.rounded_rectangle(box, radius=inset * 3, fill=card.color)
    mask = Image.new("L", screen.size)
    ImageDraw.Draw(mask).rounded_rectangle((0, 0, screen.width - 1, screen.height - 1),
                                           radius=inset * 2, fill=255)
    image.paste(screen, (left, top), mask)
    return image


def gallery(captures, output, family):
    size, _, display_type = FAMILIES[family]
    directory = output / family / "screenshots"
    directory.mkdir(parents=True, exist_ok=True)
    assets = []
    seen = set()
    for index, card in enumerate(CARDS, 1):
        path = captures / f"{card.scene}.png"
        source_hash = sha(path)
        if source_hash in seen:
            raise ValueError(f"{path}: capture already used elsewhere in the gallery")
        seen.add(source_hash)
        sizes = (size, (2048, 2732), (2064, 2752)) if family == "ipad" else (size,)
        image = gallery_card(rgb_capture(path, sizes), card, family)
        target = directory / f"{index:02}-{card.scene}.jpg"
        image.save(target, quality=96, subsampling=0, icc_profile=PROFILE)
        assets.append({"file": target.name, "caption": " ".join(card.title), "source_sha256": source_hash})
    (directory.parent / "gallery.json").write_text(json.dumps({
        "display_type": display_type, "dimensions": size, "screenshots": assets,
    }, indent=2) + "\n")
    columns = 4
    cell_w = 220 if family == "iphone" else 330
    cell_h = round(size[1] / size[0] * cell_w)
    sheet = Image.new("RGB", (columns * (cell_w + 14) + 14, 2 * (cell_h + 14) + 14), "#0C1525")
    for index, asset in enumerate(assets):
        with Image.open(directory / asset["file"]) as image:
            thumbnail = image.resize((cell_w, cell_h), Image.Resampling.LANCZOS)
        sheet.paste(thumbnail, (14 + (index % columns) * (cell_w + 14),
                                14 + (index // columns) * (cell_h + 14)))
    sheet.save(directory.parent / "gallery-contact-sheet.jpg", quality=94, icc_profile=PROFILE)


def visible_view(node, identifier):
    if node["hidden"]:
        return None
    if node["identifier"] == identifier:
        return node
    for child in node["children"]:
        if match := visible_view(child, identifier):
            return match
    return None


def crop_view(source, window, layout):
    def rect(node):
        return tuple(map(float, re.findall(r"-?\d+(?:\.\d+)?", node["window"])))

    origin_x, origin_y, width, height = rect(layout)
    x, y, w, h = rect(window)
    box = (
        round((x - origin_x) * source.width / width),
        round((y - origin_y) * source.height / height),
        round((x + w - origin_x) * source.width / width),
        round((y + h - origin_y) * source.height / height),
    )
    if not (0 <= box[0] < box[2] <= source.width and 0 <= box[1] < box[3] <= source.height):
        raise ValueError(f"{window['identifier']}: capture region outside the iPad screenshot")
    return source.crop(box)


def ipad_gallery_card(source, card, rocket):
    size, _, _ = FAMILIES["ipad"]
    w, h = size
    game = card.scene in ("platformer-cover", "racing-cover")
    stats = card.scene == "stats"
    glow = ImageColor.getrgb("#352563" if not game else
                             "#214260" if card.scene == "platformer-cover" else "#3A3150")
    shade = ImageColor.getrgb("#100E20")
    gradient = Image.new("RGB", (192, 144))
    for y in range(gradient.height):
        for x in range(gradient.width):
            falloff = max(0, 1 - ((x / 182 - .70) ** 2 + (y / 138 - .75) ** 2) ** .65)
            gradient.putpixel((x, y), tuple(round(low + (high - low) * falloff)
                                            for low, high in zip(shade, glow)))
    image = gradient.resize(size, Image.Resampling.BICUBIC)
    draw = ImageDraw.Draw(image)
    mark_size = 82
    brand = ImageOps.fit(rocket, (mark_size, mark_size), Image.Resampling.LANCZOS)
    mask = Image.new("L", brand.size)
    ImageDraw.Draw(mask).rounded_rectangle((0, 0, mark_size - 1, mark_size - 1), radius=21, fill=255)
    image.paste(brand, (144, 82), mask)
    draw.text((251, 123), "Luapp", font=font(65), fill="#FBF8FF", anchor="lm")

    title_y = 734 if stats else 211
    title_font = font(158 if stats else 155)
    for index, line in enumerate(card.title):
        draw.text((144, title_y + index * 168), line, font=title_font, anchor="lt", fill=card.color)
    if card.scene == "ipad-habit-chat":
        draw.text((151, 397), "See your native app update right on iPad.", font=font(62, bold=False),
                  anchor="lt", fill="#E9E0FF")

    if stats:
        screen = ImageOps.contain(source, (1050, 1700), Image.Resampling.LANCZOS)
        left, top = 1890 - screen.width // 2, (h - screen.height) // 2
        radius = 73
    elif game:
        screen = ImageOps.contain(source, (2464, 1370), Image.Resampling.LANCZOS)
        left, top = (w - screen.width) // 2, 490 + (1350 - screen.height) // 2
        radius = 122
    else:
        screen = ImageOps.contain(source, (2464, 1480 if card.scene == "ipad-habit-chat" else 1565),
                                  Image.Resampling.LANCZOS)
        left, top = (w - screen.width) // 2, h - 98 - screen.height
        radius = 44

    border = 5
    draw.rounded_rectangle((left - border, top - border, left + screen.width + border - 1,
                            top + screen.height + border - 1), radius=radius + border, fill="#79728F")
    mask = Image.new("L", screen.size)
    ImageDraw.Draw(mask).rounded_rectangle((0, 0, screen.width - 1, screen.height - 1),
                                           radius=radius, fill=255)
    image.paste(screen, (left, top), mask)
    return image


def ipad_gallery(captures, output):
    size, _, display_type = FAMILIES["ipad"]
    directory = output / "screenshots"
    directory.mkdir(parents=True, exist_ok=True)
    rocket = rgb_capture(STUDIO_ROCKET, ((1024, 1024),))
    sheet = Image.new("RGB", (1468, 756), "#0C0D17")
    assets = []
    for index, card in enumerate(IPAD_CARDS):
        path = captures / f"{card.scene}.png"
        source = rgb_capture(path, (size,))
        if card.scene in ("platformer-cover", "racing-cover", "stats"):
            layout = json.loads(path.with_suffix(".json").read_text())
            identifier = "preview" if card.scene == "stats" else "scene"
            region = visible_view(layout, identifier)
            if region is None:
                raise ValueError(f"{path}: no visible {identifier} in the native capture")
            source = crop_view(source, region["children"][0] if identifier == "preview" else region, layout)
        rendered = ipad_gallery_card(source, card, rocket)
        target = directory / f"{index + 1:02}-{card.scene}.jpg"
        rendered.save(target, quality=95, subsampling=0, icc_profile=PROFILE)
        row, column = divmod(index, 3)
        row_count = min(3, len(IPAD_CARDS) - row * 3)
        left = (sheet.width - (row_count * 485 - 13)) // 2
        sheet.paste(rendered.resize((472, 354), Image.Resampling.LANCZOS),
                    (left + column * 485, 16 + row * 370))
        assets.append({"file": target.name, "caption": " ".join(card.title), "source_sha256": sha(path)})
    sheet.save(output / "Luapp-iPad-Gallery.jpg", quality=94, icc_profile=PROFILE)
    (output / "gallery.json").write_text(json.dumps({
        "display_type": display_type, "dimensions": size, "screenshots": assets,
    }, indent=2) + "\n")


def caption_frame(size, title, detail):
    w, h = size
    image = Image.new("RGBA", size)
    draw = ImageDraw.Draw(image)
    title_font = font(round(w * (.058 if w < 1000 else .046)))
    detail_font = font(round(w * (.033 if w < 1000 else .027)), bold=False)
    title_width = draw.textlength(title, font=title_font)
    detail_width = draw.textlength(detail, font=detail_font)
    width = max(title_width, detail_width) + round(w * .091)
    y = round(h * (.048 if w < 1000 else .042))
    box_height = round(h * (.047 if not detail else .075))
    draw.rounded_rectangle((round((w - width) / 2), y, round((w + width) / 2), y + box_height),
                           radius=round(w * .024), fill=(18, 30, 50, 239))
    draw.text((w // 2, y + box_height * (.5 if not detail else .34)), title, font=title_font,
              anchor="mm", fill="#FFFFFF")
    if detail:
        draw.text((w // 2, y + box_height * .73), detail, font=detail_font, anchor="mm", fill="#D9E7FF")
    return image


def validate_preview(ffmpeg, path, size, frames_expected=DURATION * FPS):
    inspect = subprocess.run([ffmpeg, "-hide_banner", "-i", str(path)], capture_output=True, text=True).stderr
    for field in ("h264 (High)", "yuv420p", f"{size[0]}x{size[1]}", "30 fps", "aac (LC)", "44100 Hz", "stereo"):
        if field not in inspect:
            raise ValueError(f"{path}: missing {field}\n{inspect}")
    decoded = subprocess.run([ffmpeg, "-v", "error", "-xerror", "-i", str(path), "-map", "0:v",
                              "-map", "0:a", "-progress", "pipe:1", "-f", "null", "-"],
                             check=True, capture_output=True, text=True).stdout
    frames = int(re.findall(r"^frame=\s*(\d+)", decoded, re.M)[-1])
    duration = frames_expected / FPS
    bitrate = round(path.stat().st_size * 8 / duration)
    if frames != frames_expected or not 10_000_000 <= bitrate <= 12_500_000:
        raise ValueError(f"{path}: unexpected frame count or bitrate ({frames}, {bitrate})")
    return {"frames": frames, "duration": duration, "dimensions": size, "average_container_bps": bitrate,
            "sha256": sha(path)}


def preview(captures, output, family, ffmpeg):
    _, size, _ = FAMILIES[family]
    directory = output / family
    directory.mkdir(parents=True, exist_ok=True)
    target = directory / f"Luapp-{family}-App-Preview.mp4"
    partial = directory / "preview-partial.mp4"
    source = captures / "preview-take.mov"
    w, h = size
    with TemporaryDirectory(prefix="luapp-captions-") as work:
        command = [ffmpeg, "-nostdin", "-v", "error", "-y", "-i", str(source)]
        # Simulator recording ends after the last screen change. Hold that
        # frame through the closing caption at a constant 30 frames per second.
        filters = [f"[0:v]trim=start=0.15:duration={DURATION},setpts=PTS-STARTPTS,fps={FPS},"
                   f"tpad=stop_mode=clone:stop_duration=3,scale={w}:{h},setsar=1[base]"]
        previous = "base"
        for index, (start, end, title, detail) in enumerate(BEATS, 1):
            image = Path(work) / f"{index}.png"
            caption_frame(size, title, detail).save(image)
            command += ["-i", str(image)]
            current = f"beat{index}"
            filters.append(f"[{previous}][{index}:v]overlay=enable='gte(t,{start})*lt(t,{end})'[{current}]")
            previous = current
        command += ["-f", "lavfi", "-i", "anullsrc=r=44100:cl=stereo", "-filter_complex_threads", "2",
                    "-filter_complex", ";".join(filters), "-map", f"[{previous}]", "-map", f"{len(BEATS) + 1}:a",
                    "-t", str(DURATION), "-c:v", "libx264", "-threads", "4", "-preset", "veryfast",
                    "-b:v", "11M", "-minrate", "11M", "-maxrate", "11M", "-bufsize", "11M",
                    "-x264-params", "filler=1", "-profile:v", "high", "-level:v", "4.0", "-pix_fmt", "yuv420p",
                    "-color_primaries", "bt709", "-color_trc", "bt709", "-colorspace", "bt709",
                    "-c:a", "aac", "-b:a", "256k", "-ar", "44100", "-ac", "2", "-movflags", "+faststart",
                    str(partial)]
        subprocess.run(command, check=True)
    report = validate_preview(ffmpeg, partial, size)
    partial.replace(target)
    subprocess.run([ffmpeg, "-v", "error", "-y", "-ss", str(POSTER_SECONDS), "-i", str(target), "-frames:v", "1",
                    str(directory / "recommended-poster.png")], check=True)
    (directory / "preview.json").write_text(json.dumps(dict(
        report, file=target.name, poster_timecode=POSTER_TIMECODE, source_sha256=sha(source),
    ), indent=2) + "\n")

STORY_TAKES = (
    ("store-tracker", .80, 250),
    ("platformer-chat", .32, 174),
    ("racing-chat", 12.16, 18),
    ("racing-edited", 3.66, 68),
    ("store-tracker", 9.60, 73),
)
STORY_FRAMES = sum(count for _, _, count in STORY_TAKES)
STORY_CAPTIONS = (
    (0, 1.40, "Build and run on your iPhone", ""),
    (1.45, 2.52, "Make changes with AI", "OpenRouter key required"),
    (2.54, 4.28, "My Habits updates live", ""),
    (4.35, 7.40, "Run the live preview", ""),
    (8.42, 11.55, "Build a 3D platformer", ""),
    (11.80, 14.08, "Preview a new sky", ""),
    (14.20, 16.98, "Customize a racing game", ""),
    (17.04, STORY_FRAMES / FPS, "Git and GitHub built in", ""),
)


def story_preview(takes, soundtrack, output, ffmpeg):
    """Adapt the approved story using only native video and explanatory captions."""
    _, size, _ = FAMILIES["iphone"]
    directory = output / "iphone"
    directory.mkdir(parents=True, exist_ok=True)
    target, partial = directory / "Luapp-iPhone-App-Preview.mp4", directory / "story-partial.mp4"
    w, h = size
    duration = STORY_FRAMES / FPS
    with TemporaryDirectory(prefix="luapp-story-") as work:
        command = [ffmpeg, "-nostdin", "-v", "error", "-y"]
        filters = []
        for index, (scene, start, count) in enumerate(STORY_TAKES):
            command += ["-ss", str(start), "-i", str(takes / f"preview-{scene}-take.mov")]
            filters.append(f"[{index}:v]fps={FPS},scale={w}:{h},setsar=1,"
                           f"tpad=stop_mode=clone:stop_duration=2.5,"
                           f"trim=end_frame={count},setpts=N/({FPS}*TB)[take{index}]")
        tracks = "".join(f"[take{index}]" for index in range(len(STORY_TAKES)))
        filters.append(f"{tracks}concat=n={len(STORY_TAKES)}:v=1:a=0[story]")
        filters.append("[story]drawbox=x=30:y=207:w=327:h=67:color=0x7758D7@0.92:t=5:"
                       "enable='gte(t,2.54)*lt(t,3.55)'[rename]")
        previous = "rename"
        for index, (start, end, title, detail) in enumerate(STORY_CAPTIONS):
            image = Path(work) / f"{index}.png"
            caption_frame(size, title, detail).save(image)
            command += ["-i", str(image)]
            current = f"caption{index}"
            filters.append(f"[{previous}][{len(STORY_TAKES) + index}:v]"
                           f"overlay=enable='gte(t,{start})*lt(t,{end})'[{current}]")
            previous = current
        command += ["-i", str(soundtrack), "-filter_complex_threads", "2",
                    "-filter_complex", ";".join(filters), "-map", f"[{previous}]",
                    "-map", f"{len(STORY_TAKES) + len(STORY_CAPTIONS)}:a",
                    "-t", str(duration), "-af", f"afade=t=out:st={duration - 1}:d=1",
                    "-r", str(FPS), "-fps_mode", "cfr", "-video_track_timescale", str(FPS * 1000),
                    "-c:v", "libx264", "-threads", "4", "-preset", "veryfast",
                    "-b:v", "11M", "-minrate", "11M", "-maxrate", "11M", "-bufsize", "11M",
                    "-x264-params", "filler=1", "-profile:v", "high", "-level:v", "4.0", "-pix_fmt", "yuv420p",
                    "-color_primaries", "bt709", "-color_trc", "bt709", "-colorspace", "bt709",
                    "-c:a", "aac", "-b:a", "256k", "-ar", "44100", "-ac", "2", "-movflags", "+faststart",
                    str(partial)]
        subprocess.run(command, check=True)
    report = validate_preview(ffmpeg, partial, size, STORY_FRAMES)
    partial.replace(target)
    (directory / "preview.json").write_text(json.dumps(dict(report, file=target.name), indent=2) + "\n")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--captures", type=Path)
    parser.add_argument("--out", type=Path, required=True)
    parser.add_argument("--ffmpeg", default="ffmpeg")
    parser.add_argument("--family", choices=FAMILIES, action="append")
    parser.add_argument("--only", choices=("gallery", "preview"))
    parser.add_argument("--ipad-gallery", action="store_true", help="Render the Luapp iPad gallery stills")
    parser.add_argument("--story-takes", type=Path)
    parser.add_argument("--soundtrack", type=Path)
    args = parser.parse_args()
    if args.story_takes:
        if not args.soundtrack:
            parser.error("--story-takes requires --soundtrack")
        story_preview(args.story_takes, args.soundtrack, args.out, args.ffmpeg)
        return
    if not args.captures:
        parser.error("--captures is required for a gallery or standard preview")
    if args.ipad_gallery:
        ipad_gallery(args.captures / "ipad", args.out)
        return
    for family in args.family or FAMILIES:
        if args.only != "preview":
            gallery(args.captures / family, args.out, family)
        if args.only != "gallery":
            preview(args.captures / family, args.out, family, args.ffmpeg)


if __name__ == "__main__":
    main()
