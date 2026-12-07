"""After the vendor OOBE (oobe_test.py): what get.ps1 does next, in a chroot.

python3 e2e_test.py ROOT FIRST_RUN_SH GET_SH_SHA256

1. get.ps1's exact Linux command (Get-LinuxCommand) as the new account, with
   get.sh served from the local v0.0.0 build: get.sh's questions answered
   with their defaults, sudo with the account's password.
   Bounded by pty_driver: a question it cannot answer ends the run with the
   reason, never a hang.
2. first-run.sh adopt 1000 and login-shell 1000 as root, twice (the second
   changes nothing).
3. The account's ordinary login session (its login shell, as WSL starts it):
   must be Zsh with SSC loaded, as that user, in that HOME.
4. restore-login-shell 1000 gives Bash back; a later login-shell keeps it.
"""
import os, re, subprocess, sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import pty_driver  # noqa: E402  Bounded: never waits on a prompt that does not come.

root, first_run_sh, getsh_sha = sys.argv[1], sys.argv[2], sys.argv[3]
chroot = os.path.join(os.path.dirname(os.path.abspath(__file__)), 'chroot.sh')
url = 'https://github.com/Hype-Cloud/sexy-shell-config/releases/download/v0.0.0/get.sh'
# The same string get.ps1's Get-LinuxCommand builds.
command = ('set -f; IFS=; trap rm\\ -f\\ --\\ \\$f\\ \\$r EXIT; f=$(mktemp) && r=$(mktemp) || exit 1; '
           f'curl -fsSL --proto =https --tlsv1.2 -o $f {url} && '
           f'{{ [ $(sha256sum < $f | cut -c1-64) = {getsh_sha} ] || {{ echo SSC: get.sh does not match its checksum, not run. >&2; false; }}; }} && '
           'SSC_RESULT=$r bash $f; s=$?; [ $s -eq 0 ] || exit $s; '
           'case $(cat $r) in install|update) exit 0 ;; restore) exit 80 ;; canceled) exit 81 ;; esac; exit 82')
home = os.path.join('/home', 'sscuser')  # The throwaway test account's home in the chroot.
user = ['runuser', '-u', 'sscuser', '--', 'env', 'HOME=' + home, 'USER=sscuser', 'LOGNAME=sscuser',
        'SHELL=/bin/bash', 'LANG=C.UTF-8']
failed = []


def check(name, ok, detail=''):
    print(('PASS ' if ok else 'FAIL ') + name + ('' if ok else ': ' + detail), flush=True)
    if not ok:
        failed.append(name)


def inside(*argv, stdin=None):
    return subprocess.run([chroot, root, *argv], stdin=stdin, capture_output=True, text=True, timeout=120)


# get.sh's menu gets 1 (install); sudo gets the test account's password; any
# other question that waits 4 seconds gets Enter (its default), at most 40
# times. Stops after 25 minutes, or 5 minutes without output.
r = pty_driver.run([chroot, root] + user + ['BASH_ENV=/opt/ssc-test/shim.sh', 'bash', '-c', command],
                   answers=[(r'Your choice \[1/2/X\]', '1')],
                   secrets=[(r'[Pp]assword[^:]*: ?$', 'Secret-pw-1')],
                   default=4, timeout=1500, idle=300)
open('/tmp/e2e-' + os.path.basename(root) + '.log', 'w').write(r.out)
check("get.ps1's Linux command installs SSC as the new account (exit 0)", r.code == 0 and not r.error, r.detail())
check('SSC state exists in the new account', inside('test', '-f', home + '/.local/share/ssc/state.json').returncode == 0)
owner = inside('stat', '-c', '%U', home + '/.zshrc').stdout.strip()
check('~/.zshrc belongs to the account, not root', owner == 'sscuser', owner)

def first_run(*args):
    with open(first_run_sh, 'rb') as script:
        return inside('sh', '-s', '--', *args, stdin=script)


def login_shell():
    return inside('getent', 'passwd', '1000').stdout.strip().split(':')[-1]


r = first_run('adopt', '1000')
check('adopt 1000: the account the setup created', r.returncode == 0, r.stdout + r.stderr)
r = first_run('login-shell', '1000')
check('login-shell 1000 changes it (exit 0)', r.returncode == 0 and 'changed=/bin/bash' in r.stdout, r.stdout + r.stderr)
r = first_run('login-shell', '1000')
check('login-shell 1000 again: decided, nothing done (exit 6)', r.returncode == 6, r.stdout + r.stderr)
check('login shell is Zsh', login_shell() in ('/usr/bin/zsh', '/bin/zsh'), login_shell())

probe = 'print -r -- PROBE:$(id -un):$HOME:$ZSH_NAME:${+functions[ssc]}:$options[login]; exit'
r = pty_driver.run([chroot, root, 'runuser', '-l', 'sscuser'], script=probe, timeout=120, idle=30)
m = re.search(r'PROBE:([^:\s]*):([^:\s]*):([^:\s]*):([^:\s]*):([^:\s]*)', r.out)
check('ordinary login session is SSC Zsh as the account',
      bool(m) and m.groups() == ('sscuser', home, 'zsh', '1', 'on'), r.detail())

r = first_run('restore-login-shell', '1000')
check('restore-login-shell gives /bin/bash back', r.returncode == 0 and login_shell() == '/bin/bash', r.stdout + r.stderr)
r = first_run('login-shell', '1000')
check('a later run keeps the restored shell (exit 6)', r.returncode == 6 and login_shell() == '/bin/bash', r.stdout + r.stderr)
sys.exit(1 if failed else 0)
