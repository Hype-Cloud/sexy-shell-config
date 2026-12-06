# SSC proof of concept for issue #7: the Bash half of the universal command.
# It only prints what it detects and which installer it would use.
# It installs, downloads and changes nothing. Works in Bash 3.2.

shell=$(ps -o comm= -p "$PPID" 2>/dev/null) || shell=
shell=${shell##*/}
shell=${shell#-}
system=$(uname -s)
arch=$(uname -m)
url="https://github.com/Hype-Cloud/sexy-shell-config/releases/latest/download/get.sh"
problem=

case $system in
  Darwin)
    # Under Rosetta, uname reports x86_64 on an Apple Silicon Mac.
    if [ "$(sysctl -n sysctl.proc_translated 2>/dev/null)" = 1 ]; then arch=arm64; fi
    os="macOS $(sw_vers -productVersion 2>/dev/null)"
    [ "$arch" = arm64 ] || problem="SSC supports Macs with Apple Silicon only"
    ;;
  Linux)
    id=
    # shellcheck source=/dev/null
    [ -r /etc/os-release ] && id=$(. /etc/os-release && echo "$ID")
    os="Linux ($id)"
    grep -qi microsoft /proc/sys/kernel/osrelease 2>/dev/null && os="$os in WSL"
    case $id in ubuntu|debian) ;; *) problem="SSC supports Ubuntu and Debian only" ;; esac
    # x86-64 and ARM64, as in the v1.2.0 drafts (#44).
    case $arch in x86_64|aarch64) ;; *) problem="SSC supports x86-64 and ARM64 Linux only" ;; esac
    ;;
  *)
    os=$system
    problem="SSC does not support $system"
    ;;
esac

echo "SSC universal command PoC (nothing is installed)"
echo "  shell:        ${shell:-unknown}"
echo "  system:       $os"
echo "  architecture: $arch"
if [ -n "$problem" ]; then
  echo "  installer:    none: $problem" >&2
  exit 1
fi
echo "  installer:    $url"
