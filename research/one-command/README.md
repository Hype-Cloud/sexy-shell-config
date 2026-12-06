# One command on every platform: research (issue #7)

Status: **research and proof of concept**. The documented installation command
and the existing installers are unchanged. Nothing here ships in a release.

## Question

Can one identical copy-paste command install SSC from stock macOS Zsh and
Bash 3.2, Linux and WSL Bash and Zsh, Windows PowerShell 5.1 and
PowerShell 7, while staying short, readable and auditable?

## What the shells share, and what they do not

| | macOS / Linux / WSL (Bash, Zsh) | Windows PowerShell 5.1 | PowerShell 7 on Windows |
| --- | --- | --- | --- |
| `curl` | curl | **alias of `Invoke-WebRequest`**: `-fsSL` is an error | `curl.exe` (alias removed) |
| Run downloaded text | `sh`, `bash`, `bash -c "$(…)"` | `Invoke-Expression` (`iex`) | `iex` |
| `sh` / `bash` | yes | no (`bash.exe` only with WSL, and it runs Linux) | no |
| `&&`, `\|\|` | yes | **parse error** (5.1 has no chain operators) | yes |
| `$(…)` | command substitution | subexpression (runs PowerShell) | subexpression |
| `exit` in piped code | ends the script | **closes the user's window** under `irm \| iex` | same |

A parse error stops a whole line before any part of it runs, in both
languages. So one line has to be valid Bash *and* valid PowerShell 5.1, and
then run a different program in each.

## Candidates

1. `curl -fsSL URL | sh`: Bash and Zsh only. PowerShell 5.1 fails on `-fsSL`;
   PowerShell 7 downloads, then finds no `sh`.
2. `irm URL | iex; curl -fsSL URL | sh`: valid in both, but each shell prints
   a "command not found" error for the other half first, and an `exit` in
   the PowerShell half closes the window. Noisy and fragile.
3. Polyglot lines (in the spirit of PolyShell): Bash and PowerShell comment
   and quoting rules can be played against each other so each skips the
   other's half. This works only through tricks a reader cannot verify at a
   glance, which is exactly what makes a command look suspicious, and it
   breaks the acceptance criterion "short, readable and auditable; no
   obfuscation".
4. A landing page that detects the visitor's system in the browser and
   shows the right command (as rustup.rs and bun.sh do). One URL to remember,
   two plain commands underneath. Needs a site; out of scope here.

## Recommendation

Keep **two plain entry points**, each the convention its users already know,
and make them easy to audit instead of clever:

```sh
# macOS, Linux, WSL (unchanged)
bash -c "$(curl -fsSL https://github.com/Hype-Cloud/sexy-shell-config/releases/latest/download/get.sh)"
```

```powershell
# Windows PowerShell 5.1 or 7 (draft, issue #6)
irm https://github.com/Hype-Cloud/sexy-shell-config/releases/latest/download/get.ps1 | iex
```

What makes them trustworthy rather than "sus":

- The URL is the project's own GitHub release, not a shortener or a
  third-party host, and the version is pinned inside the file.
- No obfuscation, no encoded payload, no `-ExecutionPolicy Bypass`, no
  hidden window, no elevation. `irm | iex` does not run a script file, so
  the execution policy is not involved; it is not bypassed either.
- Every download is pinned by SHA-256: `get.ps1` pins `get.sh`, which pins the
  release archive. Both are listed in the release's `SHA256SUMS`.
- Both can be reviewed before anything runs, and `get.ps1 -DryRun` prints
  the exact Linux command it would run and where, then stops.

## Proof of concept

`detect.sh` (any POSIX shell) and `detect.ps1` (PowerShell 5.1 and 7) print
the shell, operating system, native architecture, the intended installer URL
and whether SSC supports the system. They download and change nothing.

```sh
sh research/one-command/detect.sh
```

```powershell
powershell -NoProfile -File research\one-command\detect.ps1   # or pwsh
```

Findings so far:

- Zsh reserves `status` (read-only, like `$?`): a POSIX script that sets it
  fails in Zsh only. The PoC uses `support`.
- A Mac shell under Rosetta reports `x86_64`; `sysctl hw.optional.arm64`
  gives the native answer (get.sh already restarts itself natively).
- Windows under x64 emulation on ARM64 reports `AMD64` in the process
  environment; the registry's `Session Manager\Environment` keeps the native
  `ARM64`. A 32-bit PowerShell sees `PROCESSOR_ARCHITEW6432`, and reaches
  `wsl.exe` only through `Sysnative`.
- `wsl.exe --list` prints UTF-16 unless `WSL_UTF8=1` (newer WSL); its header
  is localized, so rows are matched by shape.
- Windows PowerShell 5.1 does not escape double quotes in arguments to native
  programs: the command `get.ps1` hands to `wsl.exe` contains no quotes at
  all, which also keeps the `-DryRun` line copy-pasteable (found in review
  on Windows). Its checksum check was tested in Bash with a matching and a
  wrong SHA-256: a mismatch stops before `get.sh` runs, and `get.sh`'s exit
  code comes back.

### Test matrix

| Environment | `detect.sh` | `detect.ps1` | `get.ps1 -DryRun` |
| --- | --- | --- | --- |
| macOS 27, Bash 3.2 / Zsh 5.9 / dash | ✅ | | |
| macOS, Bash under Rosetta | ✅ native arm64 reported | | |
| macOS, PowerShell 7 (CI) | ✅ | ✅ | ✅ stops: not Windows |
| WSL2 Ubuntu, Bash / Zsh | pending | | |
| Windows 11, PowerShell 5.1 | | pending (needs the user's go-ahead in the Windows session) | pending; static review passed |
| Windows 11, PowerShell 7 | | not installed on the test PC | |
| Windows 11 without WSL | | pending | pending |
| Windows Server 2025 (CI), PowerShell 5.1 and 7 | | | dry runs change nothing; full WSL2 install in [Windows tests](../../tests/windows/README.md) |
| Windows 11 on ARM (CI) | | | refused, nothing changed |
| Windows on ARM | | not available | |

## `get.ps1` (draft for issue #6)

The Windows bootstrap. It prepares Windows and hands over to `get.sh`, which
stays the only code that configures Zsh; see the flow in
[Platform detection and dependencies](../../docs/architecture/platform-and-dependencies.md#windows-bootstrap-draft-issue-6).

1. Stops with a clear message on ARM64 (follow-up in #6) and 32-bit Windows.
2. Without WSL: warns if hardware virtualization looks off, asks, runs
   `wsl --install --no-distribution` (which asks for administrator rights
   itself), offers one automatic continuation after the next sign-in and a
   restart.
3. Lists WSL2 Ubuntu and Debian distributions, including installed ones
   never opened (detected from the registry without starting them), and
   offers to install Ubuntu or Debian. WSL1 and other systems are shown and
   left alone.
4. A new or never-opened distribution is opened once so the user creates the
   Linux user; a missing `curl` is installed with apt after a yes.
5. Inside the distribution, downloads the pinned `get.sh`, checks its SHA-256
   and runs it in the same console.
6. After a successful install, asks about the MesloLGS NF fonts (from the
   release archive, pinned by SHA-256) and a Windows Terminal profile
   fragment. `-Restore` removes exactly those.

### Adapted from Microsoft's WSL Comfort

[microsoft/WindowsDeveloperConfig](https://github.com/microsoft/WindowsDeveloperConfig/tree/e4921dde0704380e8a61eef367cf0347b192bbdb/src/wsl-comfort),
commit `e4921dde0704380e8a61eef367cf0347b192bbdb`, MIT. What SSC took and
what it changed is listed in [THIRD_PARTY_NOTICES.md](../../THIRD_PARTY_NOTICES.md);
the MIT notice is also at the end of `get.ps1`. Deliberately not taken:

- `-ExecutionPolicy Bypass` in the RunOnce launcher and the encoded command:
  SSC's resume command is plain text and runs the pinned `get.ps1` as a
  script block, the same way `irm | iex` does.
- `setup.ps1`'s child PowerShell with a process-scoped execution policy,
  signature checks of a script bundle and its manifest: SSC is one file
  plus the pinned `get.sh` and archive.
- Non-interactive defaults: every change to Windows needs a yes.
- Making the profile the Terminal default, its color scheme and its Zsh setup.

Also named as references for this issue: rgryta/PowerShell-WSLTools,
twpayne/chezmoi and llamasoft/polyshell (see the candidates above). No code
is taken from them.

The release workflow renders `get.ps1` only into the `v0.0.0` test build for
now, so no release carries it until the Windows path is tested on real
hardware and a maintainer decides to publish it.
