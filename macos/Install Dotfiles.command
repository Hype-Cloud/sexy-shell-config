#!/bin/bash
set -euo pipefail
cd -- "$(dirname -- "$0")/Dotfiles"
printf 'This installs Zsh dotfiles, backs up existing settings, and sets MesloLGS NF in Apple Terminal.\n'
printf 'Homebrew and its shell dependencies will be installed if needed.\n'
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
./install.sh install --yes --install-homebrew "$nano_choice"
python3 terminal_setup.py install
printf '\nOpen a new Terminal window to see the icons. iTerm2 is recommended for the best experience.\n'
