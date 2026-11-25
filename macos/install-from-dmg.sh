#!/bin/bash
set -euo pipefail
launcher=${0##*/}
cd -- "$(dirname -- "$0")/.ssc"
printf 'This installs Sexy Shell Config (SSC), backs up existing settings, and sets MesloLGS NF in Apple Terminal.\n'
printf 'Homebrew and its shell dependencies will be installed if needed.\n'
if [[ $launcher == 'Install Config with iTerm2.command' ]]; then
  printf 'This option also installs or updates the stable release of iTerm2 through Homebrew.\n'
fi
printf 'Continue? [y/N/X] (Ctrl+C to cancel) '
read -r answer
case "$answer" in
  y|Y|yes|YES) ;;
  *) exit 0 ;;
esac
printf "Force Nano? [Y/n] (Nano is a terminal text editor so simple even your grandma can quit it. If you're unsure, choose Y or press Enter.) (X or Ctrl+C to cancel) "
read -r answer
case "$answer" in
  ''|y|Y|yes|YES) nano_choice=--force-nano ;;
  n|N|no|NO) nano_choice=--no-force-nano ;;
  x|X) exit 0 ;;
  *) printf 'Choose Y or N and try again.\n' >&2; exit 1 ;;
esac
options=(--yes --install-homebrew --macos-terminal "$nano_choice")
if [[ $launcher == 'Install Config with iTerm2.command' ]]; then options+=(--with-iterm2); fi
if ! command -v python3 >/dev/null; then
  printf 'Python 3.9+ is required to run the installer.\n' >&2
  exit 1
fi
python3 install.py install "${options[@]}"
printf '\nOpen a new Terminal window to see the icons. iTerm2 is recommended for the best experience.\n'
printf 'To undo the setup, reopen the disk image and run this command in Terminal:\n'
printf '  %q\n' "$PWD/macos/Restore Config.command"
