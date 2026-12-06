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
if [ -n "${SSC_TEST_SANDBOX:-}" ] && [ -z "${SSC_PAM_DIR:-}" ]; then  # tests/sandbox.py
  echo 'SSC_TEST_SANDBOX is set without SSC_PAM_DIR: tests never use the real /etc/pam.d.' >&2
  exit 1
fi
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

# Every change follows the same steps, and stops with nothing changed when one
# of them fails, before sudo runs:
#   1. copy the current sudo_local to a new folder in ~/SSC Backups and
#      compare the copy byte for byte (step skipped when there is no file);
#   2. stage the complete new file in a temporary folder, checking each read
#      and write (an empty result is only accepted from a successful step);
#   3. as root, write it only if sudo_local is still what step 1 read
#      (as_root), so an edit made meanwhile, during the password prompt for
#      example, is never overwritten;
#   4. read it back, and on any failure say what sudo_local holds now.

# new_backup: a new folder for this change's copy, in $saved.
new_backup() {
  base="$backups/$(date +%Y-%m-%d_%H-%M-%S)_touch-id" saved=$base n=1
  mkdir -p -- "$backups" || return 1
  while ! mkdir -- "$saved" 2>/dev/null; do
    [ -d "$saved" ] || return 1
    n=$((n + 1)) saved="$base-$n"
  done
}

# as_root EXPECTED COMMAND...: runs COMMAND as root only while sudo_local has
# the same bytes as the file EXPECTED or, with EXPECTED empty, does not exist.
# Exit 3: it changed, and COMMAND did not run.
as_root() {
  reference=$1
  shift
  sudo -p 'Mac password for %u: ' /bin/sh -c \
    'if [ -n "$1" ]; then cmp -s "$1" "$2"; else [ ! -e "$2" ] && [ ! -L "$2" ]; fi || exit 3; shift 2; exec "$@"' \
    ssc-touch-id "$reference" "$local_file" "$@"
}

# put NEW EXPECTED: replaces sudo_local with NEW, keeping its owner, group and
# mode (root, wheel and read-only, like Apple's PAM files, for a new one), and
# reads it back. install -S renames a complete temporary file into place, so
# sudo never reads a partly written file. NEW empty: removes sudo_local.
put() {
  if [ -z "$1" ]; then
    as_root "$2" rm -f -- "$local_file" && [ ! -e "$local_file" ] && [ ! -L "$local_file" ]
    return
  fi
  owner=root group=wheel mode=444
  if [ -n "$2" ]; then
    owner=$(stat -f %u "$local_file") && group=$(stat -f %g "$local_file") && mode=$(stat -f %Lp "$local_file") || return 1
  fi
  as_root "$2" install -S -o "$owner" -g "$group" -m "$mode" "$1" "$local_file" && cmp -s "$1" "$local_file"
}

# finish VERB STATUS: says what happened when put returned STATUS.
finish() {
  [ "$2" -eq 0 ] && return 0
  if [ "$2" -eq 3 ]; then
    echo "$local_file changed while SSC was working, so SSC did not write it. Check it, then run ssc touch-id $1 again." >&2
  elif { [ -n "$expected" ] && cmp -s "$expected" "$local_file"; } ||
    { [ -z "$expected" ] && [ ! -e "$local_file" ] && [ ! -L "$local_file" ]; }; then
    echo "SSC could not turn $1 Touch ID for sudo. $local_file is as it was; $(as_before "$1")." >&2
  else
    echo "SSC changed $local_file but could not confirm the result. Now: $(explain "$(state)")" >&2
    if [ -n "$expected" ]; then
      echo "The file as it was before is saved in $expected." >&2
    else
      echo "Before, there was no $local_file." >&2
    fi
  fi
  return 1
}

as_before() { if [ "$1" = on ]; then echo 'your password works as before'; else echo 'Touch ID for sudo stays on'; fi; }

# refuse VERB REASON: a step before sudo failed.
refuse() {
  echo "SSC could not turn $1 Touch ID for sudo: $2. Nothing was changed; $(as_before "$1")." >&2
  rm -rf -- "$work"
  return 1
}

# prepare VERB: a temporary folder ($work) and, when sudo_local exists, steps 1
# and 2's copy ($expected, empty for no file).
prepare() {
  work=$(mktemp -d "${TMPDIR:-/tmp}/ssc-touch-id.XXXXXX") ||
    { echo "SSC could not turn $1 Touch ID for sudo: it could not create a temporary folder. Nothing was changed." >&2; return 1; }
  expected=''
  [ -e "$local_file" ] || return 0
  if new_backup && cp -p -- "$local_file" "$saved/sudo_local" && cmp -s "$local_file" "$saved/sudo_local"; then
    expected=$saved/sudo_local
    return 0
  fi
  refuse "$1" "it could not save a copy of $local_file in $backups"
}

turn_on() {
  current=$(state)
  case $current in
    on-ssc|on-system) explain "$current"; return 0 ;;
    off) ;;
    *) explain "$current" >&2; return 1 ;;
  esac
  prepare on || return 1
  new=$work/sudo_local
  if [ -n "$expected" ]; then
    # A last line without a newline gets one before SSC's lines.
    if ! { cat -- "$expected" >"$new" && last=$(tail -c 1 "$new") &&
      { [ -z "$last" ] || printf '\n' >>"$new"; } && printf '%s\n%s\n' "$MARK" "$LINE" >>"$new"; }; then
      refuse on "it could not prepare the new file in $work"
      return 1
    fi
  elif ! printf '%s\n%s\n%s\n' "$HEADER" "$MARK" "$LINE" >"$new"; then
    refuse on "it could not prepare the new file in $work"
    return 1
  fi
  echo 'Touch ID for sudo is a system setting for every account on this Mac.'
  echo "SSC adds Apple's Touch ID line to $local_file. Your password keeps working."
  put "$new" "$expected"
  status=$?
  rm -rf -- "$work"
  finish on "$status" || return 1
  echo 'Touch ID for sudo is on. Over SSH, with the lid closed or in tmux, sudo asks for your password.'
  [ -z "$expected" ] || echo "The previous sudo_local is saved in $saved."
}

turn_off() {
  current=$(state)
  case $current in
    on-ssc) ;;
    on-system) echo 'Touch ID for sudo is on, but SSC did not turn it on, so it leaves it on.'; return 0 ;;
    off) explain off; return 0 ;;
    *) explain "$current" >&2; return 1 ;;
  esac
  prepare off || return 1
  printf '%s\n%s\n%s\n' "$HEADER" "$MARK" "$LINE" >"$work/created" || { refuse off "it could not write to $work"; return 1; }
  if cmp -s "$work/created" "$expected"; then
    new=''  # Exactly the file SSC creates: remove it.
  else
    # Every line but SSC's marked pair, from the checked copy. Only a
    # successful awk counts, so an empty result really means nothing else.
    new=$work/sudo_local
    if ! awk -v m="$MARK" -v l="$LINE" '
      held { held = 0; if ($0 == l) next; print m }
      $0 == m { held = 1; next }
      { print }
      END { if (held) print m }' "$expected" >"$new" || has_block "$new"; then
      refuse off "it could not prepare the new file in $work"
      return 1
    fi
  fi
  put "$new" "$expected"
  status=$?
  rm -rf -- "$work"
  finish off "$status" || return 1
  echo 'Touch ID for sudo is off. sudo asks for your password again.'
  echo "The previous sudo_local is saved in $saved."
}

case ${1:-status} in
  state) state ;;
  status) current=$(state); explain "$current"; case $current in off|on-ssc|on-system) exit 0 ;; *) exit 1 ;; esac ;;
  available) available ;;
  on) turn_on ;;
  off) turn_off ;;
  *) echo 'Usage: ssc touch-id [status|on|off]' >&2; exit 2 ;;
esac
