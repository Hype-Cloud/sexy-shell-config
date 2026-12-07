"""Drive the official images' first-run sequence in a chroot, as WSL would.

python3 oobe_test.py ROOT OOBE_COMMAND [TOKEN]

TOKEN is the one first-run.sh prepare was given (default 0123abcd, as in
the README's steps).

1. The vendor OOBE as root in a pseudo-terminal, answering like a person.
2. The new account's login shell (bash -l) in the session SSC started
   (SSC_FIRST_RUN set, as WSLENV would pass it): must end at once.
3. The same shell without the token, and root with the token: must stay.
Prints one line per check; exits 1 if any fails.
"""
import os, subprocess, sys, time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import pty_driver  # noqa: E402  Bounded: never waits on a prompt that does not come.

root, oobe = sys.argv[1], sys.argv[2]
token = sys.argv[3] if len(sys.argv) > 3 else '0123abcd'
chroot = os.path.join(os.path.dirname(os.path.abspath(__file__)), 'chroot.sh')
failed = []
home = os.path.join('/home', 'sscuser')  # The throwaway test account's home in the chroot.


def run(argv, answers, timeout=180):
    """ARGV in the chroot, in a pty; answers are (regex, text). Ends after
    TIMEOUT seconds, or 30 seconds without output, with the reason shown."""
    return pty_driver.run([chroot, root] + argv, answers, timeout=timeout, idle=30)


def inside(*argv):
    return subprocess.run([chroot, root, *argv], capture_output=True, text=True, timeout=60).stdout.strip()


def check(name, ok, detail=''):
    print(('PASS ' if ok else 'FAIL ') + name + ('' if ok else ': ' + detail), flush=True)
    if not ok:
        failed.append(name)


# A throwaway test account in a chroot. Ubuntu asks for "a default Unix user
# account", Debian for a "UNIX username"; only Ubuntu asks [Y/n/e], with y
# already typed in: erased first (DEL), as a person would.
r = run(['env', 'WSL_DISTRO_NAME=Ubuntu', oobe], [
    ('user account|username', 'sscuser'), ('New password', 'Secret-pw-1'),
    ('Retype new password', 'Secret-pw-1'), (r'\[Y/n/e\]: ?y?$', '\x7f' * 5 + 'n'),
])
missing = [m for m in r.missing if 'Y/n/e' not in m]
check('vendor OOBE creates the account', r.code == 0 and not r.error and not missing, r.detail())
uid = inside('id', '-u', 'sscuser')
check('account is UID 1000', uid == '1000', uid)

user_env = ['runuser', '-u', 'sscuser', '--', 'env', 'HOME=' + home, 'USER=sscuser', 'SHELL=/bin/bash']
start = time.time()
r = run(user_env + ['SSC_FIRST_RUN=' + token, 'bash', '-l'], [(r'\$ $', 'echo SHELL-STAYED; exit 7')], timeout=30)
check('handoff ends the first shell at once with code 0', r.code == 0 and 'continues in Windows' in r.out and 'SHELL-STAYED' not in r.out, r.detail())
check('handoff takes under 5 seconds', time.time() - start < 5)

r = run(user_env + ['bash', '-l'], [(r'\$ $', 'echo SHELL-STAYED; exit 7')], timeout=30)
check('any other session is untouched', r.code == 7 and 'SHELL-STAYED' in r.out and 'continues in Windows' not in r.out, r.detail())

r = run(user_env + ['SSC_FIRST_RUN=wrong', 'bash', '-l'], [(r'\$ $', 'echo SHELL-STAYED; exit 7')], timeout=30)
check('a wrong token is ignored', r.code == 7 and 'SHELL-STAYED' in r.out, r.detail())

r = run(['env', 'SSC_FIRST_RUN=' + token, 'bash', '-l'], [(r'\# $', 'echo SHELL-STAYED; exit 7')], timeout=30)
check('root is never ended', r.code == 7 and 'SHELL-STAYED' in r.out, r.detail())

sys.exit(1 if failed else 0)
