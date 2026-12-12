"""How long until an installed SSC shell runs the first command typed into it
(#72): the first usable prompt, through a pseudo-terminal, greeting included.

Run after `./install.sh install` with the same HOME, as tests/startup_check.py.
It measures, for Zsh and (where installed with --powershell) PowerShell 7:

- cold: the first start after the shells' caches are emptied (Zsh's
  completion dump and Powerlevel10k's instant-prompt cache; PowerShell's
  module analysis cache), the way a new installation starts;
- warm: later starts, with the system overview and the tip as installed;
- quiet: warm with `status off` and `tips off`, to show the greeting's share;
- notice: warm with an update notice to show (#94), from a saved answer, so
  no request is made;
- reload: Zsh's `reload`, from typing it to the next command running.

From the moment the shell starts, a command is typed every 25 ms until one
runs; its output is `__SSC_42_READY`, which only a running command prints
(the terminal's echo shows `$((6*7))`). Lines typed earlier, while the
greeting runs, may be read by it or queued: the first command to run is what
counts. The terminal answers cursor-position queries, as a real one does.
Each case prints the median, the slowest sample and every sample in ms. It
changes only the test HOME's caches and SSC settings, and puts the settings
back; a timed-out sample fails the measurement rather than biasing the median.

    python3 tests/measure_startup.py [--runs N]
"""
import argparse
import faulthandler
import fcntl
import math
import os
from pathlib import Path
import pty
import signal
import select
import shutil
import statistics
import struct
import subprocess
import sys
import termios
import time

sys.path.insert(0, str(Path(__file__).resolve().parent))
import sandbox  # noqa: E402,F401  What tests may change: see tests/sandbox.py.

READY = b"__SSC_42_READY"
TYPED = {"zsh": b"echo __SSC_$((6*7))_READY\r", "pwsh": b"echo \"__SSC_$(6*7)_READY\"\r"}
TIMEOUT = 30.0


def data_folder():
    return Path(os.environ.get("XDG_DATA_HOME") or Path.home() / ".local/share") / "ssc"


def cache_folder():
    return Path(os.environ.get("XDG_CACHE_HOME") or Path.home() / ".cache")


def start(shell, argv):
    pid, fd = pty.fork()
    if pid == 0:
        os.chdir(Path.home())
        os.execv(shutil.which(shell) or shell, argv)
    fcntl.ioctl(fd, termios.TIOCSWINSZ, struct.pack("HHHH", 40, 120, 0, 0))
    # Non-blocking: the typed command is repeated until the shell reads it.
    # A blocking write waits once the terminal's input queue is full (small
    # on macOS), while the shell waits for its output to be read: neither
    # goes on (#72).
    fcntl.fcntl(fd, fcntl.F_SETFL, fcntl.fcntl(fd, fcntl.F_GETFL) | os.O_NONBLOCK)
    return pid, fd


def type_text(fd, text):
    """Type TEXT unless the terminal's input queue is full; False then."""
    try:
        os.write(fd, text)
        return True
    except (BlockingIOError, InterruptedError):
        return False


def wait_ready(fd, shell, began, then=None, marker=READY):
    """Milliseconds from BEGAN until the typed command ran; None on timeout.
    With THEN, that text is typed first and timing starts after it."""
    output = bytearray()
    if then:
        while not type_text(fd, then):
            if time.perf_counter() - began >= TIMEOUT:
                return None
            # Read meanwhile, so the shell is never stuck on its output.
            if select.select([fd], [], [], 0.005)[0]:
                try:
                    output.extend(os.read(fd, 65536))
                except (BlockingIOError, InterruptedError):
                    pass
                except OSError:
                    return None
    last_typed = 0.0
    while time.perf_counter() - began < TIMEOUT:
        now = time.perf_counter()
        if now - last_typed >= 0.025:
            type_text(fd, TYPED[shell].replace(READY.rsplit(b"_", 1)[1], marker.rsplit(b"_", 1)[1]))
            last_typed = now
        ready, _, _ = select.select([fd], [], [], 0.005)
        if not ready:
            continue
        try:
            chunk = os.read(fd, 65536)
        except (BlockingIOError, InterruptedError):
            continue
        except OSError:
            return None
        if not chunk:
            return None
        output.extend(chunk)
        if b"\x1b[6n" in chunk:
            type_text(fd, b"\x1b[1;1R")
        if marker in output:
            return (time.perf_counter() - began) * 1000
    return None


def stop(pid, fd):
    try:
        os.killpg(pid, signal.SIGKILL)
    except ProcessLookupError:
        pass
    os.waitpid(pid, 0)
    os.close(fd)


def argv_for(shell):
    return ["-zsh"] if shell == "zsh" else ["pwsh", "-NoLogo", "-Login"]


def once(shell, reload=False):
    began = time.perf_counter()
    pid, fd = start(shell, argv_for(shell))
    try:
        first = wait_ready(fd, shell, began)
        if not reload or first is None:
            return first
        # Let the first command's output settle, then time `reload`.
        time.sleep(0.5)
        drain(fd)
        began = time.perf_counter()
        # Earlier queued startup commands cannot satisfy reload readiness.
        return wait_ready(fd, shell, began, then=b"reload\r", marker=b"__SSC_42_RELOADED")
    finally:
        stop(pid, fd)


def drain(fd):
    """Discard settled startup output, with a bound even for a noisy shell."""
    deadline = time.perf_counter() + 2.0
    while select.select([fd], [], [], 0.05)[0]:
        if time.perf_counter() >= deadline:
            raise RuntimeError("startup output did not settle before reload measurement")
        try:
            if not os.read(fd, 65536):
                raise RuntimeError("shell closed before reload measurement")
        except (BlockingIOError, InterruptedError):
            continue
        except OSError as error:
            raise RuntimeError("shell closed before reload measurement") from error


def clear_caches(shell):
    home = Path.home()
    if shell == "zsh":
        for path in list(home.glob(".zcompdump*")) + list(cache_folder().glob("p10k-*")):
            if path.is_dir():
                shutil.rmtree(path, ignore_errors=True)
            else:
                path.unlink(missing_ok=True)
    else:
        shutil.rmtree(cache_folder() / "powershell", ignore_errors=True)


def sample(shell, runs, cold=False, reload=False):
    times = []
    for _ in range(runs):
        if cold:
            clear_caches(shell)
        result = once(shell, reload=reload)
        # Progress on stderr, so a run stopped by a time limit shows how far
        # it got and how long each sample took (#72).
        print(f"  {shell}{' cold' if cold else ''}{' reload' if reload else ''} sample {len(times) + 1}/{runs}: "
              f"{'timeout' if result is None else f'{result:.0f} ms'}", file=sys.stderr, flush=True)
        if result is None:
            raise RuntimeError(f"{shell}: sample {len(times) + 1}/{runs} did not reach readiness within {TIMEOUT:.0f} s")
        times.append(result)
    return times


class Settings:
    """status off, tips off and an update notice, put back afterwards."""

    def __init__(self):
        self.data = data_folder()
        self.saved = {}

    def write(self, name, text):
        path = self.data / name
        if name not in self.saved:
            self.saved[name] = path.read_bytes() if path.exists() else None
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(text)

    def remove(self, name):
        path = self.data / name
        if name not in self.saved:
            self.saved[name] = path.read_bytes() if path.exists() else None
        path.unlink(missing_ok=True)

    def restore(self):
        for name, content in self.saved.items():
            path = self.data / name
            if content is None:
                path.unlink(missing_ok=True)
            else:
                path.write_bytes(content)
        self.saved = {}


def quiet():
    out = subprocess.run(["zsh", "-lic", "status off; tips off"], stdin=subprocess.DEVNULL,
                         capture_output=True, text=True, timeout=60)
    return out.returncode == 0


def notice(settings):
    # An installed release and a saved, fresh answer naming a newer one: the
    # notice shows and no check starts (it ran less than a day ago).
    settings.write("version", "v1.1.0\n")
    settings.write("updates/latest", "v9.9.9\n")
    settings.write("updates/checked", f"{int(time.time())}\n")
    settings.remove("updates/notify-off")
    settings.remove("updates/dismissed")


def report(name, times):
    if not times:
        print(f"{name:28s} no sample finished within {TIMEOUT:.0f} s")
        return
    samples = " ".join(f"{t:.0f}" for t in times)
    print(f"{name:28s} median {statistics.median(times):6.0f} ms  p95 {sorted(times)[max(0, math.ceil(.95 * len(times)) - 1)]:6.0f} ms  slowest {max(times):6.0f} ms  "
          f"n={len(times)}  [{samples}]")


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--runs", type=int, default=10)
    args = parser.parse_args()
    # Where it is stuck, if it is: every five minutes the stack of each thread.
    faulthandler.dump_traceback_later(300, repeat=True, file=sys.stderr)
    config = Path(os.environ.get("XDG_CONFIG_HOME") or Path.home() / ".config")
    pwsh_profile = config / "powershell/Microsoft.PowerShell_profile.ps1"
    shells = ["zsh"] + (["pwsh"] if shutil.which("pwsh") and pwsh_profile.exists() else [])
    print(f"First usable prompt, 120x40 pseudo-terminal, {args.runs} runs each:")
    for shell in shells:
        report(f"{shell} cold", sample(shell, max(3, args.runs // 2), cold=True))
        sample(shell, 2)  # Warm up the caches.
        report(f"{shell} warm", sample(shell, args.runs))
        settings = Settings()
        try:
            notice(settings)
            report(f"{shell} warm, update notice", sample(shell, args.runs))
        finally:
            settings.restore()
        if shell == "zsh":
            report("zsh reload", sample(shell, args.runs, reload=True))
    # Last: SSC's own commands turn the greeting off, and every file they
    # change in SSC's data folder is put back afterwards.
    data = data_folder()
    before = {p: p.read_bytes() for p in data.glob("*") if p.is_file()}
    try:
        if quiet():
            for shell in shells:
                report(f"{shell} warm, status+tips off", sample(shell, args.runs))
    finally:
        for path in data.glob("*"):
            if path.is_file() and path not in before:
                path.unlink()
        for path, content in before.items():
            path.write_bytes(content)

if __name__ == "__main__":
    main()
