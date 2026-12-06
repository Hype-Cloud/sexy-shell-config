# Research note: one install command for every shell (issue #7)

Status: **proof of concept run on GitHub-hosted Linux, macOS and Windows
(x64 and ARM64) runners; not yet on a person's own machines.** Not part of
v1.1.0 or v1.2.0. Written in December 2026. The current installation command
stays unchanged.

## The real problem

Making a *script* run under both `sh` and PowerShell is a known technique: a
polyglot whose first lines each shell reads differently, as in
[PolyShell](https://github.com/llamasoft/polyshell). The hard part is the
*command* the user pastes. It has to:

1. download the script, and
2. hand it to an interpreter,

with the same characters in:
- macOS Zsh and Bash 3.2;
- Linux and WSL Bash and Zsh;
- Windows PowerShell 5.1 and PowerShell 7;

and on Windows 11 with no WSL, Git or Python.

The obstacles:

- **Downloading.**
  - In Windows PowerShell 5.1, `curl` is an alias of `Invoke-WebRequest`, so
    `curl -fsSL URL` fails to bind its parameters.
  - PowerShell 7 has no `curl` alias and finds `curl.exe`.
- **Executing.** Unix shells hand the script to `bash`. PowerShell needs `iex`.
  Neither exists in the other family. On Windows, `bash` may even exist and
  start WSL or Git Bash: the wrong installer must never run there.
- **Quoting.** Quotes, `;`, `&&` (not in Windows PowerShell 5.1) and `|`
  behave differently.

Projects that support both, such as Deno, publish two commands side by side.
No widely used single command was found.

## The candidate

```
${1+'}; irm https://…/get.ps1 | iex #'}; bash -c "$(curl -fsSL https://…/get.sh)"
```

How each shell reads the same line:

- **Bash, Zsh, sh.**
  - `${1+'…'}` expands to nothing: `$1`, the first argument, is not set in an
    interactive shell, so the quoted text is never run.
  - What remains is today's command, `bash -c "$(curl -fsSL …/get.sh)"`. It
    keeps the terminal for the installer's questions and passes its exit
    status on.
- **PowerShell.**
  - `${1+'}` is a variable with an unusual name, and it is empty.
  - `irm … | iex` downloads and runs `get.ps1`.
  - `#` starts a comment, so PowerShell never sees `bash -c …`. On Windows
    with WSL or Git Bash, the Unix installer cannot start.

Both halves are plain, familiar commands that can be read on their own. Only
the `${1+'` … `#'}` frame needs a one-sentence explanation. Whether that
counts as "readable and auditable" is a judgment call for the maintainer, not
a technical result.

## Proof of concept

The PoC is in [`poc/universal-command/`](../../poc/universal-command/):

- `detect.sh` and `detect.ps1` only **print** the detected:
  - shell;
  - system (WSL included);
  - native architecture (Rosetta and Windows emulation taken into account);
  - installer URL they would use.

  They stop with a clear error on unsupported systems. They install,
  download and change nothing.
- `ask.sh` and `ask.ps1` stand in for the installers in the dispatch test.
  They ask one question; a "no" exits 3 in Bash and throws in PowerShell.
- `run.py` types the exact line into real interactive shells through a
  pseudo-terminal, served from `127.0.0.1`, and records each result. The
  shells:
  - Bash 5.2, Bash 3.2, Zsh 5.9, sh (dash);
  - PowerShell 7.7 with PSReadLine.

  [`results-linux.txt`](../../poc/universal-command/results-linux.txt) holds
  the full transcript of the first container run.
- `run-windows.ps1` sends the same line to Windows PowerShell 5.1 (also with
  `Set-StrictMode -Version Latest`), PowerShell 7 and `cmd.exe` as typed lines
  on standard input.
- [`universal-command.yml`](../../.github/workflows/universal-command.yml) runs
  both on `ubuntu-24.04`, `macos-15` (stock `/bin/bash` 3.2 and `/bin/zsh`),
  `windows-2025` and `windows-11-arm`. Their transcripts are in
  [`results/`](../../poc/universal-command/results/) (run 47611036575).
- New cases since the first run: a download cut off 4 bytes before its end
  (the server announces the full length), the answer stream ending at the
  question (EOF), and Bash and Zsh with `$1` set.

PowerShell 7.7 was installed in a disposable Ubuntu 24.04 container from
Microsoft's signed APT repository (key `BC52 8686 B50D 79E3 39D3 721C EB3E
94AD BE12 29CF`).

### Results on Linux (Ubuntu 24.04 container)

In every case the user's shell stayed open (45 of 45 runs).

| Shell | Detect | Answer yes | Answer no | Ctrl+C at the question | Download fails (404) |
|---|---|---|---|---|---|
| Bash 5.2 | ✅ get.sh | ✅ 0 | ✅ 3 | ✅ 130 | ⚠️ error shown, status 0 |
| Bash 3.2 (also running the installer) | ✅ get.sh | ✅ 0 | ✅ 3 | ✅ 130 | ⚠️ as above |
| Zsh 5.9 | ✅ get.sh | ✅ 0 | ✅ 3 | ✅ 130 | ⚠️ as above |
| sh (dash) | ✅ get.sh | ✅ 0 | ✅ 3 | ✅ 130 | ⚠️ as above |
| PowerShell 7.7 | ✅ get.ps1, refuses on Linux with a clear error | ✅ True | ✅ False | ✅ False | ✅ red error, False |
| PowerShell 7.7, `curl` aliased as in 5.1 | ✅ unaffected | ✅ | ✅ | ✅ | ✅ |

Edge cases:

- **PowerShell with `Set-StrictMode -Version Latest` in the profile.** First
  prints a red "variable `$1+'` has not been set" error, then runs normally.
  The error is cosmetic, but a user may find it confusing.
- **Bash after `set -- x` (`$1` set).** Prints the harmless error
  `}; irm …: No such file or directory`, then runs the Bash half. The
  PowerShell half never runs.
- **fish and tcsh.** Stop with a parse error and run nothing, which is safe.
  Neither is supported by SSC.
- **Download errors in Bash, Zsh and sh** end with status 0, as with today's
  README command. `curl` shows the error, and `bash -c ""` then succeeds.
  - Appending `|| echo exit 1` inside the substitution made all four shells
    exit 1, without changing a successful run.
  - A cut-off download runs nothing, because `get.sh` calls `main` only on
    its last line.

### Requirements this puts on `get.ps1` (#6)

- **Never call `exit`.** Under `irm | iex`, `exit` closes the user's window.
  Fail with `throw` instead, as `detect.ps1` and `ask.ps1` do.
- **Stop with a clear message in PowerShell on macOS or Linux.** That user
  needs the same command in Bash or Zsh.
- **Keep to Windows PowerShell 5.1 syntax.** No `&&`, `||`, `?:` or `??`.
- **Integrity.** It is the same model as `get.sh`: the script comes over
  HTTPS from the GitHub release and pins the SHA-256 of what it downloads
  next.

### Results on GitHub-hosted runners (December 2026)

**macOS 15 (Apple silicon), `/bin/bash` 3.2, `/bin/zsh`, `/bin/sh`, PowerShell 7.6.**
Same as Linux in every case:
- Bash, Zsh and sh run `get.sh`; yes 0, no 3, Ctrl+C 130, EOF at the question 3.
- A cut-off download ends with curl error 18, then a Bash parse error (status 2). Nothing runs, because `get.sh` calls `main` only on its last line.
- With `$1` set, Bash and Zsh first print a harmless "No such file or directory", then run the Bash half.
- PowerShell 7 refuses on macOS with the clear "run the same command in Bash or Zsh" error.

One PowerShell case under `Set-StrictMode` ended in a harness timeout right after the EOF case. Ubuntu passed the same case, so this is the test harness, not the command.

**Windows Server 2025 (x64) and Windows 11 (ARM64).** Results are identical on both:

| Shell | Detect | Yes | No | Download fails (404) | Cut-off download | Window stays open |
|---|---|---|---|---|---|---|
| Windows PowerShell 5.1 | ✅ get.ps1, native architecture | ✅ True | ✅ False | ✅ red error, False | ✅ "connection was closed", nothing ran | ✅ |
| Windows PowerShell 5.1, StrictMode | ✅ after the cosmetic red `$1+'` error | ✅ | ✅ | ✅ | ✅ | ✅ |
| PowerShell 7.6 | ✅ | ✅ True | ✅ False | ✅ red error, False | ✅ "response ended prematurely", nothing ran | ✅ |
| `cmd.exe` | ✅ `'${1+'}' is not recognized`, nothing ran | | | | | ✅ |

- On both runners Git Bash is on `PATH` (`C:\Program Files\Git\bin\bash.exe`), and the Bash half never started.
- An answer stream that ends at the question (EOF) reads as "no" in Windows PowerShell 5.1 and PowerShell 7.

## Not verified yet

These need a person's own systems:

- Windows PowerShell 5.1 on stock Windows 11, without WSL, Git or Python, with
  PSReadLine pasting and Ctrl+C in a real console;
- Windows Terminal and conhost pasting of the whole line (quotes, `#`);
- Bash and Zsh inside WSL;
- macOS under Rosetta.

To test, paste this line, which runs only the printing scripts from this
branch:

```
${1+'}; irm https://raw.githubusercontent.com/Hype-Cloud/sexy-shell-config/research/universal-command/poc/universal-command/detect.ps1 | iex #'}; bash -c "$(curl -fsSL https://raw.githubusercontent.com/Hype-Cloud/sexy-shell-config/research/universal-command/poc/universal-command/detect.sh)"
```

## Recommendation

- **Technically, a single command works.** On Linux, macOS and Windows
  (x64 and ARM64), the same line dispatches correctly in every tested shell.
  Prompts, exit statuses, Ctrl+C, failed and cut-off downloads behave
  safely, and the wrong installer never starts, even with Git Bash on
  `PATH`. `cmd.exe` runs nothing.
- **Still, do not replace the documented command yet.** It is not a v1.2.0
  blocker.
  - `get.ps1` (#6, draft #36) has to be released first.
  - A real Windows 11 console paste (PSReadLine, Windows Terminal) has to be
    checked once by a person.
  - The maintainer has to accept the `${1+'` … `#'}` frame as readable
    enough. Under StrictMode it prints one cosmetic red error first.
- **Until then, keep two simple entry points:**
  - today's `bash -c "$(curl -fsSL …/get.sh)"`;
  - `irm …/get.ps1 | iex` once #6 exists.
- **Independently of #7**, the `|| echo exit 1` fix for download errors could
  also apply to today's command. It is a separate decision and is not part of
  v1.1.0.
