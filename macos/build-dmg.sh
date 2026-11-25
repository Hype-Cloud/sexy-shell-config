#!/bin/bash
set -euo pipefail

if [[ $# -ne 2 ]]; then
  echo 'Usage: build-dmg.sh SSC.tar.gz OUTPUT.dmg' >&2
  exit 2
fi

launcher='Install Sexy Shell Config.command'
source_archive=$1
output=$2
root="$(cd -- "$(dirname -- "$0")/.." && pwd)"
stage="$(mktemp -d)"
trap 'rm -rf -- "$stage"' EXIT
volume="$stage/volume"
mkdir -p "$volume/.ssc"
tar -xzf "$source_archive" -C "$volume/.ssc" --strip-components 1
test -f "$volume/.ssc/install.py"
# The payload is data for python3 and osascript. Clearing every executable bit
# keeps the launcher as the only file on the image that macOS could execute.
find "$volume/.ssc" -type f -exec chmod 644 {} +
find "$volume/.ssc" -type d -exec chmod 755 {} +
install -m 755 "$root/macos/install-from-dmg.sh" "$volume/$launcher"

hdiutil create -volname 'Sexy Shell Config' -fs HFS+ -format UDZO -srcfolder "$volume" "$output"
hdiutil verify "$output"
mountpoint="$stage/mount"
mkdir "$mountpoint"
hdiutil attach -readonly -nobrowse -noautoopen -mountpoint "$mountpoint" "$output"
trap 'hdiutil detach -force "$mountpoint" || true; rm -rf -- "$stage"' EXIT
test -x "$mountpoint/$launcher"
test -f "$mountpoint/.ssc/fonts/meslo/MesloLGS NF Regular.ttf"
for entry in "$mountpoint"/*; do
  [[ ${entry##*/} == "$launcher" ]] || { printf 'Unexpected visible item: %s\n' "$entry" >&2; exit 1; }
done
executables="$(find "$mountpoint/.ssc" -type f -perm -u+x)"
if [[ -n $executables ]]; then
  printf 'Unexpected executable files in the payload:\n%s\n' "$executables" >&2
  exit 1
fi
# Drive every menu option through the mounted image in dry-run mode.
smoke_home="$stage/home"
for answers in $'1\n\n' $'2\nn\n' $'3\ny\n'; do
  rm -rf -- "$smoke_home"
  mkdir "$smoke_home"
  printf '%s' "$answers" | HOME="$smoke_home" XDG_DATA_HOME="$smoke_home/.local/share" \
    "$mountpoint/$launcher" --dry-run
done
printf 'X\n' | "$mountpoint/$launcher"
hdiutil detach -force "$mountpoint"
trap 'rm -rf -- "$stage"' EXIT
