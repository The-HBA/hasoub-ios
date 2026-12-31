#!/usr/bin/env bash
# Pictures of every screen of a simulator build, in English and Arabic, with invented data.
# Usage: scripts/screens.sh path/to/Hasoub.app output-folder [languages]   (macOS with Xcode; default "en ar")
set -euo pipefail
app=$1
out=$2
languages=${3:-en ar}
id=io.github.thehba.hasoub
mkdir -p "$out"

# The first available device of these names, if any.
pick() {
  xcrun simctl list devices available | grep -E "^ +($1) \(" | head -1 | grep -oE '[0-9A-F-]{36}' || true
}
any=$(xcrun simctl list devices available | grep -E '^ +iPhone' | head -1 | grep -oE '[0-9A-F-]{36}')
narrow=$(pick 'iPhone SE \(3rd generation\)|iPhone 13 mini|iPhone 16e|iPhone 17e|iPhone 16')
wide=$(pick 'iPhone 1[5-7] Pro Max|iPhone 1[5-7] Plus')

shot() {    # device, name, screen, language
  local locale=en_GB
  if [ "$4" = ar ]; then locale=ar_SA; fi
  xcrun simctl terminate "$1" $id >/dev/null 2>&1 || true
  local ready
  ready="$(xcrun simctl get_app_container "$1" $id data)/tmp/demo-ready"
  rm -f "$ready"
  xcrun simctl launch "$1" $id -demo "$3" -AppleLanguages "($4)" -AppleLocale $locale >/dev/null
  # The app says when its invented data is in place; a slow machine takes longer.
  for _ in $(seq 60); do [ -e "$ready" ] && break; sleep 1; done
  [ -e "$ready" ] || echo "not ready in time: $2" >&2
  sleep 5
  xcrun simctl io "$1" screenshot "$out/$2.png" >/dev/null
}

start() {
  xcrun simctl boot "$1" || true
  xcrun simctl bootstatus "$1" -b >/dev/null
  xcrun simctl install "$1" "$app"
  # The first start after installing is slow: let it happen before any picture.
  xcrun simctl launch "$1" $id -demo home >/dev/null
  sleep 45
}

screens="home chats dates check progress finished exports detail sending sent failed pair guide shortcut"
device=${narrow:-$any}
start "$device"
for language in $languages; do
  for screen in $screens; do shot "$device" "$language-$screen" "$screen" "$language"; done
done
# Large text.
xcrun simctl ui "$device" content_size accessibility-large
for language in $languages; do
  for screen in home chats detail sent; do shot "$device" "$language-large-$screen" "$screen" "$language"; done
done
xcrun simctl ui "$device" content_size large
xcrun simctl shutdown "$device"

if [ -n "$wide" ] && [ "$wide" != "$device" ]; then
  start "$wide"
  for language in $languages; do
    for screen in home detail; do shot "$wide" "$language-wide-$screen" "$screen" "$language"; done
  done
fi
ls "$out"
