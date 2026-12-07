#!/bin/bash
set -euo pipefail
device=${1:?existing booted iPhone simulator UDID}
app=${2:?installed Clip Join capture fixture bundle ID}
out=${3:?output directory}
shift 3
if [ "$#" -eq 0 ]; then set -- en-US de-DE es-ES fr-FR it pt-BR ru ja ko zh-Hans; fi
bundle=$(xcrun simctl get_app_container "$device" "$app" app)
data=$(xcrun simctl get_app_container "$device" "$app" data)
mkdir -p "$out" "$data/tmp"
recorder=''
stop_recording() {
    if [ -n "$recorder" ]; then
        kill -INT "$recorder" 2>/dev/null || true
        wait "$recorder" || true
        recorder=''
    fi
}
trap stop_recording EXIT
for locale do
    case "$locale" in
      en-US|de-DE|es-ES|fr-FR|it|pt-BR|ru|ja|ko|zh-Hans) ;;
      *) echo "Unsupported locale: $locale" >&2; exit 1;;
    esac
    dir="$out/$locale"; mkdir -p "$dir"
    for scene in join text stickers filters trim format; do
      if [ -s "$dir/$scene.mov" ]; then continue; fi
      sync="$data/tmp/clipjoin-preview"
      rm -f "$sync.go" "$sync.ready" "$sync.playing"
      SIMCTL_CHILD_CLIPJOIN_PREVIEW_SYNC="$sync" \
        SIMCTL_CHILD_CLIPJOIN_PREVIEW_SCENE="$scene" \
        SIMCTL_CHILD_CLIPJOIN_GALLERY_MEDIA="$bundle/Workspace/GalleryMedia" \
        SIMCTL_CHILD_CLIPJOIN_LOCALE="$locale" \
        xcrun simctl launch --terminate-running-process --stderr="$dir/$scene-native.log" "$device" "$app" \
          -AppleLanguages "($locale)" -AppleLocale "${locale//-/_}" >"$dir/$scene-launch.log" 2>&1
      for ((i=0;i<75;i++)); do
          if [ -s "$sync.ready" ]; then break; fi
          sleep .12
      done
      test "$(cat "$sync.ready" 2>/dev/null || true)" = "$locale/$scene" || {
          echo "$locale/$scene fixture did not prepare before timeout" >&2; exit 1; }
      xcrun simctl io "$device" recordVideo --codec=h264 --mask=ignored --force "$dir/$scene.partial.mov" >"$dir/$scene-recorder.log" 2>&1 &
      recorder=$!
      for ((i=0;i<70;i++)); do
          if grep -Fq 'Recording started' "$dir/$scene-recorder.log"; then break; fi
          kill -0 "$recorder"
          sleep .10
      done
      grep -Fq 'Recording started' "$dir/$scene-recorder.log"
      touch "$sync.go"
      for ((i=0;i<25;i++)); do
          if [ -s "$sync.playing" ]; then break; fi
          sleep .10
      done
      test "$(cat "$sync.playing" 2>/dev/null || true)" = "$locale/$scene" || {
          echo "$locale/$scene did not start native playback" >&2; exit 1; }
      sleep 4.2
      stop_recording
      test -s "$dir/$scene.partial.mov"
      mv "$dir/$scene.partial.mov" "$dir/$scene.mov"
      echo "Captured $locale/$scene"
    done
    printf %s "$locale" >"$dir/native-steps.txt"
done
