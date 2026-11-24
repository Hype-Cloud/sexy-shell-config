#!/bin/bash
set -euo pipefail
cd -- "$(dirname -- "$0")/Dotfiles"
printf 'Restore your original Zsh settings and Apple Terminal profile fonts? [y/N] '
read -r answer
case "$answer" in
  y|Y|yes|YES) ;;
  *) exit 0 ;;
esac
./install.sh restore --yes
python3 terminal_setup.py restore
