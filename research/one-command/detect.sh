#!/bin/sh
# Issue #7 proof of concept: what the one-command entry point would detect on
# macOS, Linux and WSL. It only prints; it downloads, installs and changes
# nothing. POSIX sh, so the same file runs in Bash 3.2, Bash 5, Zsh and dash.
# shellcheck disable=SC1091 # /etc/os-release exists only on the system being checked.
repository=Hype-Cloud/sexy-shell-config
base="https://github.com/$repository/releases/latest/download"

shell=unknown
if [ -n "${ZSH_VERSION:-}" ]; then shell="zsh $ZSH_VERSION"
elif [ -n "${BASH_VERSION:-}" ]; then shell="bash $BASH_VERSION"
else shell="sh ($(ps -p $$ -o comm= 2>/dev/null || echo unknown))"
fi

system=$(uname -s)
machine=$(uname -m)
native=$machine
installer="$base/get.sh"
support=supported
case $system in
  Darwin)
    os="macOS $(sw_vers -productVersion 2>/dev/null)"
    # A shell under Rosetta reports x86_64; the hardware still says arm64.
    if [ "$(sysctl -n hw.optional.arm64 2>/dev/null)" = 1 ]; then native=arm64; fi
    if [ "$native" != arm64 ]; then support='unsupported: Intel Mac'; fi
    if [ "$(sysctl -n sysctl.proc_translated 2>/dev/null)" = 1 ]; then
      os="$os (this shell runs under Rosetta; get.sh restarts natively)"
    fi
    ;;
  Linux)
    os=Linux
    if [ -r /etc/os-release ]; then os=$(. /etc/os-release && echo "${PRETTY_NAME:-$ID}"); fi
    if grep -qi microsoft /proc/sys/kernel/osrelease 2>/dev/null; then
      if [ -n "${WSL_INTEROP:-}" ] || [ -d /run/WSL ]; then os="$os on WSL2"; else os="$os on WSL1"; fi
    fi
    id=$(. /etc/os-release 2>/dev/null && echo "${ID:-}")
    case $id in ubuntu|debian) ;; *) support="unsupported: Linux distribution '${id:-unknown}'" ;; esac
    case $os in *WSL1) support='unsupported: WSL1 (convert with wsl --set-version NAME 2)' ;; esac
    [ "$native" = x86_64 ] || support="unsupported: $native Linux"
    ;;
  *)
    os=$system
    support='unsupported operating system'
    ;;
esac

printf 'Shell:         %s\n' "$shell"
printf 'System:        %s\n' "$os"
printf 'Architecture:  %s (native %s)\n' "$machine" "$native"
printf 'Installer:     %s\n' "$installer"
printf 'Support:       %s\n' "$support"
printf 'Nothing was installed or changed.\n'
