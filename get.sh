#!/bin/bash
# Sexy Shell Config (SSC) installer bootstrap.
#
#   bash -c "$(curl -fsSL https://github.com/Hype-Cloud/sexy-shell-config/releases/latest/download/get.sh || echo exit 1)"
#
# The release workflow pins the version and the SHA-256 of its archive below.
# This script downloads that archive, verifies it and runs its installer,
# which keeps its copy for later restores. Files downloaded with curl are
# not quarantined, so macOS Gatekeeper is not involved.
set -euo pipefail

SSC_VERSION='@SSC_VERSION@'
SSC_SHA256='@SSC_SHA256@'
SSC_REPOSITORY='Hype-Cloud/sexy-shell-config'
ssc_temp=''
# Answers come from file descriptor 3: stdin, or the terminal (see main). Opened
# once, because reopening /dev/stdin would read a redirected file from the start.
# Not when bash reads this script itself from stdin (curl URL | bash): stdin is
# then the script, not answers, and bash 3.2, the macOS default, crashes on a
# later redirection once its own script input has been duplicated.
[[ -z ${BASH_EXECUTION_STRING:-} && -z ${BASH_SOURCE[0]:-} ]] || exec 3<&0
# SSC uses only the native Apple silicon Homebrew. An Intel Homebrew in
# /usr/local is left alone and never used.
SSC_BREW=/opt/homebrew/bin/brew
# Where macOS keeps apps for all users (iTerm2 is looked for there).
SSC_APPLICATIONS=/Applications
# Homebrew's official settings for a quieter install: no extra question (SSC
# has asked), no hints about its environment variables, no notes about
# /usr/bin tools that SSC's PATH puts after Homebrew's, and no list of new
# packages after an update. Progress, package names, warnings and errors stay.
export HOMEBREW_NO_ASK=1 HOMEBREW_NO_ENV_HINTS=1 HOMEBREW_NO_PATH_SHADOW_CHECK=1 HOMEBREW_NO_UPDATE_REPORT_NEW=1
# Homebrew's official macOS installer package. On Apple silicon it needs neither
# Git nor Apple's Command Line Tools, and Homebrew installs bottles and casks
# without them (docs.brew.sh/Installation). SSC installs it only when macOS
# accepts it as notarized and it is signed by Homebrew's Developer ID below.
SSC_HOMEBREW_PKG=https://github.com/Homebrew/brew/releases/latest/download/Homebrew.pkg
SSC_HOMEBREW_TEAM=927JGANW46
# Optional Apple Command Line Tools after the installation: the file that makes
# softwareupdate list them, and how long SSC looks for them.
SSC_CLT_REQUEST=/tmp/.com.apple.dt.CommandLineTools.installondemand.in-progress
SSC_CLT_SEARCH_LIMIT=120
SSC_CLT_STALL_LIMIT=300  # Seconds without download progress before SSC stops waiting.
SSC_CLT_DOWNLOADS=https://developer.apple.com/download/all/

fail() {
  if [[ -t 2 ]]; then printf '%sError:%s %s\n' "${S_RED:-}" "${S_RESET:-}" "$*" >&2; else printf 'Error: %s\n' "$*" >&2; fi
  exit 1
}

# One look for every step: pink headings like the logo and `tips`, dim
# explanations, cyan commands, green success, orange warnings, red errors.
# The same 256-color shades as tips, about 4.5:1 on white and on black: bold
# basic cyan and yellow turn bright in Terminal and iTerm2 and become
# unreadable on a light background.
# Plain text without a terminal or with NO_COLOR.
style() {
  S_RESET='' S_BOLD='' S_DIM='' S_HEAD='' S_CMD='' S_OK='' S_WARN='' S_RED=''
  if [[ -t 1 && ${TERM:-dumb} != dumb && -z ${NO_COLOR+x} ]]; then
    S_RESET=$'\033[0m' S_BOLD=$'\033[1m' S_DIM=$'\033[38;5;243m' S_HEAD=$'\033[1;38;5;163m' S_CMD=$'\033[1;38;5;30m'
    S_OK=$'\033[38;5;28m' S_WARN=$'\033[1;38;5;130m' S_RED=$'\033[1;31m'
  fi
}
style
section() { printf '\n%s%s%s\n' "$S_HEAD" "$1" "$S_RESET"; }
explain() { printf '%s%s%s\n' "$S_DIM" "$1" "$S_RESET"; }

# A release version (vX.Y.Z, or a vX.Y.Z-beta.N / -rc.N pre-release, as the
# release workflow accepts them) as a key that sorts in release order: a
# pre-release before its release, beta before rc. Fails for anything else.
version_key() {
  local re='^v(0|[1-9][0-9]{0,8})\.(0|[1-9][0-9]{0,8})\.(0|[1-9][0-9]{0,8})(-(beta|rc)\.([1-9][0-9]{0,3}))?$'
  local rank=3
  [[ $1 =~ $re ]] || return 1
  case ${BASH_REMATCH[5]} in beta) rank=1 ;; rc) rank=2 ;; esac
  printf '%09d%09d%09d%d%04d' "${BASH_REMATCH[1]}" "${BASH_REMATCH[2]}" "${BASH_REMATCH[3]}" "$rank" "${BASH_REMATCH[6]:-0}"
}

# Whether release $1 is newer than release $2; false unless both are releases.
newer_version() {
  local a b
  a=$(version_key "$1") && b=$(version_key "$2") || return 1
  [[ $a > $b ]]
}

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

# startup_folder: prints where Zsh would read its startup files instead of
# HOME and returns 0; returns 1 when they are read from HOME (issue #58).
# Same rules as startup_folder in install.py, and like it runs none of the
# user's startup code: the exported ZDOTDIR (not in VS Code's terminal,
# which exports a temporary one of its own and then loads the user's files),
# then assignments in ~/.zshenv, which Zsh reads before ZDOTDIR matters.
startup_folder() {
  local value line folder
  local assignment='(^|[[:space:];&|(])((export|typeset|declare)[[:space:]]+(-[[:alnum:]]+[[:space:]]+)*)?ZDOTDIR=([^[:space:]]*)'
  if [[ -n ${VSCODE_INJECTION:-} ]]; then value=''; else value=${ZDOTDIR:-}; fi
  if [[ -n $value && $(cd -P -- "${value/#\~/$HOME}" 2>/dev/null && pwd) != "$(cd -P -- "$HOME" && pwd)" ]]; then
    printf '%s (ZDOTDIR, set in the environment)' "$value"
    return 0
  fi
  [[ -r $HOME/.zshenv ]] || return 1
  while IFS= read -r line || [[ -n $line ]]; do
    [[ ! $line =~ ^[[:space:]]*# && $line =~ $assignment ]] || continue
    folder=${BASH_REMATCH[5]%;}
    folder=${folder#[\"\']}
    folder=${folder%[\"\']}
    folder=${folder%/}
    # shellcheck disable=SC2016 # $HOME and ${HOME} as written in the file.
    case $folder in
      '$HOME' | '${HOME}' | '~' | "$HOME") ;;
      *) printf '%s (ZDOTDIR, set in ~/.zshenv)' "${folder:-an empty value}"; return 0 ;;
    esac
  done <"$HOME/.zshenv"
  return 1
}

# progress MESSAGE PID [LOG] [LIMIT] [SKIP] [STALL]: waits for PID and returns
# its exit status. In a terminal it shows a moving bar and the elapsed time, so
# a long silent step does not look stuck; when LOG reports a percentage, the bar
# shows it. It stops waiting early and returns:
#   124 after LIMIT seconds, and stops PID;
#   125 when LOG has not changed for STALL seconds, and leaves PID running;
#   130 when S is pressed (SKIP=stop stops PID, SKIP=leave leaves it running),
#       or after Ctrl+C (ssc_interrupted), which always leaves PID running.
# S is read from the answers on fd 3.
progress() {
  local message=$1 pid=$2 log=${3:-} limit=${4:-0} skip=${5:-} stall=${6:-0}
  local start=$SECONDS width=20 position=0 step=1 size=-1 changed=$SECONDS current
  local percent filled bar line elapsed plain shown room columns='' tty='' key='' hint=''
  if [[ -t 1 ]]; then tty=yes; columns=$(terminal_columns); fi
  # S skips a step that has not started, or only ends SSC's waiting for one that runs on.
  case $skip in
    stop) hint='  Press S to skip' ;;
    leave) hint='  Press S to stop waiting' ;;
  esac
  # ps, not kill -0: the process may run as root through sudo.
  while ps -p "$pid" >/dev/null 2>&1; do
    if [[ -n ${ssc_interrupted:-} ]]; then
      [[ -z $tty ]] || printf '\r\033[K'
      return 130
    fi
    if (( limit > 0 && SECONDS - start >= limit )); then
      kill "$pid" 2>/dev/null || true
      wait "$pid" 2>/dev/null || true
      [[ -z $tty ]] || printf '\r\033[K'
      return 124
    fi
    if (( stall > 0 )) && [[ -n $log ]]; then
      current=$(wc -c <"$log" 2>/dev/null || echo 0)
      if (( current != size )); then size=$current; changed=$SECONDS; fi
      if (( SECONDS - changed >= stall )); then
        [[ -z $tty ]] || printf '\r\033[K'
        return 125
      fi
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
      printf -v elapsed '%d:%02d' $(( (SECONDS - start) / 60 )) $(( (SECONDS - start) % 60 ))
      # One line that fits, so \r can redraw it. In a narrow window the message
      # gets shorter or goes first: the S hint is how to leave an optional step.
      shown=" $message"
      plain="  $line $elapsed$shown$hint"
      if (( columns >= 2 && ${#plain} > columns - 1 )); then
        room=$(( ${#shown} - (${#plain} - (columns - 1)) ))
        if (( room >= 6 )); then shown="${shown:0:room-3}..."; else shown=''; fi
        plain="  $line $elapsed$shown$hint"
      fi
      if (( columns >= 2 && ${#plain} > columns - 1 )); then
        line=${plain:0:columns-1}
      else
        line="  $S_HEAD$line$S_RESET $S_DIM$elapsed$S_RESET$shown${hint:+$S_DIM$hint$S_RESET}"
      fi
      printf '\r\033[K%s' "$line"
    fi
    if [[ -n $skip ]]; then
      key=''
      # A timeout returns more than 128; a closed input returns at once.
      read -r -s -n 1 -t 1 key <&3 || (( $? > 128 )) || sleep 1
      if [[ $key == [sS] ]]; then
        if [[ $skip == stop ]]; then
          kill "$pid" 2>/dev/null || true
          wait "$pid" 2>/dev/null || true
        fi
        [[ -z $tty ]] || printf '\r\033[K'
        return 130
      fi
    else
      sleep 1
    fi
  done
  [[ -z $tty ]] || printf '\r\033[K'
  wait "$pid"
}

# Succeeds when macOS accepts PKG as notarized and Homebrew's Developer ID
# Installer certificate signed it.
verify_homebrew_pkg() {
  local signature
  spctl --assess --type install "$1" >/dev/null 2>&1 || return 1
  signature=$(pkgutil --check-signature "$1" 2>/dev/null) || return 1
  grep -q 'Notarization: trusted by the Apple notary service' <<<"$signature" &&
    grep -Eq "^ *1\. Developer ID Installer: .+ \(${SSC_HOMEBREW_TEAM}\)\$" <<<"$signature"
}

# Installs the native Homebrew from its official package if it is missing.
# SSC asks once, then sudo asks for the password in the usual way, only for
# the package installer. Apple's Command Line Tools are not needed.
ensure_homebrew() {
  [[ -x $SSC_BREW ]] && return 0
  section 'Homebrew'
  explain 'Homebrew installs and manages the command-line tools SSC needs.'
  explain 'SSC needs administrator permission to install Homebrew. This is a one-time'
  explain 'setup. macOS may ask for your administrator password.'
  explain 'Nothing appears while you type it. SSC does not store your password.'
  ask 'Install Homebrew now? [Y/n] '
  case "$answer" in
    ''|y|Y|yes|YES) ;;
    *) fail 'SSC needs Homebrew on a Mac. Run the SSC installer again when you are ready.' ;;
  esac
  # The package installs Homebrew for the account logged in at the Mac's screen.
  [[ $(stat -f '%Su' /dev/console 2>/dev/null) == "$(id -un)" ]] ||
    fail 'Run SSC from the account that is logged in at this Mac, not over SSH or as another user.'
  local folder package log status=0 keepalive
  folder=$(mktemp -d)
  package="$folder/Homebrew.pkg"
  printf '\nDownloading Homebrew from github.com/Homebrew/brew...\n'
  curl --fail --location --proto '=https' --proto-redir '=https' --progress-bar --output "$package" \
    "$SSC_HOMEBREW_PKG" </dev/null ||
    { rm -rf -- "$folder"; fail 'Could not download Homebrew. Check your internet connection and run SSC again.'; }
  verify_homebrew_pkg "$package" ||
    { rm -rf -- "$folder"; fail "The downloaded Homebrew package is not signed by Homebrew and notarized by Apple, so SSC did not install it."; }
  printf '%sThe package is signed by Homebrew and notarized by Apple.%s\n' "$S_OK" "$S_RESET"
  sudo -v -p 'Mac password for %u: ' ||
    { rm -rf -- "$folder"; fail 'SSC needs an administrator account to install Homebrew. Sign in as an administrator, or ask one to install Homebrew from brew.sh, then run SSC again.'; }
  sudo -n installer -pkg "$package" -target / </dev/null || status=$?
  rm -rf -- "$folder"
  if (( status != 0 )) || [[ ! -x $SSC_BREW ]]; then
    sudo -k
    (( status == 0 )) ||
      fail 'Homebrew could not be installed. Read the messages above, fix the problem and run the SSC installer again.'
    fail "Homebrew finished, but ${SSC_BREW%/bin/brew} is missing. SSC needs the native Apple silicon Homebrew."
  fi
  got_by_get+=(homebrew)  # For the list after a restore (issue #16).
  touch_id_now  # With the same password, before anything from the internet runs.
  # The optional Command Line Tools use the same password. The authorization
  # is kept alive only for that step and forgotten right after it, before
  # Homebrew or any other code from the internet runs.
  if [[ ${clt_wanted:-} == yes ]]; then
    ( while kill -0 "$$" 2>/dev/null; do sudo -n -v || exit 0; sleep 50; done ) </dev/null >/dev/null 2>&1 &
    keepalive=$!
    install_command_line_tools
    { kill "$keepalive" && wait "$keepalive"; } 2>/dev/null || true
  fi
  sudo -k  # Forget the authorization now that Homebrew is installed.
  # The package has no update history yet. The first brew update sets it up
  # (and installs Homebrew's own Git); do it now, quietly, so a later update
  # does not surprise anyone with messages about it.
  log=$(mktemp)
  "$SSC_BREW" update --quiet </dev/null >"$log" 2>&1 &
  if progress 'Setting up Homebrew updates' $!; then
    rm -f -- "$log"
  else
    printf 'Homebrew works. Setting up its updates did not finish;\nthe next brew update tries again.\n'
    printf 'Details: %s\n' "$log"
  fi
  printf '%sHomebrew is installed.%s SSC adds it to your shell,\nso there is nothing else to set up.\n' \
    "$S_OK" "$S_RESET"
}

# Touch ID for sudo (issue #34). Offered once, on a first interactive
# installation, only where Apple's LocalAuthentication says Touch ID can be
# used now (also with a Magic Keyboard) and it is not on for sudo yet.
# --touch-id and --no-touch-id decide without asking; nothing else turns it on.
# touch_id.sh from the verified release does the work; get.sh reads no PAM file.
decide_touch_id() {
  local script="$ssc_temp/ssc-$SSC_VERSION/touch_id.sh"
  case $1 in
    no) return 0 ;;
    yes) touch_id=yes; return 0 ;;
  esac
  [[ -z $installed ]] && interactive || return 0
  [[ $(sh "$script" state 2>/dev/null) == off ]] && sh "$script" available || return 0
  printf '\n'
  explain 'Touch ID can approve sudo commands instead of your password.'
  explain 'It is a setting for this Mac; your password keeps working.'
  ask 'Enable Touch ID for sudo? [y/N] '
  case "$answer" in y|Y|yes|YES) touch_id=yes ;; esac
}

# Turns on Touch ID for sudo while a step's sudo authorization is still valid,
# so it needs no password of its own. Optional: a failure only says so.
touch_id_now() {
  [[ ${touch_id:-} == yes ]] && sudo -n -v 2>/dev/null || return 0
  touch_id=tried
  section 'Touch ID for sudo'
  sh "$ssc_temp/ssc-$SSC_VERSION/touch_id.sh" on </dev/null ||
    printf 'SSC continues without it. To try again later: ssc touch-id on\n'
}

# Working Command Line Tools or Xcode: xcode-select points at developer tools
# that contain Git. Without them, /usr/bin/git only opens Apple's dialog.
developer_tools_ready() {
  local folder
  folder=$(xcode-select -p 2>/dev/null) && [[ -x $folder/usr/bin/git ]]
}

# Answers can be read and progress shown: a person at a terminal.
interactive() { [[ -t 3 && -t 1 ]]; }

clt_later() {
  printf 'To install them later, run %sxcode-select --install%s, or download\n' "$S_CMD" "$S_RESET"
  printf '"Command Line Tools for Xcode" from %s\n' "$SSC_CLT_DOWNLOADS"
}

# Like ask, but Ctrl+D or Ctrl+C count as no instead of ending the installer.
clt_ask() {
  printf '%s' "$1"
  answer=''
  read -r answer <&3 || { printf '\n'; return 1; }
  [[ -z ${ssc_interrupted:-} ]] || return 1
  case "$answer" in ''|y|Y|yes|YES) return 0 ;; *) return 1 ;; esac
}

# Recommended, never required: Apple's Command Line Tools (compilers, make,
# Apple's Git). Asked with the other questions on a first interactive
# installation; the answer holds for this run only.
ask_command_line_tools() {
  clt_wanted=''
  developer_tools_ready && return 0
  interactive || return 0
  printf '\n'
  explain 'Recommended if you write code or use AI coding assistants.'
  explain 'Includes compilers, make and Git. SSC also works without them.'
  ask 'Install Apple Command Line Tools (recommended for development)? [Y/n] '
  case "$answer" in ''|y|Y|yes|YES) clt_wanted=yes ;; esac
}

# The last, optional step after SSC is installed. Whatever happens here,
# including S, Ctrl+C, a timeout or an error, SSC stays installed, the
# installer still succeeds, and a running system installation is never stopped.
install_command_line_tools() {
  clt_wanted=tried  # One attempt per run.
  developer_tools_ready && return 0
  ssc_interrupted=''
  trap 'ssc_interrupted=yes' INT
  install_command_line_tools_steps || true
  trap - INT
  rm -f -- "$SSC_CLT_REQUEST" 2>/dev/null || true
  sudo -k
  return 0
}

install_command_line_tools_steps() {
  local log label='' code=0 installing='' failed=''
  section 'Apple Command Line Tools'
  explain 'Optional: SSC works without them and continues either way.'
  log=$(mktemp)
  # Searching needs no administrator permission, only this request file.
  touch "$SSC_CLT_REQUEST" 2>/dev/null || true
  softwareupdate -l >"$log" 2>&1 &
  progress "Searching Apple's servers" $! '' "$SSC_CLT_SEARCH_LIMIT" stop || code=$?
  if (( code == 0 )); then
    label=$(grep -B 1 -E 'Command Line Tools' "$log" | awk -F'*' '/^ *\*/ {print $2}' |
      sed -e 's/^ *Label: //' -e 's/^ *//' | sort -V | tail -n 1) || label=''
  fi
  if [[ -n $label ]]; then
    # The password only now that there is something to install, and only if
    # the one given for Homebrew is not still valid.
    if { sudo -n -v 2>/dev/null ||
         { printf 'Installing %s needs your Mac password.\n' "$label"; sudo -v -p 'Mac password for %u: '; }; } &&
        [[ -z $ssc_interrupted ]]; then
      touch_id_now
      printf 'Installing %s. This usually takes 5-15 minutes.\n' "$label"
      # Once it runs, the system installation is never stopped: S, Ctrl+C or
      # 5 minutes without progress only end SSC's waiting. Its own process
      # group (set -m) keeps the terminal's Ctrl+C away from it; the same
      # terminal keeps sudo's authorization valid.
      set -m
      # shellcheck disable=SC2024 # The log belongs to the user on purpose.
      ( trap '' INT; exec sudo -n softwareupdate -i "$label" ) >>"$log" 2>&1 &
      installing=$!
      got_by_get+=(command-line-tools)
      set +m
      code=0
      progress 'Installing' "$installing" "$log" 0 leave "$SSC_CLT_STALL_LIMIT" || code=$?
    elif [[ -z $ssc_interrupted ]]; then
      failed='No administrator permission, so SSC did not install them itself.'
    fi
  fi

  if developer_tools_ready; then
    sudo -n xcode-select --switch "$(xcode-select -p)" >/dev/null 2>&1 || true
    rm -f -- "$log"
    printf '%sApple Command Line Tools are installed.%s\n' "$S_OK" "$S_RESET"
    return 0
  fi
  if [[ -n $installing ]] && ps -p "$installing" >/dev/null 2>&1; then
    # Stopped waiting (S, Ctrl+C or no progress) while macOS still installs.
    rm -f -- "$log"
    printf '\nSSC stopped waiting. The installation can continue in the background\nand finish on its own.\n'
    printf 'Check later with: xcode-select -p\n'
    clt_background=yes
    return 0
  fi
  if [[ -n $ssc_interrupted ]] || (( code == 130 )); then
    # Skipped on purpose: no further offers.
    rm -f -- "$log"
    printf '\nSkipped the Command Line Tools.\n'
    return 0
  fi
  # A technical failure: say what happened, keep the log, offer Apple's window.
  if [[ -n $failed ]]; then
    printf '%s\n' "$failed"
  elif (( code == 124 )); then
    if (( SSC_CLT_SEARCH_LIMIT % 60 == 0 )); then
      printf "Apple's update service did not respond within %d minutes." $(( SSC_CLT_SEARCH_LIMIT / 60 ))
    else
      printf "Apple's update service did not respond within %d seconds." "$SSC_CLT_SEARCH_LIMIT"
    fi
    printf '\nSSC can continue without the developer tools.\n'
  elif [[ -n $installing ]]; then
    printf 'The automatic installation did not finish.\n'
  else
    printf "Apple's update service does not offer the Command Line Tools\nfor this Mac right now.\n"
  fi
  if [[ -s $log ]] && mkdir -p "$data" 2>/dev/null && mv -f -- "$log" "$data/command-line-tools.log" 2>/dev/null; then
    printf 'Details: %s\n' "$data/command-line-tools.log"
  else
    rm -f -- "$log"
  fi
  if clt_ask $'\nOpen Apple'"'"'s installation window instead? [Y/n] '; then
    printf '\n%smacOS will open a separate installation window.\n' "$S_WARN"
    printf 'It may appear behind your terminal.\n'
    printf "If you don't see it, minimize this window or check your other windows.%s\n" "$S_RESET"
    if xcode-select --install >/dev/null 2>&1; then
      got_by_get+=(command-line-tools)
      # Bring Apple's installer to the front once it has started; harmless if it has not.
      sleep 2
      open -b com.apple.dt.CommandLineTools.installondemand >/dev/null 2>&1 || true
      printf 'SSC continues. Finish the installation in that window.\n'
    else
      printf 'macOS did not open the installation window.\n'
    fi
  fi
  return 0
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
# Whether dpkg lists PACKAGE as installed.
dpkg_installed() {
  [[ $(dpkg-query -W -f='${Status}' "$1" 2>/dev/null) == 'install ok installed' ]]
}

ensure_python() {
  python=$(find_python) && return 0
  if [[ $system == Darwin ]]; then
    [[ -x $SSC_BREW ]] || fail 'Python 3.9+ is required. Install Homebrew from brew.sh, then run the SSC installer again.'
    # Homebrew needs no administrator permission for this, so just do it.
    section 'Python'
    explain 'Installing Python with Homebrew for the SSC installer.'
    local had=''
    "$SSC_BREW" list --formula python3 >/dev/null 2>&1 && had=yes
    "$SSC_BREW" install python3 <&3 || fail 'Homebrew could not install Python. Read the messages above and run the SSC installer again.'
    [[ -n $had ]] || got_by_get+=(python-brew)
  else
    if recommended; then
      explain 'Recommended setup: installing Python 3 with APT for the installer (it uses sudo).'
      answer=y
    else
      ask 'The installer needs Python 3.9 or later. Install it with APT now? It uses sudo. [Y/n] '
    fi
    case "$answer" in
      ''|y|Y|yes|YES)
        local had=''
        dpkg_installed python3 && had=yes
        # Noninteractive for this command only, so a package's setup question
        # (tzdata on a minimal system) takes its default instead of waiting.
        if ! as_root apt-get update <&3 ||
          ! as_root /usr/bin/env DEBIAN_FRONTEND=noninteractive apt-get install -y python3 <&3; then
          fail 'APT could not install Python.'
        fi
        [[ -n $had ]] || ! dpkg_installed python3 || got_by_get+=(python-apt) ;;
      *) fail 'Python 3.9+ is required. Install it with: sudo apt install python3' ;;
    esac
  fi
  python=$(find_python) && return 0
  # Homebrew supports the latest update of each macOS version. Its bottles can
  # need system libraries an older update lacks (seen with Python on 26.1).
  if [[ $system == Darwin && -x ${SSC_BREW%/brew}/python3 ]]; then
    fail "Homebrew's Python does not run on macOS $(sw_vers -productVersion 2>/dev/null). Homebrew supports the latest update of each macOS version. Install the updates in System Settings > General > Software Update, then run SSC again."
  fi
  fail 'Python was installed, but a working Python 3.9+ was not found.'
}

# Prints running, installed or missing.
iterm2_state() {
  if [[ ${TERM_PROGRAM:-} == iTerm.app || ${LC_TERMINAL:-} == iTerm2 ]]; then
    echo running; return
  fi
  local app
  for app in "$SSC_APPLICATIONS/iTerm.app" "$HOME/Applications/iTerm.app" \
      "$SSC_APPLICATIONS/iTerm2.app" "$HOME/Applications/iTerm2.app"; do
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
  section 'Update complete'
  printf 'Updated Sexy Shell Config from %s to %s.\n' "${1:-an earlier version}" "$SSC_VERSION"
  if [[ -n $backup ]]; then
    printf 'Backup: %s\n' "$backup"
    printf 'To go back to that configuration, follow README.txt in that folder.\n'
  else
    printf 'Your configuration files did not change, so no backup was needed.\n'
  fi
  # get.ps1's own summary says how to start, for every environment (#108).
  [[ -z ${SSC_RESULT:-} ]] || return 0
  section 'Next step'
  printf '%sRun this command to load the update:%s\n' "$S_BOLD" "$S_RESET"
  printf '  %sexec zsh -l%s\n' "$S_CMD" "$S_RESET"
  printf 'Or open a new terminal window that starts Zsh.\n'
}

# PowerShell 7 of this system (issue #38), not Windows' pwsh.exe through WSL.
native_pwsh() {
  local found
  found=$(command -v pwsh) || return 1
  [[ $found != /mnt/* ]]
}

# ssc update from an earlier release, or the menu's Install or update over an
# existing installation, which is how get.ps1 runs get.sh in a chosen WSL
# distribution (issues #71, #70): where the system's own
# PowerShell 7 is installed and no choice is recorded, ask once, in a
# terminal, before the download. No is recorded by the update itself. Yes
# leaves the update as it is and sets PowerShell 7 up afterwards in a run of
# its own (expand_powershell), so a problem there cannot undo the update.
offer_powershell() {
  local argument
  for argument in ${passed[@]+"${passed[@]}"}; do
    case $argument in --powershell | --no-powershell) return 0 ;; esac
  done
  [[ ! -e $data/powershell.json ]] && native_pwsh && interactive || return 0
  if recommended; then
    explain 'Recommended setup: PowerShell 7 in Linux is not set up (ssc update --powershell adds it).'
    options+=(--no-powershell)
    return 0
  fi
  printf '\n'
  explain 'New in this release: PowerShell 7 is installed, and SSC can set it up too:'
  explain 'the same prompt, shortcuts and system overview. Zsh stays your shell.'
  ask 'Set up PowerShell 7 as well? [y/N] '
  case "$answer" in
    y|Y|yes|YES) powershell_next=yes; options+=(--powershell-next) ;;
    *) options+=(--no-powershell) ;;
  esac
}

# After a successful update: PowerShell 7 with the installer copy the update
# kept, as ssc update --powershell does. Its own backup and rollback; on
# failure the update stays done and this says how to try again.
expand_powershell() {
  [[ $powershell_next == yes ]] || return 0
  section 'PowerShell 7'
  # The same choice about packages as the update: with --skip-deps, this
  # run installs none either.
  local argument
  local -a same=()
  for argument in ${passed[@]+"${passed[@]}"}; do
    [[ $argument != --skip-deps ]] || same=(--skip-deps)
  done
  if [[ -r $data/installer/install.py ]] &&
    "$python" -B -E -s "$data/installer/install.py" update --yes --powershell ${same[@]+"${same[@]}"} <&3; then
    return 0
  fi
  printf '%sPowerShell 7 was not set up.%s Your SSC update is complete and stays as it is.\n' "$S_WARN" "$S_RESET"
  printf 'To try again: %sssc update --powershell%s\n' "$S_CMD" "$S_RESET"
}

# get.ps1's Recommended setup (#115): its routine questions take their
# default here too, each said in one line. Consent and safety questions
# still ask. Custom, or get.sh run on its own, asks everything.
recommended() { [[ ${SSC_SETUP_MODE:-} == recommended ]]; }
# The account's own terminal editor (VISUAL, EDITOR or Git's core.editor),
# unless it is Nano: printed, or false when there is none.
editor_preference() {
  local value=${VISUAL:-${EDITOR:-}}
  [[ -n $value ]] || value=$(git config --global --get core.editor 2>/dev/null) || value=''
  case ${value%% *} in '' | nano | */nano) return 1 ;; esac
  printf '%s\n' "$value"
}

ask() {  # ask PROMPT -> sets $answer; Ctrl+D cancels.
  printf '%s' "$1"
  read -r answer <&3 || { printf '\nCanceled.\n'; result canceled; exit 0; }
}

# For the Windows installer (get.ps1): one word saying how this run ended
# (install, update, restore, current or canceled), written to the file
# SSC_RESULT names. Without SSC_RESULT, nothing is written.
result() {
  [[ -z ${SSC_RESULT:-} ]] || printf '%s\n' "$1" >"$SSC_RESULT" 2>/dev/null || true
}

main() {
  [[ $SSC_VERSION != @*@ && $SSC_SHA256 != @*@ ]] ||
    fail 'Use the get.sh attached to a release. From a checkout, run ./install.sh instead.'
  # With curl URL | bash, stdin is the script itself. Read answers from the
  # terminal instead, without replacing the stdin bash reads the script from.
  if [[ ! -t 0 ]] && { : </dev/tty; } 2>/dev/null; then exec 3</dev/tty; fi
  local system data action options=() installed='' python='' clt_wanted='' clt_background='' powershell_next=''
  got_by_get=()  # What this run installed before the installer starts: homebrew, python-brew, ...
  # Touch ID for sudo (issue #34): --touch-id or --no-touch-id decide; get.sh
  # passes the other arguments on to install.py.
  local touch_id_choice='' argument preferred
  local -a passed=()
  touch_id=''  # yes: wanted and not yet on; tried: turned on or tried in this run.
  for argument in "$@"; do
    case $argument in
      --touch-id) touch_id_choice=yes ;;
      --no-touch-id) touch_id_choice=no ;;
      --update) [[ ${#passed[@]} -gt 0 ]] && passed+=("$argument") ;;  # get.sh's own first argument.
      *) passed+=("$argument") ;;
    esac
  done
  system=$(uname -s)
  case "$system/$(uname -m)" in
    Darwin/*) ensure_native_mac "$@" ;;
    Linux/x86_64 | Linux/aarch64) ;;
    *) fail 'SSC supports Macs with Apple silicon and 64-bit Ubuntu or Debian (x86-64 or ARM64), including WSL.' ;;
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
      result current
      exit 0
    fi
    if newer_version "$installed" "$SSC_VERSION"; then
      # A pre-release for testing, newer than this installer: never step back.
      printf 'Sexy Shell Config %s is installed, newer than %s. Nothing was changed.\n' "$installed" "$SSC_VERSION"
      result current
      exit 0
    fi
    banner
    printf 'Updating Sexy Shell Config from %s to %s.\n' "${installed:-an earlier version}" "$SSC_VERSION"
    action=update
    options=(update --yes)
    offer_powershell
  else
    banner
    if recommended; then
      # get.ps1 was asked to set this environment up: no second menu.
      explain 'Recommended setup: installing or updating SSC.'
      answer=1
    else
      printf '  1) Install or update (default)\n'
      printf '  2) Restore your original shell configuration\n'
      printf '  X) Cancel\n\n'
      ask 'Your choice [1/2/X, Enter for 1] (Ctrl+C to cancel): '
    fi
    case "$answer" in
      ''|1) action=install ;;
      2) action=restore ;;
      *) printf 'Canceled.\n'; result canceled; exit 0 ;;
    esac
    # An older release's installer does not know a newer one's files.
    [[ $action != install ]] || ! newer_version "$installed" "$SSC_VERSION" ||
      fail "SSC $installed is installed, newer than this installer ($SSC_VERSION). To go back to $SSC_VERSION, type ssc-restore first, then run this installer again."
  fi

  local elsewhere
  if [[ $action != restore ]] && elsewhere=$(startup_folder); then
    fail "Zsh reads its startup files from $elsewhere, not from your home folder. SSC sets up ~/.zshrc and ~/.zprofile only, so it would not load there. Nothing was changed."
  fi

  if [[ $action == install ]]; then
    section 'Your setup'
    explain 'SSC backs up your existing shell configuration to ~/SSC Backups'
    explain 'before replacing it.'
    if [[ $system == Darwin ]]; then
      explain 'It installs its tools through Homebrew (and Homebrew itself if it is'
      explain 'missing) and the MesloLGS NF fonts for your account.'
    fi
    printf '\n'
    if recommended && [[ -f $data/state.json ]]; then
      # Recommended keeps the editor preference (#115): an earlier answer
      # stays (install.py reads it), and an editor of the account's own
      # wins over Nano. Not asked, so not explained (#108).
      explain 'Recommended setup: your earlier editor choice stays.'
      answer=keep
    elif recommended && preferred=$(editor_preference); then
      explain "Recommended setup: your editor ($preferred) stays; Nano is not forced."
      answer=n
    elif recommended; then
      explain 'Recommended setup: Nano is your default terminal editor.'
      answer=y
    else
      explain 'Nano is a terminal text editor so simple even your grandma can quit it.'
      explain 'Yes uses Nano in your shell, Git and sudoedit.'
      explain 'No keeps your current editor preferences.'
      explain "If you're unsure, press Enter."
      ask 'Use Nano as your default terminal editor? [Y/n] (X or Ctrl+C to cancel) '
    fi
    case "$answer" in
      ''|y|Y|yes|YES) options+=(--force-nano) ;;
      n|N|no|NO) options+=(--no-force-nano) ;;
      keep) ;;
      x|X) printf 'Canceled.\n'; result canceled; exit 0 ;;
      *) fail 'Choose Y or N and try again.' ;;
    esac
    options=(install --yes ${options[@]+"${options[@]}"})
    # A first installation asks in install.py; an existing one is asked here.
    [[ ! -f $data/state.json ]] || offer_powershell
    if [[ $system == Darwin ]]; then
      # Changing Apple Terminal profiles needs Terminal's Automation consent,
      # so do it only when the installer actually runs in Apple Terminal.
      if [[ ${TERM_PROGRAM:-} == Apple_Terminal ]]; then options+=(--macos-terminal); else options+=(--fonts); fi
      case "$(iterm2_state)" in
        missing)
          printf '\n'
          explain 'iTerm2 is an optional terminal app for macOS.'
          explain 'SSC also works with the built-in Terminal.'
          ask 'Install iTerm2 through Homebrew? [y/N] '
          case "$answer" in y|Y|yes|YES) options+=(--with-iterm2 --iterm2-profile) ;; esac ;;
        installed)
          options+=(--iterm2-profile)
          printf '\n'
          explain 'iTerm2 is installed. For the best experience, run SSC in iTerm2'
          explain 'after the installation.' ;;
        running)
          options+=(--iterm2-profile) ;;
      esac
      # Asked now with the other questions, installed after SSC (see the end).
      [[ -n $installed ]] || ask_command_line_tools
    fi
    # PowerShell 7: offered once where pwsh is installed. install.py records
    # the answer; ssc update --powershell or --no-powershell changes it.
    local chosen=''
    for argument in ${passed[@]+"${passed[@]}"}; do
      case $argument in --powershell | --no-powershell) chosen=yes ;; esac
    done
    if [[ -z $chosen && ! -e $data/powershell.json ]] && native_pwsh && recommended; then
      explain 'Recommended setup: PowerShell 7 in Linux is not set up (ssc update --powershell adds it).'
      options+=(--no-powershell)
    elif [[ -z $chosen && ! -e $data/powershell.json ]] && native_pwsh; then
      printf '\n'
      explain 'PowerShell 7 is installed. SSC can set it up too: the same prompt,'
      explain 'shortcuts and system overview. Zsh stays your shell.'
      ask 'Set up PowerShell 7 as well? [y/N] '
      case "$answer" in y|Y|yes|YES) options+=(--powershell) ;; *) options+=(--no-powershell) ;; esac
    fi
  elif [[ $action == restore ]]; then
    ask $'\nRestore your original shell configuration? [y/N] '
    case "$answer" in y|Y|yes|YES) ;; *) printf 'Canceled.\n'; result canceled; exit 0 ;; esac
    options=(restore --yes)
    if [[ $system == Darwin ]]; then options+=(--macos-terminal); fi
  fi

  # The verified release comes first (curl, shasum and tar only; nothing from
  # it runs yet), so its touch_id.sh can run in the sudo steps below.
  local archive
  mkdir -p "$data"
  chmod 700 "$data"
  ssc_temp=$(mktemp -d "$data/download.XXXXXX")
  trap '[[ -z $ssc_temp ]] || rm -rf -- "$ssc_temp"' EXIT
  archive="$ssc_temp/ssc-$SSC_VERSION.tar.gz"
  section 'Sexy Shell Config'
  printf 'Downloading SSC %s...\n' "$SSC_VERSION"
  curl --fail --silent --show-error --location --proto '=https' --proto-redir '=https' --output "$archive" \
    "https://github.com/$SSC_REPOSITORY/releases/download/$SSC_VERSION/ssc-$SSC_VERSION.tar.gz"
  [[ $(sha256 "$archive") == "$SSC_SHA256" ]] ||
    fail 'Download verification failed (SHA-256 mismatch). SSC stopped before running anything from the downloaded archive.'
  tar -xzf "$archive" -C "$ssc_temp"
  [[ -f $ssc_temp/ssc-$SSC_VERSION/install.py ]] || fail 'The downloaded archive is incomplete.'
  [[ $system != Darwin || $action == restore ]] || decide_touch_id "$touch_id_choice"

  # Homebrew comes first on macOS: without Apple's Command Line Tools the
  # system Python is only an install dialog, and Homebrew provides a native one.
  if [[ $system == Darwin && $action != restore ]]; then ensure_homebrew; fi
  # Homebrew was already there: the optional step still comes before SSC, and
  # asks for a password only if Apple offers a package.
  if [[ $clt_wanted == yes ]]; then install_command_line_tools; fi
  ensure_python


  # install.py keeps this verified copy next to its state, so a later restore
  # works offline: under its lock it becomes $data/installer, the previous copy
  # comes back if the run fails, and the version file names it on success.

  local status=0 started
  started=$(date +%Y-%m-%d_%H-%M-%S)
  local got
  if [[ $action != restore ]]; then
    for got in ${got_by_get[@]+"${got_by_get[@]}"}; do options+=("--installed-by-get=$got"); done
  fi
  # No sudo step ran in this run: install.py asks for the password once, at its end.
  [[ $touch_id != yes ]] || options+=(--touch-id)
  "$python" -B -E -s "$ssc_temp/ssc-$SSC_VERSION/install.py" "${options[@]}" --keep-installer="$SSC_VERSION" \
    ${passed[@]+"${passed[@]}"} <&3 || status=$?
  (( status == 0 )) || return "$status"
  result "$action"
  if [[ $action == update ]]; then
    update_summary "$installed" "$started"
  fi
  [[ $action == restore ]] || expand_powershell
  if [[ $action == install ]]; then
    # install.py ends with the next step (exec zsh -l) and the first commands to
    # try; what only get.sh knows follows as reminders.
    if [[ $system == Darwin && ${TERM_PROGRAM:-} != Apple_Terminal && $(iterm2_state) != running ]]; then
      printf '\nSelect MesloLGS NF in your terminal profile to see the icons.\n'
    fi
    if [[ $system == Darwin && -z $clt_background ]] && ! developer_tools_ready; then
      printf '\n%sApple Command Line Tools are not installed.%s\nThey are recommended for development.\n' \
        "$S_WARN" "$S_RESET"
      clt_later
    fi
  fi
  return "$status"
}

# Run unless the tests load the functions with source.
if [[ ${BASH_SOURCE[0]:-$0} == "$0" ]]; then
  main "$@"
  exit 0
fi
