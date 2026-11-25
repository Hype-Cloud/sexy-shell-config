#!/bin/bash
# Sexy Shell Config (SSC) installer bootstrap.
#
#   bash -c "$(curl -fsSL https://github.com/Hype-Cloud/sexy-shell-config/releases/latest/download/get.sh)"
#
# The release workflow pins the version and the SHA-256 of its archive below.
# This script downloads that archive, verifies it, keeps a copy of the
# installer for later restores, and runs it. Files downloaded with curl are
# not quarantined, so macOS Gatekeeper is not involved.
set -euo pipefail

SSC_VERSION='@SSC_VERSION@'
SSC_SHA256='@SSC_SHA256@'
SSC_REPOSITORY='Hype-Cloud/sexy-shell-config'
ssc_temp=''
# Answers come from file descriptor 3: stdin, or the terminal (see main). Opened
# once, because reopening /dev/stdin would read a redirected file from the start.
exec 3<&0
# SSC uses only the native Apple silicon Homebrew. An Intel Homebrew in
# /usr/local is left alone and never used.
SSC_BREW=/opt/homebrew/bin/brew
# Homebrew asks before it installs dependencies. SSC has already asked.
export HOMEBREW_NO_ASK=1
SSC_HOMEBREW_INSTALLER=https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh
# Apple's Command Line Tools, and the file that makes softwareupdate list them.
SSC_CLT=/Library/Developer/CommandLineTools
SSC_CLT_REQUEST=/tmp/.com.apple.dt.CommandLineTools.installondemand.in-progress
SSC_CLT_SEARCH_LIMIT=600  # Seconds before SSC stops waiting for Apple's answer.

fail() { printf 'Error: %s\n' "$*" >&2; exit 1; }

sha256() {
  if command -v sha256sum >/dev/null; then sha256sum "$1" | cut -d' ' -f1
  else shasum -a 256 "$1" | cut -d' ' -f1; fi
}

# macOS: Apple silicon only. If this terminal runs under Rosetta, start the
# installer again as ARM64, so Homebrew and every tool install natively.
ensure_native_mac() {
  [[ $(sysctl -n hw.optional.arm64 2>/dev/null) == 1 ]] ||
    fail 'SSC needs a Mac with Apple silicon (M1 or later). Intel Macs are not supported.'
  [[ $(sysctl -n sysctl.proc_translated 2>/dev/null) == 1 ]] || return 0
  [[ -z ${SSC_ARM64_RELAUNCH:-} ]] || fail 'The installer could not start without Rosetta.'
  export SSC_ARM64_RELAUNCH=1
  if [[ -n ${BASH_EXECUTION_STRING:-} ]]; then
    exec arch -arm64 /bin/bash -c "$BASH_EXECUTION_STRING" "$0" "$@"
  elif [[ -f ${BASH_SOURCE[0]:-} ]]; then
    exec arch -arm64 /bin/bash "${BASH_SOURCE[0]}" "$@"
  fi
  # shellcheck disable=SC2016 # The command is shown to the user, not run.
  fail 'This terminal runs under Rosetta. Run the installer as bash -c "$(curl -fsSL URL)", or turn off "Open using Rosetta" for your terminal app in Finder (Get Info).'
}

# progress MESSAGE PID [LOG] [LIMIT]: waits for PID and returns its exit
# status. In a terminal it shows a moving bar and the elapsed time, so a long
# silent step does not look stuck. When LOG reports a percentage, the bar shows
# it instead. After LIMIT seconds (if set) it stops PID and returns 124.
progress() {
  local message=$1 pid=$2 log=${3:-} limit=${4:-0} start=$SECONDS width=20 position=0 step=1
  local percent filled bar line columns='' tty=''
  if [[ -t 1 ]]; then tty=yes; columns=$(terminal_columns); fi
  # ps, not kill -0: the process may run as root through sudo.
  while ps -p "$pid" >/dev/null 2>&1; do
    if (( limit > 0 && SECONDS - start >= limit )); then
      kill "$pid" 2>/dev/null || true
      wait "$pid" 2>/dev/null || true
      [[ -z $tty ]] || printf '\r\033[K'
      return 124
    fi
    if [[ -n $tty ]]; then
      percent=''
      if [[ -n $log && -r $log ]]; then
        percent=$(LC_ALL=C tr '\r' '\n' <"$log" | grep -Eo '[0-9]{1,3}(\.[0-9]+)?%' | tail -n 1 | cut -d. -f1 | tr -d %)
      fi
      if [[ $percent =~ ^[0-9]+$ ]] && (( percent <= 100 )); then
        filled=$(( percent * width / 100 ))
        printf -v bar '%*s' "$filled" ''; bar=${bar// /#}
        printf -v line '%-*s' "$width" "$bar"; line="[${line// /.}] $percent%"
      else
        # No percentage: a block moves back and forth.
        printf -v bar '%*s' "$width" ''; bar=${bar// /.}
        line="[${bar:0:position}####${bar:position+4}]"
        (( position += step ))
        if (( position <= 0 || position >= width - 4 )); then (( step = -step )); fi
      fi
      printf -v line '  %s %d:%02d %s' "$line" $(( (SECONDS - start) / 60 )) $(( (SECONDS - start) % 60 )) "$message"
      # One line that fits, so \r can redraw it.
      (( columns < 2 )) || line=${line:0:columns-1}
      printf '\r\033[K%s' "$line"
    fi
    sleep 1
  done
  [[ -z $tty ]] || printf '\r\033[K'
  wait "$pid"
}

# Installs Apple's Command Line Tools the way Homebrew does, with the same
# administrator authorization, but with visible progress: Apple's update
# service can take minutes to answer and Homebrew prints nothing meanwhile.
# When the service does not offer them, a person at the terminal is guided
# through Apple's download page; without one, Homebrew tries its own way.
ensure_command_line_tools() {
  [[ -e $SSC_CLT/usr/bin/git ]] && return 0
  local log label start=$SECONDS
  printf "\nStep 1 of 2: Apple's Command Line Tools, which Homebrew needs.\n"
  printf "This usually takes 5-20 minutes, depending on Apple's servers. Finding them\n"
  printf "can take several minutes on its own. That is normal: keep this window open.\n"
  log=$(mktemp)
  touch "$SSC_CLT_REQUEST" 2>/dev/null || sudo -n touch "$SSC_CLT_REQUEST" 2>/dev/null || true
  softwareupdate -l >"$log" 2>&1 &
  # Apple's service sometimes never answers. Give up after a while instead.
  progress "Searching Apple's servers" $! '' "$SSC_CLT_SEARCH_LIMIT" || true
  label=$(grep -B 1 -E 'Command Line Tools' "$log" | awk -F'*' '/^ *\*/ {print $2}' |
    sed -e 's/^ *Label: //' -e 's/^ *//' | sort -V | tail -n 1) || label=''
  if [[ -n $label ]]; then
    # shellcheck disable=SC2024 # The log belongs to the user on purpose.
    sudo -n softwareupdate -i "$label" >"$log" 2>&1 &
    progress 'Downloading and installing' $! "$log" || true
  fi
  rm -f -- "$SSC_CLT_REQUEST" 2>/dev/null || sudo -n rm -f -- "$SSC_CLT_REQUEST" 2>/dev/null || true
  rm -f -- "$log"
  if [[ ! -e $SSC_CLT/usr/bin/git ]]; then
    if [[ -t 3 && -t 1 ]]; then
      wait_for_manual_command_line_tools
    else
      printf "Apple's update service did not install the Command Line Tools. Homebrew tries another way next.\n"
      return 0
    fi
  fi
  sudo -n xcode-select --switch "$SSC_CLT" >/dev/null 2>&1 || true
  printf 'Command Line Tools installed in %d:%02d.\n' $(( (SECONDS - start) / 60 )) $(( (SECONDS - start) % 60 ))
}

# The last resort: Apple's download page, opened in the default browser. SSC
# waits until the tools are installed and then continues by itself.
wait_for_manual_command_line_tools() {
  local major url
  major=$(sw_vers -productVersion 2>/dev/null) || major=''
  major=${major%%.*}
  url="https://developer.apple.com/download/all/?q=Command%20Line%20Tools%20for%20Xcode%20${major}"
  printf "\nApple's update service does not offer the Command Line Tools for this Mac right now.\n"
  printf 'Install them by hand instead, which takes about 5 minutes:\n'
  printf '  1. Sign in with your Apple ID on the page that opens. It is free.\n'
  printf '  2. Download the newest "Command Line Tools for Xcode %s.x" that is not a beta.\n' "${major:-}"
  printf '  3. Open the downloaded file, then "Command Line Tools.pkg" in it, and install.\n'
  printf 'The page: %s\n' "$url"
  printf 'SSC waits here and continues by itself. To stop, press Ctrl+C and run SSC again later.\n'
  open "$url" >/dev/null 2>&1 || true
  ( while [[ ! -e $SSC_CLT/usr/bin/git ]]; do sleep 2; done ) &
  progress 'Waiting for the Command Line Tools' $!
}

# Installs the native Homebrew with its official installer if it is missing.
# SSC asks once, then sudo asks for the password in the usual way. Homebrew
# runs in its official non-interactive mode, which uses that authorization
# (sudo -n) and does not ask again.
ensure_homebrew() {
  [[ -x $SSC_BREW ]] && return 0
  printf '\nSSC installs its tools with Homebrew, the standard tool for adding software to a Mac.\n'
  printf 'SSC needs administrator permission to install Homebrew. This is a one-time setup.\n'
  printf 'macOS asks for your Mac password. Your password will not be stored.\n'
  ask 'Install Homebrew now? [Y/n] '
  case "$answer" in
    ''|y|Y|yes|YES) ;;
    *) fail 'SSC needs Homebrew on a Mac. Run the SSC installer again when you are ready.' ;;
  esac
  local installer shell_setup keepalive status=0
  installer=$(curl --fail --silent --show-error --location --proto '=https' --proto-redir '=https' \
    "$SSC_HOMEBREW_INSTALLER") || fail 'Could not download the Homebrew installer. Check your internet connection.'
  sudo -v -p 'Mac password for %u: ' ||
    fail 'SSC needs an administrator account to install Homebrew. Sign in as an administrator, or ask one to install Homebrew from brew.sh, then run SSC again.'
  # sudo remembers the password for 5 minutes, and downloading Apple's Command
  # Line Tools can take longer. Renew the authorization while Homebrew installs.
  # Detached from the terminal output, so nothing waits for it to end.
  ( while kill -0 "$$" 2>/dev/null; do sudo -n -v || exit 0; sleep 50; done ) </dev/null >/dev/null 2>&1 &
  keepalive=$!
  ensure_command_line_tools
  printf '\nStep 2 of 2: Homebrew. This takes a few minutes.\n'
  # Homebrew ends with "Next steps" that add it to ~/.zprofile and PATH unless
  # the shell already loads it. SSC does that (in a file ~/.zprofile loads), and
  # an edited managed ~/.zprofile would stop updates. So tell the installer
  # where that line will be: SHELL and ZDOTDIR are used only for this check.
  # Warnings, errors and progress are unchanged.
  shell_setup=$(mktemp -d)
  printf '%s\n' "eval \"\$(${SSC_BREW} shellenv)\"" >"$shell_setup/.zprofile"
  NONINTERACTIVE=1 SHELL=/bin/zsh ZDOTDIR=$shell_setup PATH="${SSC_BREW%/brew}:$PATH" \
    /bin/bash -c "$installer" <&3 || status=$?
  # Waiting keeps bash from reporting the stopped job ("Terminated: 15").
  { kill "$keepalive" && wait "$keepalive"; } 2>/dev/null || true
  sudo -k  # Forget the authorization now that Homebrew is installed.
  rm -rf -- "$shell_setup"
  (( status == 0 )) ||
    fail 'Homebrew could not be installed. Read the messages above, fix the problem and run the SSC installer again.'
  [[ -x $SSC_BREW ]] || fail "Homebrew finished, but ${SSC_BREW%/bin/brew} is missing. SSC needs the native Apple silicon Homebrew."
  printf '\nHomebrew is installed. SSC adds it to your shell, so there is nothing else to set up.\n\n'
}

# Prints a Python 3.9+ to run the installer with, preferring the native Homebrew
# build on macOS. Until Apple's Command Line Tools are installed, /usr/bin/python3
# only opens an install dialog, so it is tried only after them.
find_python() {
  local candidate
  local -a candidates=()
  if [[ $system == Darwin ]]; then
    candidates+=("${SSC_BREW%/brew}/python3")
    if xcode-select -p >/dev/null 2>&1; then candidates+=(/usr/bin/python3); fi
    candidate=$(command -v python3 2>/dev/null || true)
    [[ $candidate == /usr/bin/python3 ]] || candidates+=("$candidate")
  else
    candidates+=("$(command -v python3 2>/dev/null || true)")
  fi
  for candidate in "${candidates[@]}"; do
    if [[ -n $candidate && -x $candidate ]] &&
        "$candidate" -c 'import sys; sys.exit(sys.version_info < (3, 9))' 2>/dev/null; then
      printf '%s\n' "$candidate"
      return 0
    fi
  done
  return 1
}

as_root() {
  if [[ $(id -u) == 0 ]]; then "$@"; else sudo "$@"; fi
}

# Sets $python, offering to install Python with Homebrew or APT if it is missing.
ensure_python() {
  python=$(find_python) && return 0
  if [[ $system == Darwin ]]; then
    [[ -x $SSC_BREW ]] || fail 'Python 3.9+ is required. Install Homebrew from brew.sh, then run the SSC installer again.'
    # Homebrew needs no administrator permission for this, so just do it.
    printf '\nInstalling Python with Homebrew for the SSC installer.\n'
    "$SSC_BREW" install python3 <&3 || fail 'Homebrew could not install Python. Read the messages above and run the SSC installer again.'
  else
    ask 'The installer needs Python 3.9 or later. Install it with APT now? It uses sudo. [Y/n] '
    case "$answer" in
      ''|y|Y|yes|YES)
        if ! as_root apt-get update <&3 || ! as_root apt-get install -y python3 <&3; then
          fail 'APT could not install Python.'
        fi ;;
      *) fail 'Python 3.9+ is required. Install it with: sudo apt install python3' ;;
    esac
  fi
  python=$(find_python) || fail 'Python was installed, but a working Python 3.9+ was not found.'
}

# Prints running, installed or missing.
iterm2_state() {
  if [[ ${TERM_PROGRAM:-} == iTerm.app || ${LC_TERMINAL:-} == iTerm2 ]]; then
    echo running; return
  fi
  local app
  for app in /Applications/iTerm.app "$HOME/Applications/iTerm.app" \
      /Applications/iTerm2.app "$HOME/Applications/iTerm2.app"; do
    if [[ -d $app ]]; then echo installed; return; fi
  done
  if command -v mdfind >/dev/null &&
      [[ -n $(mdfind "kMDItemCFBundleIdentifier == 'com.googlecode.iterm2'" 2>/dev/null | head -n 1) ]]; then
    echo installed; return
  fi
  echo missing
}

# Prints the terminal width. Inside $(...) stdout is a pipe, and macOS tput
# then reports its 80-column default, so ask the terminal itself first.
terminal_columns() {
  local size
  if { size=$(stty size </dev/tty); } 2>/dev/null && [[ $size =~ ^[0-9]+\ ([0-9]+)$ ]] &&
      (( BASH_REMATCH[1] > 0 )); then
    echo "${BASH_REMATCH[1]}"
  elif [[ ${COLUMNS:-} =~ ^[0-9]+$ ]] && (( COLUMNS > 0 )); then
    echo "$COLUMNS"
  else
    tput cols 2>/dev/null || echo 80
  fi
}

# Prints the logo: block letters on wide UTF-8 terminals, ASCII otherwise.
banner() {
  local columns color='' reset='' dim='' line index=0 width pad
  local -a art colors
  columns=$(terminal_columns)
  if [[ -t 1 && ${TERM:-dumb} != dumb && -z ${NO_COLOR+x} ]]; then
    # Dim the terminal's own text color so the version stays readable on the
    # light and dark variants of Terminal's default Basic profile.
    reset=$'\033[0m'; dim=$'\033[2m'
  fi
  if [[ ${LC_ALL:-${LC_CTYPE:-${LANG:-}}} == *[Uu][Tt][Ff]-8* || ${LC_ALL:-${LC_CTYPE:-${LANG:-}}} == *[Uu][Tt][Ff]8* ]] &&
      (( columns >= 78 )); then
    width=77
    art=(
      '███████╗███████╗██╗  ██╗██╗   ██╗    ███████╗██╗  ██╗███████╗██╗     ██╗'
      '██╔════╝██╔════╝╚██╗██╔╝╚██╗ ██╔╝    ██╔════╝██║  ██║██╔════╝██║     ██║'
      '███████╗█████╗   ╚███╔╝  ╚████╔╝     ███████╗███████║█████╗  ██║     ██║'
      '╚════██║██╔══╝   ██╔██╗   ╚██╔╝      ╚════██║██╔══██║██╔══╝  ██║     ██║'
      '███████║███████╗██╔╝ ██╗   ██║       ███████║██║  ██║███████╗███████╗███████╗'
      '╚══════╝╚══════╝╚═╝  ╚═╝   ╚═╝       ╚══════╝╚═╝  ╚═╝╚══════╝╚══════╝╚══════╝'
      '                ██████╗ ██████╗ ███╗   ██╗███████╗██╗ ██████╗'
      '               ██╔════╝██╔═══██╗████╗  ██║██╔════╝██║██╔════╝'
      '               ██║     ██║   ██║██╔██╗ ██║█████╗  ██║██║  ███╗'
      '               ██║     ██║   ██║██║╚██╗██║██╔══╝  ██║██║   ██║'
      '               ╚██████╗╚██████╔╝██║ ╚████║██║     ██║╚██████╔╝'
      '                ╚═════╝ ╚═════╝ ╚═╝  ╚═══╝╚═╝     ╚═╝ ╚═════╝'
    )
    colors=(197 198 199 200 201 165 171 135 99 63 27 26)
  elif (( columns >= 76 )); then
    width=75
    art=(
      ' ___ _____  ____   __  ___ _  _ ___ _    _       ___ ___  _  _ ___ ___ ___ '
      '/ __| __\ \/ /\ \ / / / __| || | __| |  | |     / __/ _ \| \| | __|_ _/ __|'
      '\__ \ _| >  <  \ V /  \__ \ __ | _|| |__| |__  | (_| (_) | .` | _| | | (_ |'
      '|___/___/_/\_\  |_|   |___/_||_|___|____|____|  \___\___/|_|\_|_| |___\___|'
    )
    colors=(198 201 135 27)
  else
    width=17
    art=('SEXY SHELL CONFIG')
    colors=(201)
  fi
  # Center the logo as one block, so its letters stay aligned.
  pad=$(( columns > width ? (columns - width) / 2 : 0 ))
  printf '\n'
  for line in "${art[@]}"; do
    [[ -z $reset ]] || color=$'\033[1;38;5;'"${colors[index]}m"
    printf '%*s%s%s%s\n' "$pad" '' "$color" "$line" "$reset"
    index=$((index + 1))
  done
  line="Sexy Shell Config  $SSC_VERSION"
  printf '%*s%s%s%s\n\n' $(( columns > ${#line} ? (columns - ${#line}) / 2 : 0 )) '' "$dim" "$line" "$reset"
}

# update_summary OLD_VERSION START_TIME: what changed and how to go back.
update_summary() {
  local backup='' folder
  for folder in "$HOME/SSC Backups"/*_pre-update*; do
    # Folder names start with their time, so this run's backup sorts after START_TIME.
    if [[ -d $folder && ${folder##*/} > "$2" ]]; then backup=$folder; fi
  done
  printf '\nUpdated Sexy Shell Config from %s to %s.\n' "${1:-an earlier version}" "$SSC_VERSION"
  if [[ -n $backup ]]; then
    printf 'Your configuration from before this update is saved in:\n  %s\n' "$backup"
    printf 'To go back to it, follow README.txt in that folder.\n'
  else
    printf 'Your configuration files did not change, so no backup was needed.\n'
  fi
  printf 'To remove SSC and restore your shell from before the first SSC installation, type ssc-restore.\n'
  printf 'Packages, fonts and apps that SSC installed stay installed either way.\n'
  local cyan='' plain='' red=''
  if [[ -t 1 && ${TERM:-dumb} != dumb && -z ${NO_COLOR+x} ]]; then
    cyan=$'\033[1;36m'; plain=$'\033[0m'; red=$'\033[1;31m'
  fi
  printf '%sOpen a new terminal window or run %sexec zsh -l%s%s to load the update.%s\n' \
    "$red" "$cyan" "$plain" "$red" "$plain"
}

ask() {  # ask PROMPT -> sets $answer; Ctrl+D cancels.
  printf '%s' "$1"
  read -r answer <&3 || { printf '\nCanceled.\n'; exit 0; }
}

main() {
  [[ $SSC_VERSION != @*@ && $SSC_SHA256 != @*@ ]] ||
    fail 'Use the get.sh attached to a release. From a checkout, run ./install.sh instead.'
  # With curl URL | bash, stdin is the script itself. Read answers from the
  # terminal instead, without replacing the stdin bash reads the script from.
  if [[ ! -t 0 ]] && { : </dev/tty; } 2>/dev/null; then exec 3</dev/tty; fi
  local system data action options=() installed='' python=''
  system=$(uname -s)
  case "$system/$(uname -m)" in
    Darwin/*) ensure_native_mac "$@" ;;
    Linux/x86_64) ;;
    *) fail 'SSC supports Macs with Apple silicon and x86-64 Ubuntu or Debian, including WSL.' ;;
  esac
  data="${XDG_DATA_HOME:-$HOME/.local/share}/ssc"
  [[ $data == /* ]] || fail 'XDG_DATA_HOME must be an absolute path.'
  [[ ! -r $data/version ]] || installed=$(<"$data/version")

  if [[ ${1:-} == --update ]]; then
    # ssc-update: update an existing installation with its remembered choices.
    shift
    [[ -f $data/state.json ]] || fail 'SSC is not installed yet. Run the SSC installer first.'
    if [[ $installed == "$SSC_VERSION" ]]; then
      printf 'Sexy Shell Config %s is up to date.\n' "$SSC_VERSION"
      exit 0
    fi
    banner
    printf 'Updating Sexy Shell Config from %s to %s.\n' "${installed:-an earlier version}" "$SSC_VERSION"
    action=update
    options=(update --yes)
  else
    banner
    printf '  1) Install or update\n'
    printf '  2) Restore your original shell configuration\n'
    printf '  X) Cancel\n\n'
    ask 'Your choice [1/2/X] (Ctrl+C to cancel): '
    case "$answer" in
      1) action=install ;;
      2) action=restore ;;
      *) printf 'Canceled.\n'; exit 0 ;;
    esac
  fi

  if [[ $action == install ]]; then
    printf '\nThis backs up your existing shell settings to ~/SSC Backups and installs the shell dependencies'
    if [[ $system == Darwin ]]; then
      printf ' through Homebrew\n(Homebrew itself is installed if it is missing) and the MesloLGS NF fonts for your account'
    fi
    printf '.\n'
    ask "Force Nano? [Y/n] (Nano is a terminal text editor so simple even your grandma can quit it. If you're unsure, choose Y or press Enter.) (X or Ctrl+C to cancel) "
    case "$answer" in
      ''|y|Y|yes|YES) options+=(--force-nano) ;;
      n|N|no|NO) options+=(--no-force-nano) ;;
      x|X) printf 'Canceled.\n'; exit 0 ;;
      *) fail 'Choose Y or N and try again.' ;;
    esac
    options=(install --yes "${options[@]}")
    if [[ $system == Darwin ]]; then
      options+=(--install-homebrew)
      # Changing Apple Terminal profiles needs Terminal's Automation consent,
      # so do it only when the installer actually runs in Apple Terminal.
      if [[ ${TERM_PROGRAM:-} == Apple_Terminal ]]; then options+=(--macos-terminal); else options+=(--fonts); fi
      case "$(iterm2_state)" in
        missing)
          ask 'iTerm2 is a terminal app that shows this setup at its best. Install iTerm2 through Homebrew? [y/N] '
          case "$answer" in y|Y|yes|YES) options+=(--with-iterm2 --iterm2-profile) ;; esac ;;
        installed)
          options+=(--iterm2-profile)
          printf 'iTerm2 is installed. For the best experience, run SSC in iTerm2 after the installation.\n' ;;
        running)
          options+=(--iterm2-profile) ;;
      esac
    fi
  elif [[ $action == restore ]]; then
    ask $'\nRestore your original shell configuration? [y/N] '
    case "$answer" in y|Y|yes|YES) ;; *) printf 'Canceled.\n'; exit 0 ;; esac
    options=(restore --yes)
    if [[ $system == Darwin ]]; then options+=(--macos-terminal); fi
  fi

  # Homebrew comes first on macOS: it installs the Command Line Tools that
  # the system Python needs, and it can install a native Python.
  if [[ $system == Darwin && $action != restore ]]; then ensure_homebrew; fi
  ensure_python

  local archive
  mkdir -p "$data"
  chmod 700 "$data"
  ssc_temp=$(mktemp -d "$data/download.XXXXXX")
  trap '[[ -z $ssc_temp ]] || rm -rf -- "$ssc_temp"' EXIT
  archive="$ssc_temp/ssc-$SSC_VERSION.tar.gz"
  printf '\nDownloading SSC %s...\n' "$SSC_VERSION"
  curl --fail --silent --show-error --location --proto '=https' --proto-redir '=https' --output "$archive" \
    "https://github.com/$SSC_REPOSITORY/releases/download/$SSC_VERSION/ssc-$SSC_VERSION.tar.gz"
  [[ $(sha256 "$archive") == "$SSC_SHA256" ]] || fail 'The downloaded archive does not match its SHA-256 checksum.'
  tar -xzf "$archive" -C "$ssc_temp"
  [[ -f $ssc_temp/ssc-$SSC_VERSION/install.py ]] || fail 'The downloaded archive is incomplete.'

  # Keep the installer next to its state so a later restore works offline.
  # The previous copy comes back if this run fails.
  rm -rf -- "$data/installer.previous"
  if [[ -e $data/installer ]]; then mv -- "$data/installer" "$data/installer.previous"; fi
  mv -- "$ssc_temp/ssc-$SSC_VERSION" "$data/installer"

  local status=0 started
  started=$(date +%Y-%m-%d_%H-%M-%S)
  "$python" -B -E -s "$data/installer/install.py" "${options[@]}" "$@" <&3 || status=$?
  if (( status != 0 )); then
    if [[ -e $data/installer.previous ]]; then
      rm -rf -- "$data/installer"
      mv -- "$data/installer.previous" "$data/installer"
    fi
    return "$status"
  fi
  rm -rf -- "$data/installer.previous"
  # install.py removes the version file itself when it restores.
  [[ $action == restore ]] || printf '%s\n' "$SSC_VERSION" >"$data/version"
  if [[ $action == update ]]; then
    update_summary "$installed" "$started"
  fi
  if [[ $action == install ]]; then
    local cyan='' plain='' red=''
    if [[ -t 1 && ${TERM:-dumb} != dumb && -z ${NO_COLOR+x} ]]; then
      cyan=$'\033[1;36m'; plain=$'\033[0m'; red=$'\033[1;31m'
    fi
    # This shell still runs the old configuration, so the reload alias does not
    # exist here yet. In red, so nobody thinks the installation changed nothing.
    printf '\n%sOpen a new terminal window or run %sexec zsh -l%s%s to load SSC.%s\n' \
      "$red" "$cyan" "$plain" "$red" "$plain"
    printf 'From then on, your new alias %sreload%s restarts the shell the same way.\n' "$cyan" "$plain"
    if [[ $system == Darwin && ${TERM_PROGRAM:-} != Apple_Terminal && $(iterm2_state) != running ]]; then
      printf 'Select MesloLGS NF in your terminal profile to see the icons.\n'
    fi
  fi
  return "$status"
}

# Run unless the tests load the functions with source.
if [[ ${BASH_SOURCE[0]:-$0} == "$0" ]]; then
  main "$@"
  exit 0
fi
