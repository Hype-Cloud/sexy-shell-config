# Research note: one install command for every shell (issue #7)

Status: **research note, no proof of concept run yet.** Not part of v1.1.0.
Written in December 2026. The current installation command stays unchanged.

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

The obstacles below are hypotheses to test, not results:

- **Downloading.**
  - In Windows PowerShell 5.1, `curl` is an alias of `Invoke-WebRequest`, so
    `curl -fsSL URL` fails to bind its parameters.
  - PowerShell 7 has no `curl` alias and finds `curl.exe`, which Windows 10
    1803+ ships.
  - So the same word means two different programs on stock Windows.
- **Executing.**
  - Unix shells pipe into `sh` or `bash`. PowerShell needs `iex` or `&`, and
    none of these exists in the other family.
  - A shared subexpression such as `$(...)` parses in both, but its result is
    run in different ways.
- **Quoting.** Single and double quotes, `;`, `&&` (PowerShell 7 only) and
  `|` behave differently, and Windows PowerShell 5.1 has no `&&`.
- **Safety.**
  - The issue rules out obfuscation and bypassing security policy, so tricks
    such as `-ExecutionPolicy Bypass` or encoded commands are out.
  - The command must stay short enough to read.

## Proposed proof of concept, when a test environment exists

As the issue asks:
- a standalone script that only **prints** the detected shell, OS, native
  architecture and the installer URL it would use;
- served from one URL;
- tried with one literal command in every shell of the matrix:
  - stock macOS Zsh and Bash 3.2;
  - Ubuntu Bash and Zsh, also in WSL;
  - Windows PowerShell 5.1 and PowerShell 7 on a Windows 11 without WSL.

Each candidate command is recorded with its exact output and exit code in
each shell. A Ctrl+C test and a failed download test are part of it. Nothing
is installed and nothing is changed on the host.

## Blocker in this session

The PoC needs PowerShell to test the Windows side. PowerShell was not
available here, and installing it into the test container was not permitted.
A PoC tested only in Bash and Zsh would prove nothing about the hard part, so
it is deferred instead of being written untested.

## Recommendation until then

- Keep two simple, auditable entry points:
  - today's `bash -c "$(curl -fsSL …/get.sh)"`;
  - `irm …/get.ps1 | iex` from #6 once it exists.
- Show them on OS tabs in the README, chosen by the reader.

This matches the issue's fallback: reliability and security come before a
single-command claim. Revisit when the PoC matrix above can be run on real
macOS and Windows systems.
