#!/bin/bash
set -euo pipefail
cd -- "$(dirname -- "$0")/.."
printf 'Restore your original Zsh settings and Apple Terminal profile fonts? [y/N/X] (Ctrl+C to cancel) '
read -r answer
case "$answer" in
  y|Y|yes|YES) ;;
  *) exit 0 ;;
esac
exec python3 install.py restore --yes --macos-terminal
