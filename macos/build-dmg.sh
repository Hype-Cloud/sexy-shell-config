#!/bin/bash
set -euo pipefail

if [[ $# -ne 2 ]]; then
  echo 'Usage: build-dmg.sh SSC.tar.gz OUTPUT.dmg' >&2
  exit 2
fi

source_archive=$1
output=$2
root="$(cd -- "$(dirname -- "$0")/.." && pwd)"
stage="$(mktemp -d)"
trap 'rm -rf -- "$stage"' EXIT
volume="$stage/volume"
mkdir -p "$volume/.ssc"
tar -xzf "$source_archive" -C "$volume/.ssc" --strip-components 1
test -f "$volume/.ssc/install.py"
for launcher in 'Install Config.command' 'Install Config with iTerm2.command'; do
  install -m 755 "$root/macos/install-from-dmg.sh" "$volume/$launcher"
done

hdiutil create -volname 'Sexy Shell Config' -fs HFS+ -format UDZO -srcfolder "$volume" "$output"
hdiutil verify "$output"
mountpoint="$stage/mount"
mkdir "$mountpoint"
hdiutil attach -readonly -nobrowse -noautoopen -mountpoint "$mountpoint" "$output"
trap 'hdiutil detach -force "$mountpoint" || true; rm -rf -- "$stage"' EXIT
test -x "$mountpoint/Install Config.command"
test -x "$mountpoint/Install Config with iTerm2.command"
test -x "$mountpoint/.ssc/macos/Restore Config.command"
test -f "$mountpoint/.ssc/fonts/meslo/MesloLGS NF Regular.ttf"
for entry in "$mountpoint"/*; do
  case "${entry##*/}" in
    'Install Config.command'|'Install Config with iTerm2.command') ;;
    *) printf 'Unexpected visible item: %s\n' "$entry" >&2; exit 1 ;;
  esac
done
hdiutil detach -force "$mountpoint"
trap 'rm -rf -- "$stage"' EXIT
