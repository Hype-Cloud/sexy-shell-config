"""Type the one universal command into real interactive shells and record what happens.

Proof of concept for issue #7. It serves this folder on 127.0.0.1, so nothing
leaves the machine, and runs only detect.* and ask.*, which install nothing.
Needs pexpect. Usage: python3 run.py [shell ...]. Shells that are not
installed are skipped; bash32 is Bash 3.2 installed under that name, and
bash32-only also puts a `bash` link to it first in PATH, at /opt/bash32/bin.
python3 run.py --serve only serves the folder, for run-windows.ps1.

Under /cut/, the server announces a whole file but sends all of it except the
last 4 bytes, then closes the connection: a download cut off near its end.
"""

import functools
import http.server
import os
import re
import shutil
import sys
import threading

try:
    import pexpect
except ImportError:  # python3 run.py --serve works without it
    pexpect = None

HERE = os.path.dirname(os.path.abspath(__file__))
PORT = 8765
BASE = f"http://127.0.0.1:{PORT}"

# The command under test, exactly as a user would paste it.
TEMPLATE = """${1+'}; irm BASE/NAME.ps1 | iex #'}; bash -c "$(curl -fsSL BASE/NAME.sh)\""""


def command(name):
    return TEMPLATE.replace("BASE", BASE).replace("NAME", name)


SHELLS = {  # name: command that starts it, interactive and without the user's settings
    "bash": ["bash", "--norc", "--noprofile", "-i"],
    "zsh": ["zsh", "-f", "-i"],
    "sh": ["sh", "-i"],
    "pwsh": ["pwsh", "-NoLogo", "-NoProfile"],
    "bash32": ["bash32", "--norc", "--noprofile", "-i"],  # Bash 3.2, as on macOS
}
EXTRA = {  # variants: base shell, line typed first
    "pwsh-strict": ("pwsh", "Set-StrictMode -Version Latest"),
    "pwsh-curl-alias": ("pwsh", "Set-Alias curl Invoke-WebRequest"),  # as in Windows PowerShell 5.1
    "bash-with-args": ("bash", "set -- x"),  # $1 is set: the Bash half still runs
    "zsh-with-args": ("zsh", "set -- x"),
    # Bash 3.2 also runs the installer, as on macOS, where /bin/bash is 3.2.
    "bash32-only": ("bash32", "PATH=/opt/bash32/bin:$PATH"),
}


# These lines read the same in every shell above. The shell computes 42, so
# the expected text never appears in what is typed and echoed.
def marker(word):
    return f'echo "{word}-$((6*7))"', f"{word}-42"


STATUS = 'echo "status=$? END-$((6*7))"', r"status=(\w+) END-42"


def serve():
    class Quiet(http.server.SimpleHTTPRequestHandler):
        def log_message(self, *args):
            pass

        def do_GET(self):
            if not self.path.startswith("/cut/"):
                return super().do_GET()
            name = os.path.basename(self.path)
            path = os.path.join(HERE, name)
            if not os.path.isfile(path):
                return self.send_error(404)
            with open(path, "rb") as file:
                data = file.read()
            self.send_response(200)
            self.send_header("Content-Type", "text/plain")
            self.send_header("Content-Length", str(len(data)))
            self.end_headers()
            self.wfile.write(data[:-4])
            self.wfile.flush()
            self.close_connection = True

    handler = functools.partial(Quiet, directory=HERE)
    server = http.server.ThreadingHTTPServer(("127.0.0.1", PORT), handler)
    threading.Thread(target=server.serve_forever, daemon=True).start()


DSR = "\x1b[6n"  # PowerShell asks the terminal where the cursor is, and waits


def expect(child, patterns, timeout=-1):
    """Like child.expect, but answers cursor queries the way a terminal does."""
    seen = ""
    while True:
        index = child.expect([re.escape(DSR), *patterns], timeout=timeout)
        seen += child.before
        if index:
            child.before = seen
            return index - 1
        child.send("\x1b[1;1R")


def clean(text):
    text = re.sub(r"\x1b\[[0-9;?]*[A-Za-z]|\x1b\][^\x07]*\x07|\r", "", text)
    text = re.sub(r" {20,}", " ", text)  # PowerShell pads a redrawn line
    return "\n".join(line.rstrip() for line in text.splitlines() if line.strip())


def run(shell, case):
    base, extra = EXTRA.get(shell, (shell, None))
    argv = SHELLS[base]
    child = pexpect.spawn(argv[0], argv[1:], encoding="utf-8", timeout=30,
                          dimensions=(40, 200), env={**os.environ, "TERM": "dumb"})

    def enter(line):
        child.send(line + "\r")  # \r is what the Enter key sends

    typed, ready = marker("READY")
    expect(child, [r"[$#>%] "])  # the first prompt; PowerShell drops keys typed earlier
    enter(extra or "")
    enter(typed)
    expect(child, [re.escape(ready)])
    name = {"detect": "detect", "missing": "missing", "cut": "cut/ask"}.get(case, "ask")
    enter(command(name))
    if case.startswith("ask-"):
        expect(child, [r"Continue\? \[y/N\]:? ?"])
        asked = child.after
        child.send({"ask-yes": "y\r", "ask-no": "n\r", "ask-ctrl-c": "\x03", "ask-eof": "\x04"}[case])
    enter(STATUS[0])
    expect(child, [STATUS[1]])
    output, result = child.before, child.match.group(1)
    if case.startswith("ask-"):
        output = f"{os.path.basename(name)}.sh)\"" + asked + output
    typed, alive = marker("ALIVE")  # the user's shell is still there
    enter(typed)
    alive = expect(child, [re.escape(alive), pexpect.TIMEOUT, pexpect.EOF], timeout=10) == 0
    child.close(force=True)
    # Keep what follows the last echo of the command; PSReadLine redraws it.
    output = clean(output).split(f"{os.path.basename(name)}.sh)\"")[-1]
    output = "\n".join(line for line in output.splitlines() if "status=$?" not in line)
    return output.strip("\n"), result, alive


def main():
    os.environ.setdefault("NO_PROXY", "127.0.0.1")
    os.environ.setdefault("no_proxy", "127.0.0.1")
    serve()
    if sys.argv[1:] == ["--serve"]:
        threading.Event().wait()
    shells = sys.argv[1:] or [s for s in [*SHELLS, *EXTRA] if shutil.which(EXTRA.get(s, (s,))[0])]
    print(f"Command under test:\n\n    {TEMPLATE.replace('BASE', '<BASE>').replace('NAME', '<NAME>')}\n")
    for shell in shells:
        for case in ["detect", "ask-yes", "ask-no", "ask-ctrl-c", "ask-eof", "missing", "cut"]:
            try:
                output, result, alive = run(shell, case)
            except pexpect.ExceptionPexpect as error:
                output, result, alive = f"harness error: {type(error).__name__}", "?", False
            print(f"## {shell} / {case}: status={result} shell-alive={alive}")
            print("\n".join("    " + line for line in output.splitlines()) + "\n")


main()
