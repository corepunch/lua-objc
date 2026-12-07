#!/bin/bash
set -euo pipefail
device=${1:?existing simulator UDID}
app=${2:?installed fixture bundle identifier}
out=${3:?output directory}
shift 3
locale=${CLIPJOIN_GALLERY_LOCALE:-en-US}
case "$locale" in
    en-US|de-DE|es-ES|fr-FR|pt-BR) apple_locale=${locale/-/_} ;;
    it) apple_locale=it_IT ;;
    ru) apple_locale=ru_RU ;;
    ja) apple_locale=ja_JP ;;
    ko) apple_locale=ko_KR ;;
    zh-Hans) apple_locale=zh_CN ;;
    *) echo "Unsupported Clip Join gallery locale: $locale" >&2; exit 2 ;;
esac
if [ "$#" -eq 0 ]; then set -- join text stickers filters trim format; fi
mkdir -p "$out"
bundle=$(xcrun simctl get_app_container "$device" "$app" app)
data=$(xcrun simctl get_app_container "$device" "$app" data)
for shot do
    file="clipjoin-gallery-$locale-$shot.png"
    for retry in 1 2; do
        rm -f "$data/tmp/$file"
        SIMCTL_CHILD_CLIPJOIN_GALLERY_LOCALE="$locale" \
        SIMCTL_CHILD_LUA_OBJC_INTERNAL_CAPTURE_MANUAL=1 \
        SIMCTL_CHILD_LUA_OBJC_INTERNAL_SCREENSHOT="$file" \
        SIMCTL_CHILD_CLIPJOIN_GALLERY_SHOT="$shot" \
        SIMCTL_CHILD_CLIPJOIN_GALLERY_MEDIA="$bundle/Workspace/GalleryMedia" \
            xcrun simctl launch --terminate-running-process "$device" "$app" -AppleLanguages "($locale)" -AppleLocale "$apple_locale"
        for ((attempt=0;attempt<180;attempt++)); do
            if [ -s "$data/tmp/$file" ]; then break; fi
            sleep .25
        done
        if [ -s "$data/tmp/$file" ]; then break; fi
        echo "Capture $locale/$shot timed out on attempt $retry" >&2
    done
    test -s "$data/tmp/$file" || { echo "No capture for $locale/$shot" >&2; exit 1; }
    cp "$data/tmp/$file" "$out/$shot.png"
    rm -f "$data/tmp/$file"
    echo "Captured $locale/$shot"
done
