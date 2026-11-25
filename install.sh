#!/usr/bin/env bash
set -euo pipefail
# On Apple silicon, a terminal under Rosetta would install Intel builds. Start again natively.
if [[ $(uname -s) == Darwin && $(sysctl -n sysctl.proc_translated 2>/dev/null) == 1 && -z ${SSC_ARM64_RELAUNCH:-} ]]; then
  export SSC_ARM64_RELAUNCH=1
  exec arch -arm64 /bin/bash "${BASH_SOURCE[0]}" "$@"
fi
python=python3
if [[ -x /opt/homebrew/bin/python3 ]]; then python=/opt/homebrew/bin/python3; fi  # Native build first.
if ! command -v "$python" >/dev/null; then
  echo 'Python 3.9+ is required to run the installer.' >&2
  exit 1
fi
root="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
exec "$python" -B "$root/install.py" "$@"
