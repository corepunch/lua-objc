"""Recover optional original media from the last checkout containing the whole set."""
import argparse
from pathlib import Path
import subprocess

ROOT = Path(__file__).resolve().parents[1]
REV = "ccad84c7736c33cd40fdd249c77133cff7ee3ffc"
GROUPS = ("References/ClipJoin", "References/Screenshots", "docs/issue100",
          "docs/issue102", "reels/elsewhere/videos",
          "comparison/iphone_swiftui/captures/ios-26.5-iphone-17",
          "docs/research/diskmap-ux-review/screenshots",
          "References/Обзор-1.jpg", "References/Обзор-2.jpg",
          "apps/adventure-arena/docs/app-icon-concepts.jpg")


def restore(paths, destination=ROOT):
    def git(*args):
        return subprocess.check_output(["git", *args], cwd=ROOT)

    try:
        names = git("ls-tree", "-r", "--name-only", "-z", REV, "--", *paths)
    except subprocess.CalledProcessError:
        raise SystemExit(f"Media revision unavailable. Run git fetch --depth 1 origin {REV}")
    for name in names.decode().split("\0"):
        if not name:
            continue
        target = destination / name
        if target.exists():
            continue
        data = git("show", f"{REV}:{name}")
        target.parent.mkdir(parents=True, exist_ok=True)
        with target.open("xb") as output:
            output.write(data)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("paths", nargs="*", help="Original directories or files, relative to the repository")
    args = parser.parse_args()
    for path in args.paths:
        if not any(path == group or Path(path).parent == Path(group) for group in GROUPS):
            parser.error(f"Unknown media path {path}")
    restore(args.paths or GROUPS)
