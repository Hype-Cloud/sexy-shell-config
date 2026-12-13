#!/bin/sh
# ssc default-shell [pwsh|zsh|restore [--original]] [--login] (issue #88)
#
# Which shell new terminal tabs start in. Zsh and PowerShell 7 both run this
# file, so the two shells share one record. Without --login only the terminal's
# own setting changes, and only where SSC can manage it reliably (Apple Terminal
# for now); elsewhere it names the setting to change. --login changes the
# account's login shell with chsh, only for a shell listed in /etc/shells.
#
# SSC saves the setting from before its first change and writes it back on
# restore, but only while the setting is still the one SSC wrote: a later
# change of your own stays. In Windows Terminal (from WSL), restore sets back
# SSC's most recent change and restore --original the one from before SSC
# (#94); Apple Terminal keeps only the one from before SSC, so both are equal. Installing or updating SSC never runs this.
#
# Under SSC_TEST_SANDBOX (tests) it uses only the fakes in SSC_DEFAULTS and
# SSC_CHSH and the login shell in SSC_TEST_LOGIN_SHELL.

set -u

usage='Usage: ssc default-shell [show|pwsh|zsh [distribution]|DISTRIBUTION|restore [--original]] [--login]'
data=${XDG_DATA_HOME:-$HOME/.local/share}/ssc
record=$data/default-shell
domain=com.apple.Terminal

defaults_cmd=${SSC_DEFAULTS:-/usr/bin/defaults}
chsh_cmd=${SSC_CHSH:-chsh}

fail() { echo "ssc default-shell: $*" >&2; exit 1; }

# The value saved under KEY in the record, in REPLY; false when there is none.
saved() {
  REPLY=
  [ -r "$record" ] || return 1
  line=$(grep -m 1 "^$1=" "$record") || return 1
  REPLY=${line#*=}
}

# Rewrites the record with KEY set to VALUE, or without KEY when VALUE is -.
remember() {
  mkdir -p "$data" || fail "could not create $data."
  temp=$record.tmp.$$
  if ! { [ ! -r "$record" ] || grep -v "^$1=" "$record"; [ "$2" = - ] || printf '%s=%s\n' "$1" "$2"; } >"$temp" ||
    ! mv -f "$temp" "$record"; then
    rm -f "$temp"
    fail "could not save $record."
  fi
  [ -s "$record" ] || rm -f "$record"
}

login_shell() {
  if [ -n "${SSC_TEST_SANDBOX:-}" ]; then
    REPLY=${SSC_TEST_LOGIN_SHELL:-/bin/zsh}
  elif [ "$(uname -s)" = Darwin ]; then
    REPLY=$(dscl . -read "/Users/$(id -un)" UserShell 2>/dev/null | sed -n 's/^UserShell: //p')
  else
    REPLY=$(getent passwd "$(id -un)" 2>/dev/null | cut -d: -f7)
  fi
  [ -n "$REPLY" ] || REPLY=${SHELL:-unknown}
}

# Apple Terminal's "Shells open with" setting: the command, empty for the
# default login shell; false when the key is not there at all.
terminal_value() {
  REPLY=$("$defaults_cmd" read "$domain" Shell 2>/dev/null)
}

describe() {
  case ${1##*/} in
    pwsh) REPLY="PowerShell 7 ($1)" ;;
    zsh|-zsh) REPLY="Zsh ($1)" ;;
    *) REPLY=$1 ;;
  esac
}

# The terminal this runs in: apple, iterm2 or another, by TERM_PROGRAM.
terminal_kind() {
  if [ "$(uname -s)" != Darwin ] && [ -z "${SSC_TEST_SANDBOX:-}" ]; then REPLY=other; return; fi
  case ${TERM_PROGRAM:-} in
    Apple_Terminal) REPLY=apple ;;
    iTerm.app) REPLY=iterm2 ;;
    *) REPLY=other ;;
  esac
}

# What to do instead where SSC does not manage the terminal.
terminal_limit() {
  case $1 in
    iterm2) echo "SSC does not change iTerm2's settings. In iTerm2: Settings > Profiles > General > Command:"
            echo "  choose Command and enter: $2 -l    (or Login Shell to go back)" ;;
    *) echo "SSC can set the shell for new tabs only in Apple Terminal on macOS for now."
       echo "Set it in your terminal's own settings (its profile's command), or use --login to change"
       echo "your account's login shell, which most terminals start." ;;
  esac
}

# The shell's path, checked: it exists and starts.
resolve() {
  case $1 in
    pwsh)
      REPLY=$(command -v pwsh 2>/dev/null) || fail 'PowerShell 7 (pwsh) is not installed.'
      "$REPLY" -NoLogo -NoProfile -NonInteractive -Command exit >/dev/null 2>&1 ||
        fail "$REPLY does not start."
      ;;
    zsh)
      login_shell
      case ${REPLY##*/} in
        zsh) ;;
        *) REPLY=$(command -v zsh 2>/dev/null) || fail 'Zsh is not installed.' ;;
      esac
      "$REPLY" -fc exit >/dev/null 2>&1 || fail "$REPLY does not start."
      ;;
  esac
}

show() {
  login_shell; login=$REPLY
  terminal_kind; kind=$REPLY
  if [ "$kind" = apple ]; then
    if terminal_value && [ -n "$REPLY" ]; then
      value=$REPLY; note=
      saved terminal-written && [ "$REPLY" = "$value" ] && note=', set by SSC'
      describe "$value"
      echo "Apple Terminal: new tabs open $REPLY$note."
    else
      describe "$login"
      echo "Apple Terminal: new tabs open your login shell, $REPLY."
    fi
  elif [ "$kind" = iterm2 ]; then
    echo 'iTerm2: SSC does not manage its settings (Settings > Profiles > General > Command).'
  else
    echo 'This terminal: SSC does not manage its settings; most terminals start your login shell.'
  fi
  note=
  saved login-written && [ "$REPLY" = "$login" ] && note=', set by SSC'
  describe "$login"
  echo "Your account's login shell: $REPLY$note."
}

set_terminal() {
  terminal_kind; kind=$REPLY
  if [ "$kind" != apple ]; then
    terminal_limit "$kind" "$1"
    return 1
  fi
  login_shell; login=$REPLY
  if terminal_value; then current=$REPLY; present=1; else current=; present=0; fi
  describe "$1"; name=$REPLY
  if [ "$current" = "$1" ] || { [ -z "$current" ] && [ "$login" = "$1" ]; }; then
    echo "Apple Terminal already opens $name in new tabs. Nothing was changed."
    return 0
  fi
  # The setting from before SSC's first change; a later change of SSC's own
  # keeps it, so restore goes back to what you had.
  if ! saved terminal-written || [ "$REPLY" != "$current" ] || ! saved terminal-original; then
    if [ "$present" = 1 ]; then remember terminal-original "set:$current"; else remember terminal-original unset; fi
  fi
  saved terminal-original
  if [ "$login" = "$1" ] && [ "$REPLY" = unset ]; then
    "$defaults_cmd" delete "$domain" Shell 2>/dev/null || fail "could not change Apple Terminal's setting."
    remember terminal-written -
    remember terminal-original -
  else
    "$defaults_cmd" write "$domain" Shell -string "$1" || fail "could not change Apple Terminal's setting."
    remember terminal-written "$1"
  fi
  echo "New Apple Terminal tabs and windows now open $name. Your open tabs stay as they are."
  echo "To go back: ssc default-shell restore"
}

set_login() {
  login_shell; current=$REPLY
  describe "$1"; name=$REPLY
  if [ "$current" = "$1" ]; then
    echo "Your login shell is already $name. Nothing was changed."
    return 0
  fi
  if ! grep -qxF "$1" "${SSC_SHELLS:-/etc/shells}" 2>/dev/null; then
    echo "$1 is not listed in /etc/shells, so it cannot be your login shell. SSC does not edit"
    echo "/etc/shells. Use the terminal setting instead (without --login)."
    return 1
  fi
  if ! saved login-written || [ "$REPLY" != "$current" ]; then remember login-original "$current"; fi
  echo "Changing your account's login shell to $1. chsh may ask for your password."
  "$chsh_cmd" -s "$1" || fail 'chsh did not change the login shell. Nothing else was changed.'
  remember login-written "$1"
  echo "Your login shell is now $name. To go back: ssc default-shell restore --login"
}

restore_terminal() {
  if ! saved terminal-written; then
    echo 'SSC has not changed the shell for new Apple Terminal tabs. Nothing was changed.'
    return 0
  fi
  written=$REPLY
  saved terminal-original; original=$REPLY
  if ! terminal_value || [ "$REPLY" != "$written" ]; then
    echo "Apple Terminal's shell setting was changed after SSC set it, so SSC left it as it is."
  elif [ "$original" = unset ]; then
    "$defaults_cmd" delete "$domain" Shell 2>/dev/null || fail "could not change Apple Terminal's setting."
    echo 'New Apple Terminal tabs open your login shell again.'
  else
    "$defaults_cmd" write "$domain" Shell -string "${original#set:}" || fail "could not change Apple Terminal's setting."
    if [ -n "${original#set:}" ]; then describe "${original#set:}"; else REPLY='your login shell'; fi
    echo "New Apple Terminal tabs open $REPLY again."
  fi
  remember terminal-written -
  remember terminal-original -
}

restore_login() {
  if ! saved login-written; then
    echo 'SSC has not changed your login shell. Nothing was changed.'
    return 0
  fi
  written=$REPLY
  saved login-original; original=$REPLY
  login_shell
  if [ "$REPLY" != "$written" ]; then
    echo 'Your login shell was changed after SSC set it, so SSC left it as it is.'
  else
    echo "Changing your login shell back to $original. chsh may ask for your password."
    "$chsh_cmd" -s "$original" || fail 'chsh did not change the login shell back. The record stays for another try.'
    echo "Your login shell is $original again."
  fi
  remember login-written -
  remember login-original -
}

# Explicit WSL invocation only: use the current Windows account's existing
# verified recovery installer. Do not source a profile, download a bootstrap,
# require Linux pwsh or introduce another Terminal settings writer.
windows_terminal() {
  command -v powershell.exe >/dev/null 2>&1 || fail 'Windows interop is unavailable. In native SSC PowerShell run: ssc default-shell [pwsh|zsh [distribution]|restore]. No Windows settings changed.'
  # Both interpolated values have already passed the closed parser below.
  windows_code=$(cat <<'POWERSHELL'
$ErrorActionPreference = 'Stop'
try {
    $folder = Join-Path ([Environment]::GetFolderPath('LocalApplicationData')) 'Sexy Shell Config'
    # No Windows record: SSC added nothing in Windows to remove.
    if ($choice -ceq 'restore-profile' -and -not (Test-Path -LiteralPath (Join-Path $folder 'windows.json'))) { exit 0 }
    $record = ConvertFrom-Json -InputObject ([IO.File]::ReadAllText((Join-Path $folder 'windows.json')))
    # The version marker exists with SSC's PowerShell 7 part; a WSL-only
    # setup has none, and then its current promoted copy is the installed one.
    $marker = Join-Path $folder 'version'
    $version = if (Test-Path -LiteralPath $marker) { [IO.File]::ReadAllText($marker).Trim() } elseif ($record.PSObject.Properties['installer'] -and $record.installer) { [string]$record.installer.version } else { '' }
    if ($version -notmatch '^v[0-9]+\.[0-9]+\.[0-9]+(?:-(?:beta|rc)\.[1-9][0-9]*)?$') { throw 'Invalid Windows SSC version.' }
    $copy = $null
    foreach ($key in 'installer', 'installerPrevious', 'installerPending') {
        if ($record.PSObject.Properties[$key] -and $record.$key -and $record.$key.version -ceq $version) { $copy = $record.$key; break }
    }
    if (-not $copy -or $copy.file -notmatch '^get-v[0-9A-Za-z.-]+\.ps1$' -or $copy.sha256 -notmatch '^[0-9a-f]{64}$') { throw 'No matching verified Windows recovery installer.' }
    $bytes = [IO.File]::ReadAllBytes((Join-Path (Join-Path $folder 'installer') $copy.file))
    $hash = [Security.Cryptography.SHA256]::Create()
    try { $actual = ([BitConverter]::ToString($hash.ComputeHash($bytes))).Replace('-', '').ToLowerInvariant() } finally { $hash.Dispose() }
    if ($actual -cne $copy.sha256) { throw 'Windows recovery installer checksum mismatch; nothing was run.' }
    # restore-profile: after ssc restore in this distribution, its Windows
    # Terminal profile, through the same scoped -Restore (#107).
    if ($choice -ceq 'restore-profile') { $options = @{ Restore = $true; Distribution = $distribution } }
    else {
        $options = @{ DefaultShell = $choice }
        if ($distribution) { $options.Distribution = $distribution }
    }
    $global:LASTEXITCODE = 0
    & ([scriptblock]::Create([Text.Encoding]::UTF8.GetString($bytes))) @options
    exit $LASTEXITCODE
} catch { Write-Error -ErrorRecord $_ -ErrorAction Continue; exit 1 }
POWERSHELL
)
  windows_code="\$choice = '$choice'; \$distribution = '$distribution';""$windows_code"
  powershell.exe -NoLogo -NoProfile -Command "$windows_code"
  code=$?
  if [ "$code" -ne 0 ] && [ "$choice" = restore-profile ]; then
    echo "SSC's Windows Terminal profile for $distribution may still be there. To remove it, run in native SSC PowerShell: ssc restore, or close Windows Terminal and run ssc default-shell restore-profile here again." >&2
  elif [ "$code" -ne 0 ]; then
    echo 'Windows default selection did not complete. In native SSC PowerShell run: ssc default-shell [pwsh|zsh [distribution]|restore]. Repair the installed local recovery copy if needed; no automatic download was attempted.' >&2
  fi
  return "$code"
}

login=0
original=0
distribution=
choice=
for argument in "$@"; do
  case $argument in
    --login) login=1 ;;
    --original) original=1 ;;
    show|pwsh|zsh|restore) [ -z "$choice" ] || { echo "$usage" >&2; exit 2; }; choice=$argument ;;
    -h|--help|help) echo "$usage"; exit 0 ;;
    # Internal, run by the installer after a restore in WSL (#107).
    restore-profile) [ -z "$choice" ] || { echo "$usage" >&2; exit 2; }; choice=$argument ;;
    *)
      if { [ "$choice" = zsh ] || [ -z "$choice" ]; } && [ -z "$distribution" ]; then
        case $argument in ''|-*|*[!A-Za-z0-9._-]*) echo "$usage" >&2; exit 2 ;; esac
        # ssc default-shell Debian is ssc default-shell zsh Debian (#94):
        # only in WSL, where the distribution goes to Windows Terminal.
        choice=zsh
        distribution=$argument
      else echo "$usage" >&2; exit 2; fi ;;
  esac
done

if [ -n "${SSC_TEST_SANDBOX:-}" ] && { [ -z "${SSC_DEFAULTS:-}" ] || [ -z "${SSC_CHSH:-}" ]; }; then
  echo 'SSC tests never change real terminal or account settings: set SSC_DEFAULTS and SSC_CHSH to fakes.' >&2
  exit 3
fi

if [ "$original" = 1 ]; then
  if [ "$choice" != restore ] || [ "$login" != 0 ]; then echo "$usage" >&2; exit 2; fi
  # get.ps1 -DefaultShell original: back to the default from before SSC.
  [ -z "${WSL_DISTRO_NAME:-}" ] || choice=original
fi
if [ "$choice" = restore-profile ]; then
  if [ "$login" != 0 ] || [ -n "$distribution" ] || [ -z "${WSL_DISTRO_NAME:-}" ]; then echo "$usage" >&2; exit 2; fi
  case $WSL_DISTRO_NAME in ''|*[!A-Za-z0-9._-]*) echo "ssc default-shell: $WSL_DISTRO_NAME is not a name SSC can pass on." >&2; exit 2 ;; esac
  distribution=$WSL_DISTRO_NAME
  windows_terminal
  exit $?
fi
if [ "$login" = 0 ] && [ -n "${WSL_DISTRO_NAME:-}" ]; then
  [ -n "$choice" ] || choice=show
  windows_terminal
  exit $?
fi
[ -z "$distribution" ] || { echo "$usage" >&2; exit 2; }

case $choice in
  ''|show) [ "$login" = 0 ] || { echo "$usage" >&2; exit 2; }; show ;;
  restore)
    if [ "$login" = 1 ]; then restore_login; else
      restore_terminal
      if saved login-written; then echo 'SSC also changed your login shell. To restore it: ssc default-shell restore --login'; fi
    fi ;;
  *)
    resolve "$choice"
    if [ "$login" = 1 ]; then set_login "$REPLY"; else set_terminal "$REPLY"; fi ;;
esac
