#!/bin/bash
# Simulate a browser download of the disk image and check that the installer
# chain runs from the quarantined volume without executing any file other
# than the launcher, and that nothing it installs carries the quarantine flag.
# This cannot click through the first-launch Gatekeeper dialog, which needs a
# person, so the launcher itself is started from a shell here.
set -euo pipefail

if [[ $# -ne 1 ]]; then
  echo 'Usage: check-quarantine.sh IMAGE.dmg' >&2
  exit 2
fi
launcher='Install Sexy Shell Config.command'
stage="$(mktemp -d)"
mountpoint="$stage/mount"
trap 'hdiutil detach -force "$mountpoint" >/dev/null 2>&1 || true; rm -rf -- "$stage"' EXIT
cp "$1" "$stage/download.dmg"
xattr -w com.apple.quarantine "0083;$(printf '%x' "$(date +%s)");Safari;$(uuidgen)" "$stage/download.dmg"
mkdir "$mountpoint"
hdiutil attach -readonly -nobrowse -noautoopen -mountpoint "$mountpoint" "$stage/download.dmg" >/dev/null

quarantine() { xattr -p com.apple.quarantine "$1" 2>/dev/null || printf 'none'; }
printf 'Quarantine on the launcher: %s\n' "$(quarantine "$mountpoint/$launcher")"
printf 'Quarantine on install.py:   %s\n' "$(quarantine "$mountpoint/.ssc/install.py")"
printf 'Gatekeeper assessment of the launcher (an unsigned script is expected to be rejected):\n'
spctl --assess --type open --context context:primary-signature -vv "$mountpoint/$launcher" 2>&1 || true

home="$stage/home"
mkdir "$home"
for answers in $'1\n\n' $'2\nn\n' $'3\ny\n'; do
  printf '%s' "$answers" | HOME="$home" XDG_DATA_HOME="$home/.local/share" \
    "$mountpoint/$launcher" --dry-run >/dev/null
done

# Write the configuration and fonts from the quarantined payload, the same
# way the launcher does, then check that the copies are not quarantined.
(
  cd "$mountpoint/.ssc"
  HOME="$home" XDG_DATA_HOME="$home/.local/share" SSC_LAUNCHER=disk-image \
    python3 -B -E -s install.py install --yes --skip-deps --no-force-nano >/dev/null
  HOME="$home" python3 -B -E -s -c \
    'import pathlib, terminal_setup; terminal_setup.install_fonts(pathlib.Path.home())'
  # Compile the exact -e statements terminal_font passes to osascript, without
  # sending Apple Events to Terminal on a headless runner.
  HOME="$home" python3 -B -E -s - "$stage/terminal-font.scpt" <<'PY'
import subprocess, sys
from unittest import mock
import terminal_setup
with mock.patch.object(terminal_setup.subprocess, "check_output", return_value="") as run:
    terminal_setup.terminal_font("default")
statements = run.call_args.args[0][1:-1]
subprocess.run(["/usr/bin/osacompile", "-o", sys.argv[1], *statements], check=True)
PY
)
flagged="$(find "$home" -type f -exec sh -c 'xattr -p com.apple.quarantine "$1" >/dev/null 2>&1 && echo "$1"' sh {} \;)"
if [[ -n $flagged ]]; then
  printf 'Installed files carry the quarantine flag:\n%s\n' "$flagged" >&2
  exit 1
fi
printf 'Installed %s files; none carry the quarantine flag.\n' "$(find "$home" -type f | wc -l | tr -d ' ')"
