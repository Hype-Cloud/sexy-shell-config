#!/bin/bash
set -euo pipefail

if [[ $# -ne 2 ]]; then
  echo 'Usage: build-dmg.sh DOTFILES.tar.gz OUTPUT.dmg' >&2
  exit 2
fi

source_archive=$1
output=$2
root="$(cd -- "$(dirname -- "$0")/.." && pwd)"
stage="$(mktemp -d)"
trap 'rm -rf -- "$stage"' EXIT
volume="$stage/volume"
mkdir -p "$volume/Dotfiles"
tar -xzf "$source_archive" -C "$volume/Dotfiles" --strip-components 1
test -f "$volume/Dotfiles/install.py"
install -m 755 "$root/macos/Install Dotfiles.command" "$volume/Install Dotfiles.command"
install -m 755 "$root/macos/Restore Dotfiles.command" "$volume/Restore Dotfiles.command"
install -m 644 "$root/macos/Start Here.txt" "$volume/Start Here.txt"

curl --fail --silent --show-error --location --proto '=https' --proto-redir '=https' \
  https://iterm2.com/downloads/stable/iTerm2-3_7_9.zip -o "$stage/iTerm2.zip"
(
  cd "$stage"
  shasum -a 256 -c <<'SHA256'
beb96a1089b061c80e030101947aee13d54ba5e4058ad00b82e79633be29d3d2  iTerm2.zip
SHA256
)
ditto -x -k "$stage/iTerm2.zip" "$stage/iterm"
codesign --verify --deep --strict "$stage/iterm/iTerm.app"
ditto "$stage/iterm/iTerm.app" "$volume/iTerm.app"
ln -s /Applications "$volume/Applications"

hdiutil create -volname 'Hype Dotfiles' -fs HFS+ -format UDZO -srcfolder "$volume" "$output"
hdiutil verify "$output"
mountpoint="$stage/mount"
mkdir "$mountpoint"
hdiutil attach -readonly -nobrowse -noautoopen -mountpoint "$mountpoint" "$output"
trap 'hdiutil detach -force "$mountpoint" || true; rm -rf -- "$stage"' EXIT
test -x "$mountpoint/Install Dotfiles.command"
test -x "$mountpoint/Restore Dotfiles.command"
test -f "$mountpoint/Dotfiles/fonts/meslo/MesloLGS NF Regular.ttf"
codesign --verify --deep --strict "$mountpoint/iTerm.app"
hdiutil detach -force "$mountpoint"
trap 'rm -rf -- "$stage"' EXIT
