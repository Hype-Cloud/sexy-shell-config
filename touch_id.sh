#!/bin/sh
# Touch ID for sudo on macOS, opt-in (issue #34). SSC's only code that reads
# or changes PAM; ssc touch-id, get.sh and install.py all run this file.
#
#   sh touch_id.sh status|on|off   what ssc touch-id runs
#   sh touch_id.sh state           one word: off, on-ssc, on-system, unsupported or skip
#   sh touch_id.sh available       exit 0 when this Mac can use Touch ID now
#
# macOS 14 Sonoma and later include /etc/pam.d/sudo_local from /etc/pam.d/sudo
# and keep it across system updates; Apple's sudo_local.template has the
# Touch ID line commented out. SSC only ever adds that same line, marked as
# its own, and only ever removes its own marked line. /etc/pam.d/sudo, other
# PAM files and other lines are never changed. The line is "sufficient": when
# Touch ID is unavailable or fails, sudo asks for the password as before.
# Writing needs sudo; with a valid sudo authorization it asks for nothing.
set -u

pam=${SSC_PAM_DIR:-/etc/pam.d}  # Tests use a fake folder.
backups=${SSC_BACKUPS:-$HOME/SSC Backups}
local_file=$pam/sudo_local
MARK='# Added by Sexy Shell Config: Touch ID for sudo (ssc touch-id off removes it)'
LINE='auth       sufficient     pam_tid.so'
HEADER='# sudo_local: local config file which survives system update and is included for sudo'

# An active (not commented) Touch ID line, and the include of sudo_local.
has_tid() { grep -Eq '^[[:space:]]*auth[[:space:]]+[^[:space:]]+[[:space:]]+([^[:space:]]*/)?pam_tid\.so([[:space:]]|$)' "$1" 2>/dev/null; }
includes_local() { grep -Eq '^[[:space:]]*auth[[:space:]]+include[[:space:]]+sudo_local[[:space:]]*(#.*)?$' "$1" 2>/dev/null; }
# SSC's marker directly followed by SSC's line.
has_block() { awk -v m="$MARK" -v l="$LINE" 'prev == m && $0 == l { found = 1 } { prev = $0 } END { exit !found }' "$1"; }

state() {
  [ "$(uname -s)" = Darwin ] || { echo unsupported; return; }
  [ -r "$pam/sudo" ] || { echo skip; return; }
  if has_tid "$pam/sudo"; then echo on-system; return; fi
  includes_local "$pam/sudo" || { echo unsupported; return; }
  if [ ! -e "$local_file" ] && [ ! -L "$local_file" ]; then echo off; return; fi
  if [ -L "$local_file" ] || [ ! -f "$local_file" ] || [ ! -r "$local_file" ]; then echo skip; return; fi
  if has_block "$local_file"; then echo on-ssc; return; fi
  if has_tid "$local_file"; then echo on-system; return; fi
  echo off
}

explain() {
  case $1 in
    off) echo 'Touch ID for sudo is off.' ;;
    on-ssc) echo 'Touch ID for sudo is on (turned on by SSC).' ;;
    on-system) echo 'Touch ID for sudo is already on (not by SSC). SSC leaves it as it is.' ;;
    unsupported)
      if [ "$(uname -s)" = Darwin ]; then
        echo "$pam/sudo does not include sudo_local (macOS 14 Sonoma or later does), so SSC changes nothing."
      else
        echo 'Touch ID for sudo is a macOS feature.'
      fi ;;
    *) echo "SSC cannot safely read or change $local_file (not a plain, readable file), so it changes nothing." ;;
  esac
}

# Apple's LocalAuthentication, through the JavaScript built into macOS: true
# only when Touch ID (on the Mac or a paired Magic Keyboard) can be used now,
# with an enrolled finger. It shows no dialog and needs no password. Anything
# else (an error, Face ID, no osascript) counts as unavailable.
available() {
  [ "$(uname -s)" = Darwin ] || return 1
  [ "$(osascript -l JavaScript -e 'ObjC.import("LocalAuthentication");
    var c = $.LAContext.alloc.init;
    (c.canEvaluatePolicyError(1, null) && c.biometryType == 1) ? "yes" : "no"' 2>/dev/null)" = yes ]
}

# write FILE: puts FILE's content into sudo_local as root and reads it back.
# Owner, group and mode stay those of the file it replaces (root, wheel and
# read-only, like Apple's PAM files, for a new one). install -S writes a
# temporary file and renames it, so sudo never reads a partly written file.
write() {
  owner=root group=wheel mode=444
  if [ -e "$local_file" ]; then
    owner=$(stat -f %u "$local_file") group=$(stat -f %g "$local_file") mode=$(stat -f %Lp "$local_file")
  fi
  sudo -p 'Mac password for %u: ' install -S -o "$owner" -g "$group" -m "$mode" "$1" "$local_file" &&
    cmp -s "$1" "$local_file"
}

turn_on() {
  current=$(state)
  case $current in
    on-ssc|on-system) explain "$current"; return 0 ;;
    off) ;;
    *) explain "$current" >&2; return 1 ;;
  esac
  temp=$(mktemp "${TMPDIR:-/tmp}/ssc-sudo_local.XXXXXX") || return 1
  saved=''
  if [ -e "$local_file" ]; then
    saved="$backups/$(date +%Y-%m-%d_%H-%M-%S)_touch-id"
    if ! { mkdir -p "$saved" && cp -p "$local_file" "$saved/sudo_local"; }; then rm -f -- "$temp"; return 1; fi
    cat "$local_file" >"$temp"
    [ -z "$(tail -c 1 "$temp")" ] || echo >>"$temp"  # A last line without a newline gets one.
    printf '%s\n%s\n' "$MARK" "$LINE" >>"$temp"
  else
    printf '%s\n%s\n%s\n' "$HEADER" "$MARK" "$LINE" >"$temp"
  fi
  echo 'Touch ID for sudo is a system setting for every account on this Mac.'
  echo "SSC adds Apple's Touch ID line to $local_file. Your password keeps working."
  if write "$temp"; then
    rm -f -- "$temp"
    echo 'Touch ID for sudo is on. Over SSH, with the lid closed or in tmux, sudo asks for your password.'
    [ -z "$saved" ] || echo "The previous sudo_local is saved in $saved."
    return 0
  fi
  rm -f -- "$temp"
  echo "SSC could not turn on Touch ID for sudo. Your password works as before." >&2
  return 1
}

turn_off() {
  current=$(state)
  case $current in
    on-ssc) ;;
    on-system) echo 'Touch ID for sudo is on, but SSC did not turn it on, so it leaves it on.'; return 0 ;;
    off) explain off; return 0 ;;
    *) explain "$current" >&2; return 1 ;;
  esac
  temp=$(mktemp "${TMPDIR:-/tmp}/ssc-sudo_local.XXXXXX") || return 1
  awk -v m="$MARK" -v l="$LINE" '
    held { held = 0; if ($0 == l) next; print m }
    $0 == m { held = 1; next }
    { print }
    END { if (held) print m }' "$local_file" >"$temp"
  # Only what SSC wrote is left: remove the file SSC created.
  if ! grep -q -v -x -e "$HEADER" -e '' "$temp"; then
    sudo -p 'Mac password for %u: ' rm -f -- "$local_file" && [ ! -e "$local_file" ]
  else
    write "$temp"
  fi
  status=$?
  rm -f -- "$temp"
  if [ "$status" -eq 0 ]; then echo 'Touch ID for sudo is off. sudo asks for your password again.'; return 0; fi
  echo "SSC could not turn off Touch ID for sudo. $local_file is as it was." >&2
  return 1
}

case ${1:-status} in
  state) state ;;
  status) current=$(state); explain "$current"; case $current in off|on-ssc|on-system) exit 0 ;; *) exit 1 ;; esac ;;
  available) available ;;
  on) turn_on ;;
  off) turn_off ;;
  *) echo 'Usage: ssc touch-id [status|on|off]' >&2; exit 2 ;;
esac
