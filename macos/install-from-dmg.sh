#!/bin/bash
set -euo pipefail
cd -- "$(dirname -- "$0")/.."
printf 'This installs Sexy Shell Config (SSC), backs up existing settings, and sets MesloLGS NF in Apple Terminal.\n'
printf 'Homebrew and its shell dependencies will be installed if needed.\n'
if [[ ${1:-} == --iterm2 ]]; then
  printf 'This option also installs or updates the stable release of iTerm2 through Homebrew.\n'
fi
printf 'Continue? [y/N] '
read -r answer
case "$answer" in
  y|Y|yes|YES) ;;
  *) exit 0 ;;
esac
printf "Force Nano? [Y/n] (Nano is a terminal text editor so simple even your grandma can quit it. If you're unsure, choose Y or press Enter.) "
read -r answer
case "$answer" in
  ''|y|Y|yes|YES) nano_choice=--force-nano ;;
  n|N|no|NO) nano_choice=--no-force-nano ;;
  *) printf 'Choose Y or N and try again.\n' >&2; exit 1 ;;
esac
if [[ ${1:-} == --iterm2 ]]; then
  python3 terminal_setup.py iterm2 ||
    printf 'iTerm2 could not be installed or updated. Continuing with the shell configuration.\n' >&2
fi
./install.sh install --yes --install-homebrew "$nano_choice"
python3 terminal_setup.py install
printf '\nOpen a new Terminal window to see the icons. iTerm2 is recommended for the best experience.\n'
printf 'To undo the setup, reopen the disk image and run this command in Terminal:\n'
printf '  %q\n' "$PWD/macos/Restore Config.command"
