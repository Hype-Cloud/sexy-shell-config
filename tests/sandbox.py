"""What the tests may change: files in their own temporary homes, nothing else.

Every test module imports this first (test_install checks that). It sets
SSC_TEST_SANDBOX, which every child process inherits, unlike an argument such
as --skip-deps that a script can drop on its way to install.py (on
2026-12-06 one such run installed a real Homebrew formula on a developer's Mac):

- install.py stops before it changes anything when a run would install
  packages (no --skip-deps) or change terminal settings, which live outside
  any test home;
- touch_id.sh stops unless SSC_PAM_DIR names a fake folder.

Tests that fake those steps entirely turn it off for that call only, with
mock.patch.dict(os.environ, SSC_TEST_SANDBOX="").

As a second line, the test run fails at exit if Homebrew's or dpkg's records
of installed packages changed while it ran. Installing or upgrading packages
yourself during a run shows up here too: run the tests again.
"""
import atexit
import os
from pathlib import Path
import sys

os.environ["SSC_TEST_SANDBOX"] = "1"
ENV = {"SSC_TEST_SANDBOX": "1"}  # For tests that build a child's environment from scratch.

HOMEBREW = (Path("/opt/homebrew/Cellar"), Path("/opt/homebrew/Caskroom"))
DPKG = Path("/var/lib/dpkg/status")


def packages():
    """Installed Homebrew formulae and casks with their versions, and dpkg's status file."""
    state = {}
    for folder in HOMEBREW:
        try:
            state[str(folder)] = {name: sorted(os.listdir(folder / name)) for name in os.listdir(folder)}
        except OSError:
            state[str(folder)] = None
    try:
        state[str(DPKG)] = DPKG.stat().st_mtime_ns
    except OSError:
        state[str(DPKG)] = None
    return state


BEFORE = packages()
PID = os.getpid()


@atexit.register
def check():
    if os.getpid() != PID:  # A forked child that returned instead of exec'ing.
        return
    after = packages()
    changed = [path for path in BEFORE if BEFORE[path] != after[path]]
    if changed:
        sys.stdout.flush()
        print("\nSSC tests: installed packages changed during this run (" + ", ".join(changed) + "). "
              "A test reached a real package manager; check what was installed before you remove anything.",
              file=sys.stderr)
        sys.stderr.flush()
        os._exit(1)
