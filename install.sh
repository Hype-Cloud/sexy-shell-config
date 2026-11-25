#!/usr/bin/env bash
set -euo pipefail
if ! command -v python3 >/dev/null; then
  echo 'Python 3.9+ is required to run the installer.' >&2
  exit 1
fi
root="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
exec python3 -B "$root/install.py" "$@"
