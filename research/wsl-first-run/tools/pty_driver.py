"""Run a command in a pseudo-terminal and answer its prompts, with bounds.

Shared by oobe_test.py and e2e_test.py. Test-only: it types the answers of
a throwaway test account into a chroot; SSC itself never answers a
distribution's prompts.

Every run is bounded three ways, so a prompt that does not match can never
block: a total TIMEOUT, an IDLE limit (no new output and nothing to answer),
and a cap on default answers. On any stop the whole process group (chroot.sh,
chroot and everything it started) is killed and reaped, and the reason names
the prompts still waiting and the last screen line.
"""
import os
import pty
import re
import select
import signal
import time

ANSI = re.compile(rb'\x1b\[[0-9;?]*[A-Za-z]')


class Result:
    def __init__(self, code, out, error, missing):
        self.code, self.out, self.error, self.missing = code, out, error, missing

    def detail(self, tail=1500):
        """For a failed check: why it stopped, then the end of the output."""
        why = f'[{self.error}] ' if self.error else ''
        if self.missing:
            why += f'[prompts not seen: {", ".join(self.missing)}] '
        return why + f'exit {self.code}; output: ' + self.out[-tail:]


def last_line(out):
    return ANSI.sub(b'', out[-400:]).replace(b'\r', b'').split(b'\n')[-1]


def _kill_group(pid):
    for sig in (signal.SIGTERM, signal.SIGKILL):
        try:
            os.killpg(pid, sig)  # pty.fork makes the child a session and group leader.
        except (ProcessLookupError, PermissionError):
            # Gone; macOS answers EPERM for a group whose leader is only a zombie.
            return
        time.sleep(0.5)


def run(argv, answers=(), timeout=120, idle=30, secrets=(), default=None, max_defaults=40, script=None):
    """Run ARGV in a pty.

    answers   [(regex, text)]: a pending answer is typed (with Enter) when the
              last output line matches its regex; each is used once, in any
              order. Unused ones are reported in Result.missing (some prompts
              exist in one distribution only); the checks decide.
    secrets   [(regex, text)]: typed at every match (password prompts).
    default   when set, after DEFAULT seconds without output an Enter is typed
              (the prompt's own default), at most MAX_DEFAULTS times.
    script    typed once when the output has been quiet for 3 seconds.
    idle      seconds without output before the run is stopped as stuck.
    """
    pid, fd = pty.fork()
    if pid == 0:
        try:
            os.execvp(argv[0], argv)
        finally:
            os._exit(127)
    pending = [(re.compile(key.encode()), text) for key, text in answers]
    always = [(re.compile(key.encode()), text) for key, text in secrets]
    out, error, defaults, typed = b'', '', 0, False
    start = last_data = time.time()
    code = None
    try:
        while True:
            now = time.time()
            if now - start > timeout:
                error = f'timed out after {timeout}s'
                break
            ready, _, _ = select.select([fd], [], [], 0.5)
            if ready:
                try:
                    data = os.read(fd, 65536)
                except OSError:  # EIO: the terminal closed, the program ended.
                    data = b''
                if not data:
                    break
                out += data
                last_data = time.time()
                line = last_line(out)
                hit = next(((i, t) for i, (k, t) in enumerate(pending) if k.search(line)), None)
                if hit:
                    del pending[hit[0]]
                    time.sleep(0.2)
                    os.write(fd, hit[1].encode() + b'\r')
                    continue
                secret = next((t for k, t in always if k.search(line)), None)
                if secret is not None:
                    time.sleep(0.2)
                    os.write(fd, secret.encode() + b'\r')
                continue
            quiet = time.time() - last_data
            if script and not typed and quiet > 3:
                os.write(fd, script.encode() + b'\r')
                typed, last_data = True, time.time()
            elif default is not None and quiet > default and defaults < max_defaults:
                os.write(fd, b'\r')
                defaults += 1
                last_data = time.time()
            elif quiet > idle:
                error = f'no output for {idle}s' + (f' ({defaults} default answers typed)' if defaults else '')
                break
    finally:
        if error:
            error += f'; last line: {last_line(out).decode(errors="replace")!r}'
            _kill_group(pid)
        os.close(fd)
        # Reap it, but never wait without a bound.
        for _ in range(40):
            done, status = os.waitpid(pid, os.WNOHANG)
            if done:
                code = os.waitstatus_to_exitcode(status)
                break
            time.sleep(0.25)
        else:
            _kill_group(pid)
            code = os.waitstatus_to_exitcode(os.waitpid(pid, 0)[1])
            error = error or 'did not end after its terminal closed'
    return Result(code, out.decode(errors='replace'), error, [k.pattern.decode() for k, _ in pending])
