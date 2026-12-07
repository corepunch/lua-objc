#!/usr/bin/env python3
"""Cut authentic Clip Join iPhone footage and overlay the localized store headlines."""

import argparse
import hashlib
import json
import re
import subprocess as sp
from pathlib import Path
from tempfile import TemporaryDirectory

from PIL import Image, ImageDraw

from gallery import CARDS, STORE_CAPTIONS, store_font

W, H, FPS, SECONDS = 886, 1920, 30, 24
BEATS = ("join", "text", "stickers", "filters", "trim", "format")
APPLE_SPEC = ("https://developer.apple.com/help/app-store-connect/reference/"
              "app-information/app-preview-specifications")


def headline(locale, key):
    """Match the two-tone gallery typography without obscuring editing controls."""
    card = next(card for card in CARDS if card.slot == key)
    lines = STORE_CAPTIONS[locale][key]
    assert len(lines) == 2 and all(lines)
    height = round(H * .24)
    fade = Image.new("L", (1, height))
    fade.putdata([round(219 * (1 - 3 * t * t + 2 * t * t * t))
                  for t in (y / (height - 1) for y in range(height))])
    image = Image.new("RGBA", (W, H))
    background = Image.new("RGBA", (W, height), card.dark)
    background.putalpha(fade.resize((W, height)))
    image.alpha_composite(background)
    draw = ImageDraw.Draw(image)
    size = round(W * .109)
    font = store_font(locale, size)
    while max(draw.textlength(line, font=font) for line in lines) > W * .87:
        size -= 2
        if size < 30:
            raise ValueError(f"{locale}/{key}: title will not fit")
        font = store_font(locale, size)
    start = round(H * .061)  # below the status bar and clear of tool controls
    for i, (line, fill) in enumerate(zip(lines, ("#F9FAFE", card.bright))):
        x0, y0, x1, y1 = draw.textbbox((0, 0), line, font=font)
        top = start + i * round(size * .98)
        assert top + y1 - y0 < height
        x, y = round((W - (x1 - x0)) / 2) - x0, top - y0
        draw.text((x, y + round(size * .034)), line, fill="#070C15", font=font,
                  stroke_width=max(1, round(size * .026)))
        draw.text((x, y), line, fill=fill, font=font)
    return image


def sha(path):
    digest = hashlib.sha256()
    with path.open("rb") as file:
        while chunk := file.read(1024 * 1024):
            digest.update(chunk)
    return digest.hexdigest()


def inspect(ffmpeg, path):
    return sp.run([ffmpeg, "-hide_banner", "-i", str(path)], text=True,
                  capture_output=True).stderr


def validate(ffmpeg, path):
    head = inspect(ffmpeg, path)
    for expected in ("h264 (High)", "yuv420p", f"{W}x{H}", "30 fps", "aac (LC)",
                     "44100 Hz", "stereo"):
        if expected not in head:
            raise ValueError(f"{path}: missing {expected}\n{head}")
    decoded = sp.run([ffmpeg, "-nostdin", "-v", "error", "-xerror", "-i", str(path),
                      "-map", "0:v", "-map", "0:a", "-progress", "pipe:1", "-f", "null", "-"],
                     capture_output=True, text=True, check=True).stdout
    frames = int(re.findall(r"^frame=\s*(\d+)", decoded, re.M)[-1])
    bitrate = round(8 * path.stat().st_size / SECONDS)
    if frames != FPS * SECONDS or not 10_000_000 < bitrate < 12_500_000:
        raise ValueError(f"{path}: wrong frame count or bitrate ({frames}, {bitrate})")
    return {"frames": frames, "duration": SECONDS, "dimensions": [W, H],
            "average_container_bps": bitrate, "sha256": sha(path)}


def render(ffmpeg, capture_root, output, locale):
    captures = {key: capture_root / locale / (key + ".mov") for key in BEATS}
    evidence = capture_root / locale / "native-steps.txt"
    if not evidence.is_file() or evidence.read_text() != locale:
        raise ValueError(f"{locale}: missing completed native capture")
    for capture in captures.values():
        original_info = inspect(ffmpeg, capture)
        source_size = re.search(r"Video: [^\n]*?\b(\d{3,5})x(\d{3,5})\b", original_info)
        if not source_size or abs(int(source_size[1]) / int(source_size[2]) - W / H) > .02:
            raise ValueError(f"{locale}: native input is not iPhone portrait\n{original_info}")
    directory = output / locale
    directory.mkdir(parents=True, exist_ok=True)
    master = directory / f"clip-join-{locale}.mp4"
    working = master.with_name(".01-App-Preview.partial.mp4")
    with TemporaryDirectory(prefix="clipjoin-headlines-") as tmp:
        args = [ffmpeg, "-nostdin", "-v", "error", "-y"]
        for capture in captures.values():
            args += ["-threads", "2", "-i", str(capture)]
        for beat in BEATS:
            card = Path(tmp) / (beat + ".png")
            headline(locale, beat).save(card)
            args += ["-i", str(card)]
        args += ["-f", "lavfi", "-i", "anullsrc=r=44100:cl=stereo"]
        filters = []
        for n in range(len(BEATS)):
            # Exclude only the subsecond pre-roll, not a feature or UI state.
            filters.append(f"[{n}:v]trim=start=0.15:duration=4,setpts=PTS-STARTPTS,"
                           f"fps={FPS},scale={W}:{H},setsar=1[v{n}]")
            filters.append(f"[v{n}][{n+len(BEATS)}:v]overlay[q{n}]")
        filters.append("".join(f"[q{i}]" for i in range(len(BEATS)))
                       + f"concat=n={len(BEATS)}:v=1:a=0[video]")
        args += ["-filter_complex_threads", "2", "-filter_complex", ";".join(filters),
                 "-map", "[video]", "-map", f"{2*len(BEATS)}:a",
                 "-t", str(SECONDS), "-c:v", "libx264", "-threads", "4", "-preset", "veryfast",
                 "-b:v", "11M", "-minrate", "11M", "-maxrate", "11M", "-bufsize", "11M",
                 "-x264-params", "filler=1", "-profile:v", "high", "-level:v", "4.0",
                 "-pix_fmt", "yuv420p", "-color_primaries", "bt709", "-color_trc", "bt709",
                 "-colorspace", "bt709", "-c:a", "aac", "-b:a", "256k", "-ar", "44100",
                 "-ac", "2", "-movflags", "+faststart", str(working)]
        sp.run(args, check=True)
    verification = validate(ffmpeg, working)
    working.replace(master)
    manifest = dict(verification, locale=locale, source_sha256={k: sha(v) for k, v in captures.items()},
                    captions={key: STORE_CAPTIONS[locale][key] for key in BEATS},
                    device="iPhone portrait", source="Native Clip Join editor simulator recording",
                    audio="Silent stereo AAC; simulator recording contains no source audio",
                    specifications=APPLE_SPEC, recommended_poster="00:00:01:00")
    (directory / "preview.json").write_text(json.dumps(manifest, ensure_ascii=False, indent=2) + "\n")
    print(f"{locale}: {master} ({verification['frames']} frames, verified)", flush=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--captures", type=Path, required=True)
    parser.add_argument("--out", type=Path, required=True)
    parser.add_argument("--ffmpeg", default="ffmpeg")
    parser.add_argument("--locale", choices=STORE_CAPTIONS, action="append")
    args = parser.parse_args()
    for locale in args.locale or STORE_CAPTIONS:
        render(args.ffmpeg, args.captures, args.out, locale)


if __name__ == "__main__":
    main()
