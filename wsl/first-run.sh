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
#                   and add the handoff to /etc/profile.d (below).
#   finish          Remove the handoff. Safe to run at any time, also twice.
#   login-shell UID Make Zsh the login shell of the account with UID, which
#                   the distribution's setup just created and in which SSC is
#                   installed now. Any other login shell than the one the
#                   account was created with is left as it is.
#
# The handoff ends only the shell that the distribution's setup opens after
# you created your account in the session get.ps1 started (SSC_FIRST_RUN,
# passed by get.ps1 through WSLENV, has the TOKEN of this run): get.ps1 then
# goes on by itself and installs SSC as that account. In any other session,
# or once get.ps1 has removed it, it does nothing.
#
# Exit codes: 0 done, 1 failed, 2 wrong use, 3 not Ubuntu or Debian (the
# system's ID is printed as id=ID), 4 login shell kept (printed as kept=SHELL).
#
# POSIX sh: Ubuntu and Debian run it with dash. get.ps1 passes it on
# standard input (sh -s), so nothing here reads standard input.

set -u

root=${SSC_FIRST_RUN_ROOT:-}  # Tests use a fake root folder.
if [ -n "${SSC_TEST_SANDBOX:-}" ] && [ -z "$root" ]; then  # tests/sandbox.py
  echo 'SSC_TEST_SANDBOX is set without SSC_FIRST_RUN_ROOT: tests never use the real /etc.' >&2
  exit 2
fi
handoff=$root/etc/profile.d/00-ssc-first-run.sh
marker='# Sexy Shell Config first-run handoff (get.ps1, issue #93)'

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

prepare() {
  token=$1
  case $token in
    '' | *[!A-Za-z0-9]*) echo 'SSC: the first-run token is not valid.' >&2; exit 2 ;;
  esac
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

# Removes the handoff, but only SSC's file.
finish() {
  [ -f "$handoff" ] || return 0
  IFS= read -r first <"$handoff" || first=
  [ "$first" = "$marker" ] || fail "$handoff is not SSC's; left as it is."
  rm -f "$handoff" || fail "could not remove $handoff."
}

login_shell() {
  uid=$1
  case $uid in
    '' | *[!0-9]*) echo 'SSC: not a user ID.' >&2; exit 2 ;;
  esac
  [ "$uid" -ne 0 ] || fail 'the login shell of root is not changed.'
  if [ -n "$root" ]; then
    entry=$(awk -F: -v uid="$uid" '$3 == uid { print; exit }' "$root/etc/passwd")
  else
    entry=$(getent passwd "$uid")
  fi
  [ -n "$entry" ] || fail "there is no account with ID $uid."
  name=${entry%%:*}
  current=${entry##*:}
  home=$(printf '%s\n' "$entry" | cut -d: -f6)
  # SSC must be installed in that account (get.sh's state file).
  [ -f "$root$home/.local/share/ssc/state.json" ] || fail "SSC is not installed for $name."
  zsh=
  for candidate in /usr/bin/zsh /bin/zsh; do
    if [ -x "$root$candidate" ] && grep -qx "$candidate" "$root/etc/shells"; then
      zsh=$candidate
      break
    fi
  done
  [ -n "$zsh" ] || fail 'Zsh is not installed or not listed in /etc/shells.'
  case $current in
    "$zsh" | /bin/zsh | /usr/bin/zsh) return 0 ;;
    # What adduser gives a new account on Ubuntu and Debian.
    /bin/bash | /usr/bin/bash | /bin/sh | /usr/bin/sh | '') ;;
    *) echo "kept=$current"; exit 4 ;;
  esac
  if [ -n "$root" ]; then
    echo "would run: usermod --shell $zsh $name"
    return 0
  fi
  usermod --shell "$zsh" "$name" || fail "could not change the login shell of $name."
}

main() {
  exec </dev/null
  [ -n "$root" ] || [ "$(id -u)" -eq 0 ] || fail 'run this as root (get.ps1 does).'
  command=${1:-}
  [ $# -gt 0 ] && shift
  case $command in
    prepare) [ $# -eq 1 ] || exit 2; prepare "$1" ;;
    finish) [ $# -eq 0 ] || exit 2; finish ;;
    login-shell) [ $# -eq 1 ] || exit 2; login_shell "$1" ;;
    *) echo 'Usage: first-run.sh prepare TOKEN | finish | login-shell UID' >&2; exit 2 ;;
  esac
}

main "$@"
