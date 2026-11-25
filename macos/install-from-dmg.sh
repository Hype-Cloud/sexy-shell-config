#!/bin/bash
# The only executable file on the disk image. macOS Gatekeeper assesses this
# launcher once when it is opened from Finder. Everything else on the image is
# read as data by system interpreters (python3, osascript), so no other file
# from the quarantined image is ever executed directly.
set -euo pipefail
cd -- "$(dirname -- "$0")/.ssc"

printf 'Sexy Shell Config (SSC)\n\n'
printf '  1) Install or update\n'
printf '  2) Install or update, and install or update iTerm2 (recommended)\n'
printf '  3) Restore your original shell configuration\n'
printf '  X) Cancel\n\n'
printf 'Your choice [1/2/3/X] (Ctrl+C to cancel): '
read -r choice || choice=x
with_iterm2=no
case "$choice" in
  1) action=install ;;
  2) action=install; with_iterm2=yes ;;
  3) action=restore ;;
  *) printf 'Canceled.\n'; exit 0 ;;
esac

if [[ $action == install ]]; then
  printf '\nThis backs up your existing settings, installs Homebrew and the shell dependencies if needed,\n'
  printf 'installs the MesloLGS NF fonts for your account, and sets them in Apple Terminal.\n'
  if [[ $with_iterm2 == yes ]]; then
    printf 'It also installs or updates the stable release of iTerm2 through Homebrew.\n'
  fi
  printf "Force Nano? [Y/n] (Nano is a terminal text editor so simple even your grandma can quit it. If you're unsure, choose Y or press Enter.) (X or Ctrl+C to cancel) "
  read -r answer || answer=x
  case "$answer" in
    ''|y|Y|yes|YES) nano_choice=--force-nano ;;
    n|N|no|NO) nano_choice=--no-force-nano ;;
    x|X) printf 'Canceled.\n'; exit 0 ;;
    *) printf 'Choose Y or N and try again.\n' >&2; exit 1 ;;
  esac
  options=(install --yes --install-homebrew --macos-terminal "$nano_choice")
  if [[ $with_iterm2 == yes ]]; then options+=(--with-iterm2); fi
else
  printf '\nRestore your original Zsh settings and Apple Terminal profile fonts? [y/N/X] (Ctrl+C to cancel) '
  read -r answer || answer=x
  case "$answer" in
    y|Y|yes|YES) ;;
    *) printf 'Canceled.\n'; exit 0 ;;
  esac
  options=(restore --yes --macos-terminal)
fi

# On a Mac without the Command Line Developer Tools, /usr/bin/python3 asks
# macOS to offer their installation. That dialog is not a Gatekeeper prompt.
if ! command -v python3 >/dev/null ||
    ! python3 -c 'import sys; sys.exit(sys.version_info < (3, 9))' 2>/dev/null; then
  printf 'Python 3.9+ is required. If macOS offered to install the Command Line Developer Tools,\n' >&2
  printf 'finish that installation, then open this installer again.\n' >&2
  exit 1
fi

# -B: never try to write bytecode to the read-only image. -E -s: ignore
# PYTHON* variables and user site-packages so only the bundled code runs.
status=0
SSC_LAUNCHER=disk-image python3 -B -E -s install.py "${options[@]}" "$@" || status=$?
if (( status == 0 )) && [[ $action == install ]]; then
  printf '\nOpen a new terminal window to see the icons. iTerm2 is recommended for the best experience.\n'
fi
exit "$status"
