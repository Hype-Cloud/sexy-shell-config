"""End-to-end check of the Fastfetch greeting in an installed configuration.

Run after `./install.sh install` with the same HOME. It drives real login
shells through a pseudo-terminal, so Powerlevel10k's instant prompt, the TTY
check and the responsive layout behave as they do in iTerm2 or Terminal.

    python3 tests/startup_check.py [--summary-only]

--summary-only omits terminal transcripts on failure (public CI evidence).
"""
import fcntl
import os
from pathlib import Path
import platform
import pty
import re
import select
import shutil
import struct
import subprocess
import sys
import termios
import time

MARKER = "Kernel"  # Present in the full, compact and Linux layouts.
FULL_LOGO = "MMMMMMMMMM"  # Only in the large macOS logo.
FULL_ONLY = "Disk ("  # A row of the full layouts (macOS, Linux) that the compact one leaves out.
ANSI = re.compile(r"\x1b\[[0-9;?]*[ -/]*[@-~]|\x1b\][^\x07\x1b]*(?:\x07|\x1b\\)|\x1b[()][A-Z0-9]|\x1b[=>]")
SGR = re.compile(r"\x1b\[[0-9;]*m")
CURSOR_RIGHT = re.compile(r"\x1b\[(\d*)C")   # n columns right
CURSOR_COLUMN = re.compile(r"\x1b\[(\d*)G")  # to column n


def zsh():
    return shutil.which("zsh") or "/bin/zsh"


def session(commands, columns=120, settle=5.0, raw=False):
    """What a login shell shows for COMMANDS, typed one by one, without escape
    sequences (with raw, as the terminal received it). A number among them
    resizes the window to that many columns (the terminal sends SIGWINCH, as
    when a window is dragged narrower)."""
    pid, fd = pty.fork()
    if pid == 0:
        os.chdir(Path.home())
        os.execv(zsh(), ["-zsh"])  # A leading dash makes a login shell, like a terminal tab.
    fcntl.ioctl(fd, termios.TIOCSWINSZ, struct.pack("HHHH", 40, columns, 0, 0))
    output = bytearray()

    def pump(seconds):
        end = time.time() + seconds
        while time.time() < end:
            ready, _, _ = select.select([fd], [], [], 0.1)
            if not ready:
                continue
            try:
                chunk = os.read(fd, 65536)
            except OSError:
                return
            if not chunk:
                return
            output.extend(chunk)
            if b"\x1b[6n" in chunk:  # Answer cursor-position queries.
                os.write(fd, b"\x1b[1;1R")

    pump(settle)
    for command in commands:
        if isinstance(command, int):
            fcntl.ioctl(fd, termios.TIOCSWINSZ, struct.pack("HHHH", 40, command, 0, 0))
            pump(1.0)
            continue
        os.write(fd, command.encode() + b"\r")
        pump(settle)
    try:
        os.kill(pid, 9)
    except ProcessLookupError:
        pass
    os.waitpid(pid, 0)
    os.close(fd)
    text = output.decode("utf-8", "replace")
    return text if raw else ANSI.sub("", text)


def logo_beside(raw):
    """Whether the last overview in RAW output has a logo beside its rows.
    Fastfetch draws it as text before each row (2.71) or first, then moves
    the cursor right before each row (2.57 on a terminal): either way, a row
    beside a logo does not start with its key."""
    for line in reversed(raw.replace("\r", "").split("\n")):
        if MARKER in line:
            line = CURSOR_RIGHT.sub(lambda match: " " * int(match.group(1) or 1), SGR.sub("", line))
            line = CURSOR_COLUMN.sub(lambda match: " " * (int(match.group(1) or 1) - 1), line)
            return not ANSI.sub("", line).startswith(MARKER)
    return False


def resized_status_is_compact(raw):
    """The first overview is full and the last is compact (with the small logo
    beside or above it where it fits, #109).
    A Mac can have several mounted volumes: count overviews, not disk rows.
    Disk rows occur after Kernel in the full layouts on every platform.
    """
    text = ANSI.sub("", raw)
    if text.count(MARKER) != 2:
        return False
    before, last = text.rsplit(MARKER, 1)
    return FULL_ONLY in before and FULL_ONLY not in last


def median_ms(command, runs):
    import statistics
    times = []
    for _ in range(runs):
        start = time.perf_counter()
        subprocess.run(command, stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL,
                       stderr=subprocess.DEVNULL, timeout=60)
        times.append((time.perf_counter() - start) * 1000)
    return statistics.median(times)


def report_startup_time():
    """Print the shell start time. Without a terminal the greeting is skipped,
    so the Fastfetch time is measured separately and added."""
    subprocess.run([zsh(), "-lic", "exit"], stdin=subprocess.DEVNULL, capture_output=True, timeout=60)
    shell = median_ms([zsh(), "-lic", "exit"], 15)
    greeting = median_ms(["fastfetch", "--pipe", "false"], 5) if shutil.which("fastfetch") else 0
    print(f"Startup time: shell {shell:.0f} ms + Fastfetch {greeting:.0f} ms "
          f"= about {shell + greeting:.0f} ms (median)")


def main():
    if not shutil.which("fastfetch", path=subprocess.check_output(
            [zsh(), "-lc", "print -r -- $PATH"], text=True).strip()):
        print("Fastfetch is not installed. Skipping the greeting check.")
        return
    darwin = platform.system() == "Darwin"
    failures = []

    def expect(name, condition, text=""):
        print(f"{'ok  ' if condition else 'FAIL'} {name}")
        if not condition:
            failures.append(name)
            if "--summary-only" not in sys.argv[1:]:
                print(text[-3000:])

    # The first shell writes the instant-prompt cache. Later shells source it,
    # which redirects stdout. The greeting must survive both cases.
    for attempt in ("without", "with"):
        text = session(["exit"])
        expect(f"one greeting in a new shell {attempt} the instant-prompt cache",
               text.count(MARKER) == 1, text)
        expect(f"no instant-prompt warning {attempt} the cache",
               "instant prompt" not in text.lower(), text)
    cache = Path(os.environ.get("XDG_CACHE_HOME") or Path.home() / ".cache")
    expect("instant-prompt cache exists", any(cache.glob("p10k-instant-prompt-*.zsh")))

    text = session(["reload", "exit"])
    expect("reload shows the greeting once more", text.count(MARKER) == 2, text)
    text = session(["clear", "status", "exit"])
    expect("status alias shows the greeting on request", text.count(MARKER) == 2, text)
    if darwin:
        expect("wide terminal uses the large logo", FULL_LOGO in session(["exit"], columns=120))
        expect("narrow terminal uses the compact layout",
               FULL_LOGO not in session(["exit"], columns=80))

    # The layout for the window on every platform (#109, 2026-12-09): full
    # from 120 columns and 30 rows, else compact with the small logo beside
    # the information where it fits (a narrow logo such as Debian's fits at 70
    # columns), else above it, and no logo only when neither fits.
    def kernel_lines(text):
        return [line for line in text.replace("\r", "").splitlines() if MARKER in line]

    raw = session(["exit"], columns=120, raw=True)
    text = ANSI.sub("", raw)
    expect("120 columns: the full layout with a logo", FULL_ONLY in text and logo_beside(raw), text)
    raw = session(["exit"], columns=90, raw=True)
    text = ANSI.sub("", raw)
    # Beside or above: that depends on the CPU name's length (tests/test_shell.py).
    expect("90 columns: the compact layout",
           MARKER in text and FULL_ONLY not in text, text)
    width = max((len(line) for line in kernel_lines(text)), default=0)
    expect("90 columns: no overview row runs past the window", width <= 90, text)
    raw = session(["exit"], columns=70, raw=True)
    text = ANSI.sub("", raw)
    expect("70 columns: the compact layout",
           MARKER in text and FULL_ONLY not in text, text)
    width = max((len(line) for line in kernel_lines(text)), default=0)
    expect("70 columns: no overview row runs past the window", width <= 70, text)
    # Narrowed after the start: status reads the width again.
    raw = session([70, "status", "exit"], columns=120, raw=True)
    text = ANSI.sub("", raw)
    expect("status after narrowing the window uses the narrow layout",
           resized_status_is_compact(raw), text)

    # One startup tip, below the greeting and before the prompt. tips off and
    # tips on are remembered across sessions.
    text = session(["exit"])
    expect("one startup tip in a new shell", text.count("SSC Tip:") == 1, text)
    expect("the tip comes after the greeting", text.find(MARKER) < text.find("SSC Tip:"), text)
    session(["tips off", "exit"])
    text = session(["exit"])
    expect("tips off is remembered in the next shell", "SSC Tip:" not in text and text.count(MARKER) == 1, text)
    session(["tips on", "exit"])
    text = session(["exit"])
    expect("tips on is remembered in the next shell", text.count("SSC Tip:") == 1, text)
    # status and tips are independent: all four combinations, remembered.
    for status in ("on", "off"):
        for tips in ("on", "off"):
            session([f"status {status}", f"tips {tips}", "exit"])
            text = session(["exit"])
            expect(f"status {status}, tips {tips}: overview and tip as chosen",
                   text.count(MARKER) == (status == "on") and text.count("SSC Tip:") == (tips == "on"), text)
    text = session(["status", "exit"])
    expect("status still shows the overview when startup status is off", text.count(MARKER) == 1, text)
    session(["status on", "tips on", "exit"])
    text = session(["exit"])
    expect("an empty line between the greeting and the tip",
           re.search(r"\n[ \t]*\n[ \t]*SSC Tip:", text.replace("\r", "")) is not None, text)
    expect("Ctrl+L is shown below the tip", "Clear screen: Ctrl+L" in text, text)
    text = session(["tips", "exit"], columns=100)
    expect("tips lists aliases and shortcuts", "Aliases" in text and "Keyboard shortcuts" in text
           and "reload" in text, text)

    for name, command in {
        "non-interactive login shell": [zsh(), "-lc", "true"],
        "interactive shell without a terminal": [zsh(), "-lic", "true"],
    }.items():
        result = subprocess.run(command, stdin=subprocess.DEVNULL, capture_output=True, text=True,
                                timeout=60)
        expect(f"{name} stays quiet", MARKER not in result.stdout + result.stderr
               and "SSC Tip:" not in result.stdout + result.stderr,
               result.stdout + result.stderr)

    report_startup_time()
    if failures:
        sys.exit(f"{len(failures)} startup check(s) failed.")
    print("All startup checks passed.")


if __name__ == "__main__":
    main()
