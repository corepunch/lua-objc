#!/bin/bash
# Capture and compose a localized store gallery on ONE existing simulator.
# Pair calls for each locale using distinct iPhone/iPad devices only.
set -euo pipefail
device=${1:?existing simulator UDID}
app=${2:?installed fixture bundle identifier}
family=${3:?iphone or ipad}
out=${4:?output root}
shift 4
case "$family" in
    iphone) display=IPHONE_67 ;;
    ipad) display=IPAD_PRO_3GEN_129 ;;
    *) exit 2 ;;
esac
repo=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)
if [ "$#" -eq 0 ]; then
    set -- en-US de-DE es-ES fr-FR it pt-BR ru ja ko zh-Hans
fi
mkdir -p "$out"
tmp=$(mktemp -d "$out/.raw-$family.XXXXXXXX")
trap 'rm -rf -- "$tmp"' EXIT
for locale do
    mkdir -p "$out/$locale"
    folder="$out/$locale/$family"
    if [ -e "$folder" ]; then echo "Refusing to overwrite $folder" >&2; exit 1; fi
    echo "Capturing $family/$locale"
    CLIPJOIN_GALLERY_LOCALE="$locale" bash "$repo/test/clipjoin-gallery/capture.sh" \
        "$device" "$app" "$tmp/input/$family" > "$out/$locale/$family-capture.log" 2>&1
    python3 "$repo/reels/clipjoin/gallery.py" --full-bleed --locale "$locale" \
        --family "$family" --captures "$tmp/input" --out "$tmp/output"
    asc screenshots validate --device-type "$display" --path "$tmp/output/$family" \
        > "$out/$locale/$family-preflight.json"
    mv "$tmp/output/gallery.json" "$out/$locale/$family-gallery.json"
    mv "$tmp/output/contact-sheet.jpg" "$out/$locale/$family-contact-sheet.jpg"
    mv "$tmp/output/$family" "$folder"
    rm -rf -- "$tmp/input/$family"
    echo "Verified $family/$locale: $folder"
done
