#!/bin/sh
# Sexy Shell Config: the first run of a new WSL distribution (issue #93).
#
# get.ps1 runs this as root, through wsl.exe --user root --exec, in an
# official Ubuntu or Debian distribution whose own first-run setup (the
# distribution's OOBE, where you create your Linux account) has not run yet.
# A command started this way does not start that setup: WSL runs it only for
# a session without a command. The distribution's setup itself is never
# changed, replaced or skipped. See research/wsl-first-run/README.md.
#
#   prepare TOKEN   Check that this is Ubuntu or Debian, install curl and the
#                   CA certificates if missing (SSC's installer needs them),
#                   note the accounts that exist now, and add this run's
#                   handoff to /etc/profile.d (below).
#   finish TOKEN    Remove this run's handoff. Safe at any time, also twice.
#   adopt UID       After the distribution's setup: UID is the account that
#                   setup just created (it did not exist at prepare), so it
#                   is the one account whose login shell SSC may change.
#   login-shell UID Make Zsh the login shell of that account, once SSC is
#                   installed in it. Only the adopted account, only the shell
#                   it was created with, and only once: the shell it had is
#                   kept, for restore-login-shell. Leftover handoffs of
#                   interrupted runs are removed.
#   restore-login-shell UID
#                   Give that account back the login shell it had, unless it
#                   is no longer the Zsh SSC set (then it is yours).
#
# What SSC knows across runs is in one root-owned file (STATE below), so an
# interrupted first run finishes correctly when SSC runs again: the account
# stays adopted until its login shell is decided. Accounts that existed
# before SSC prepared the distribution are never adopted.
#
# The handoff ends only the shell that the distribution's setup opens after
# you created your account in the session get.ps1 started (SSC_FIRST_RUN,
# passed by get.ps1 through WSLENV, has the TOKEN of this run): get.ps1 then
# goes on by itself and installs SSC as that account. In any other session,
# or once get.ps1 has removed it, it does nothing. Each run has a file of its
# own, so two runs at once never remove each other's.
#
# Exit codes: 0 done, 1 failed, 2 wrong use, 3 not Ubuntu or Debian (the
# system's ID is printed as id=ID), 4 login shell kept (printed as
# kept=SHELL), 5 not the account SSC's first run created (left as it is),
# 6 nothing to do (decided in an earlier run, or nothing to restore).
# Results for get.ps1 are printed as key=value lines.
#
# POSIX sh: Ubuntu and Debian run it with dash. get.ps1 passes it on
# standard input (sh -s), so nothing here reads standard input.

set -u

root=${SSC_FIRST_RUN_ROOT:-}  # Tests use a fake root folder.
if [ -n "${SSC_TEST_SANDBOX:-}" ] && [ -z "$root" ]; then  # tests/sandbox.py
  echo 'SSC_TEST_SANDBOX is set without SSC_FIRST_RUN_ROOT: tests never use the real /etc.' >&2
  exit 2
fi
profile_d=$root/etc/profile.d
marker='# Sexy Shell Config first-run handoff (get.ps1, issue #93)'
state=$root/var/lib/sexy-shell-config/wsl-first-run
state_marker='# Sexy Shell Config: first run of this WSL distribution (get.ps1, issue #93)'

fail() {
  echo "SSC: $*" >&2
  exit 1
}

# The distribution's ID from os-release, in REPLY.
system_id() {
  REPLY=unknown
  for file in "$root/etc/os-release" "$root/usr/lib/os-release"; do
    [ -r "$file" ] || continue
    # shellcheck disable=SC1090  # os-release is the system's own file, read in a subshell.
    REPLY=$(. "$file" 2>/dev/null && printf '%s' "${ID:-unknown}")
    return 0
  done
}

valid_token() {
  case $1 in
    '' | *[!A-Za-z0-9]*) echo 'SSC: the first-run token is not valid.' >&2; exit 2 ;;
  esac
}

# The state file: the marker line, then key=value lines.
state_check() {
  [ -f "$state" ] || return 1
  IFS= read -r first <"$state" || first=
  [ "$first" = "$state_marker" ] || fail "$state is not SSC's; left as it is."
}
# The value of KEY in REPLY; returns 1 when there is none.
state_get() {
  REPLY=$(awk -v key="$1=" 'index($0, key) == 1 { print substr($0, length(key) + 1); found = 1; exit } END { exit !found }' "$state") || return 1
}
# Sets KEY=VALUE (given as one KEY=VALUE word), replacing an earlier value:
# written next to the file and renamed, so a stop never leaves half a file.
state_write() {
  key=${1%%=*}
  {
    printf '%s\n' "$state_marker"
    [ -f "$state" ] && awk -v key="$key=" 'NR > 1 && index($0, key) != 1' "$state"
    printf '%s\n' "$1"
  } >"$state.ssc-new" || { rm -f "$state.ssc-new"; fail "could not write $state."; }
  if ! chmod 0644 "$state.ssc-new" || ! mv -f "$state.ssc-new" "$state"; then
    rm -f "$state.ssc-new"
    fail "could not write $state."
  fi
}

# The IDs of the people's accounts (1000 to 59999, as adduser gives them).
human_uids() {
  passwd_entries | awk -F: '$3 >= 1000 && $3 < 60000 { printf "%s%s", sep, $3; sep = " " }'
}
passwd_entries() {
  if [ -n "$root" ]; then cat "$root/etc/passwd"; else getent passwd; fi
}
# The passwd entry of UID in ENTRY.
passwd_entry() {
  if [ -n "$root" ]; then
    entry=$(awk -F: -v uid="$1" '$3 == uid { print; exit }' "$root/etc/passwd")
  else
    entry=$(getent passwd "$1")
  fi
  [ -n "$entry" ] || fail "there is no account with ID $1."
}
valid_uid() {
  case $1 in
    '' | *[!0-9]*) echo 'SSC: not a user ID.' >&2; exit 2 ;;
  esac
  [ "$1" -ne 0 ] || fail 'root is never adopted and its login shell is not changed.'
}

prepare() {
  token=$1
  valid_token "$token"
  system_id
  case $REPLY in
    ubuntu | debian) ;;
    *) echo "id=$REPLY"; exit 3 ;;
  esac
  # curl and CA certificates: what get.sh needs to download itself. Only
  # when missing (Debian's image has no curl); everything else SSC needs,
  # get.sh installs later as your account, with sudo, and records as SSC's.
  if ! command -v curl >/dev/null 2>&1 || [ ! -s "$root/etc/ssl/certs/ca-certificates.crt" ]; then
    [ -z "$root" ] || fail 'tests do not install packages.'
    echo 'Installing curl and CA certificates with apt...'
    DEBIAN_FRONTEND=noninteractive apt-get update -q </dev/null || fail 'apt-get update failed (no network?).'
    DEBIAN_FRONTEND=noninteractive apt-get install -q -y --no-install-recommends curl ca-certificates </dev/null ||
      fail 'curl could not be installed.'
  fi
  # The accounts there are now: none of them is ever adopted. Kept from the
  # first prepare when a first run is tried again.
  if [ ! -f "$state" ]; then
    mkdir -p "${state%/*}" || fail "could not create ${state%/*}."
    state_write "accounts=$(human_uids)"
  else
    state_check
  fi
  handoff=$profile_d/00-ssc-first-run-$token.sh
  # A file of that name that is not SSC's is never replaced.
  if [ -e "$handoff" ]; then
    IFS= read -r first <"$handoff" || first=
    [ "$first" = "$marker" ] || fail "$handoff is not SSC's; left as it is."
  fi
  # Written next to its place and then renamed, so a stop never leaves half a file.
  temp="$handoff.ssc-new"
  {
    printf '%s\n' "$marker"
    printf '%s\n' '# Ends only the shell that follows the first-run account setup in the session'
    printf '%s\n' '# that SSC started; SSC removes this file right after. Not used otherwise.'
    # shellcheck disable=SC2016  # Written as is: the handoff expands it, not this script.
    printf 'if [ "${SSC_FIRST_RUN:-}" = %s ] && [ "$(id -u)" != 0 ]; then\n' "$token"
    printf '%s\n' "  echo 'Your Linux account is ready. The Sexy Shell Config setup continues in Windows.'"
    printf '%s\n' '  exit 0'
    printf '%s\n' 'fi'
  } >"$temp" || { rm -f "$temp"; fail "could not write $handoff."; }
  if ! chmod 0644 "$temp" || ! mv -f "$temp" "$handoff"; then
    rm -f "$temp"
    fail "could not write $handoff."
  fi
}

# Removes this run's handoff, but only SSC's file.
finish() {
  valid_token "$1"
  handoff=$profile_d/00-ssc-first-run-$1.sh
  [ -f "$handoff" ] || return 0
  IFS= read -r first <"$handoff" || first=
  [ "$first" = "$marker" ] || fail "$handoff is not SSC's; left as it is."
  rm -f "$handoff" || fail "could not remove $handoff."
}

adopt() {
  uid=$1
  valid_uid "$uid"
  state_check || { echo 'SSC: SSC did not prepare this distribution.' >&2; exit 5; }
  passwd_entry "$uid"
  if state_get account; then
    [ "$REPLY" = "$uid" ] && return 0
    echo "SSC: account $REPLY is already the one SSC set up." >&2
    exit 5
  fi
  state_get accounts || REPLY=
  for existing in $REPLY; do
    [ "$existing" != "$uid" ] || { echo "SSC: account $uid existed before SSC prepared this distribution." >&2; exit 5; }
  done
  state_write "account=$uid"
}

# Removes the handoffs of earlier runs that were interrupted. Only once the
# account exists, when no first-run setup can still need one.
sweep() {
  for file in "$profile_d"/00-ssc-first-run-*.sh; do
    [ -f "$file" ] || continue
    IFS= read -r first <"$file" || first=
    [ "$first" = "$marker" ] && rm -f "$file"
  done
  return 0
}

zsh_path() {
  zsh=
  for candidate in /usr/bin/zsh /bin/zsh; do
    if [ -x "$root$candidate" ] && grep -qx "$candidate" "$root/etc/shells"; then
      zsh=$candidate
      return 0
    fi
  done
  return 1
}

set_shell() {
  if [ -n "$root" ]; then
    echo "would run: usermod --shell $1 $2"
    return 0
  fi
  usermod --shell "$1" "$2" || fail "could not change the login shell of $2."
}

login_shell() {
  uid=$1
  valid_uid "$uid"
  state_check || { echo 'SSC: SSC did not prepare this distribution.' >&2; exit 5; }
  state_get account && [ "$REPLY" = "$uid" ] ||
    { echo "SSC: account $uid was not created in SSC's first run; its login shell stays." >&2; exit 5; }
  sweep
  passwd_entry "$uid"
  name=${entry%%:*}
  current=${entry##*:}
  # Decided once: a later run never changes it again (after a restore, or
  # after you chose another shell yourself). Only a change that a stop
  # interrupted (still the shell it had) is made again.
  if state_get login-shell; then
    decision=$REPLY
    case $decision in
      "changed $current "*) set_shell "${decision##* }" "$name"; echo "changed=$current"; return 0 ;;
    esac
    echo "done=${decision%% *}"
    exit 6
  fi
  home=$(printf '%s\n' "$entry" | cut -d: -f6)
  # SSC must be installed in that account (get.sh's state file).
  [ -f "$root$home/.local/share/ssc/state.json" ] || fail "SSC is not installed for $name."
  zsh_path || fail 'Zsh is not installed or not listed in /etc/shells.'
  case $current in
    "$zsh" | /bin/zsh | /usr/bin/zsh) state_write "login-shell=unchanged"; echo 'done=unchanged'; return 0 ;;
    # What adduser gives a new account on Ubuntu and Debian.
    /bin/bash | /usr/bin/bash | /bin/sh | /usr/bin/sh | '') ;;
    *) state_write "login-shell=kept $current"; echo "kept=$current"; exit 4 ;;
  esac
  # Kept before the change, so a stop in between still knows what to restore.
  state_write "login-shell=changed ${current:-/bin/sh} $zsh"
  set_shell "$zsh" "$name"
  echo "changed=${current:-/bin/sh}"
}

restore_login_shell() {
  uid=$1
  valid_uid "$uid"
  if ! state_check || ! state_get account || [ "$REPLY" != "$uid" ] || ! state_get login-shell; then
    echo 'none=1'
    exit 6
  fi
  set -f
  # shellcheck disable=SC2086  # Split on purpose: changed ORIGINAL ZSH, or another decision.
  set -- $REPLY
  set +f
  if [ "${1:-}" != changed ] || [ $# -ne 3 ]; then
    echo 'none=1'
    exit 6
  fi
  original=$2 zsh=$3
  passwd_entry "$uid"
  name=${entry%%:*}
  current=${entry##*:}
  if [ "$current" != "$zsh" ]; then
    # Changed since: it is yours now.
    state_write "login-shell=yours $current"
    echo "kept=$current"
    exit 4
  fi
  [ -x "$root$original" ] || fail "$original, the login shell $name had, is not there any more."
  set_shell "$original" "$name"
  state_write "login-shell=restored $original"
  echo "restored=$original"
}

main() {
  exec </dev/null
  [ -n "$root" ] || [ "$(id -u)" -eq 0 ] || fail 'run this as root (get.ps1 does).'
  command=${1:-}
  [ $# -gt 0 ] && shift
  case $command in
    prepare) [ $# -eq 1 ] || exit 2; prepare "$1" ;;
    finish) [ $# -eq 1 ] || exit 2; finish "$1" ;;
    adopt) [ $# -eq 1 ] || exit 2; adopt "$1" ;;
    login-shell) [ $# -eq 1 ] || exit 2; login_shell "$1" ;;
    restore-login-shell) [ $# -eq 1 ] || exit 2; restore_login_shell "$1" ;;
    *) echo 'Usage: first-run.sh prepare TOKEN | finish TOKEN | adopt UID | login-shell UID | restore-login-shell UID' >&2; exit 2 ;;
  esac
}

main "$@"
