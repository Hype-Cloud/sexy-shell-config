# Windows tests (issues #6 and #38)

`get.ps1` is tested on GitHub-hosted Windows runners: free standard runners
only, no paid or self-hosted machines. The tests never change `get.ps1` to
make it testable; they run the same file a release would ship.

| What | Kind | Where | When |
| --- | --- | --- | --- |
| Parse, ASCII only, no `exit` | static | `tests/check_powershell.ps1` (macOS job) | every push |
| Dry runs change nothing (RunOnce, record) | **real**, Windows Server 2025, PowerShell 5.1 and 7 | `ci.yml` windows job | every push |
| Restart and RunOnce continuation, refused UAC prompt, missing virtualization, declined questions, failed and retried distribution installs, Terminal fragment and `-Restore` details | **simulated** (Pester 5 mocks), PowerShell 5.1 and 7 | `get.Tests.ps1` in the `ci.yml` windows job | every push |
| Answers to the list of environments (shared cases in `tests/selection_cases.json`), WinGet commands and missing or declined WinGet, failed packages, native architecture from program headers, PATH merging, the profile block (encodings, `using`, `param`, syntax errors) and `-Restore` of the PowerShell 7 parts | **simulated** (Pester 5 mocks), PowerShell 5.1 and 7 | `native.Tests.ps1` in the `ci.yml` windows job | every push |
| Ownership (audit SSC-A02): an existing or user-edited fragment, a font registry value already there or changed, an interrupted font copy, a record that cannot be saved or read, denied removal, record entries outside SSC's folders | **simulated** (Pester 5, test folders and a test registry key) | `get.Tests.ps1` | every push |
| First run of a new distribution (#93): preparation as root before the account exists, the token passed through `WSLENV`, the handoff removed also after a failed or canceled setup, unsupported systems stopped before the setup, Zsh as login shell only for the account SSC set up | **simulated** (Pester 5 mocks), PowerShell 5.1 and 7 | `get.Tests.ps1`, `native.Tests.ps1` | every push |
| `wsl/first-run.sh` against a fake root: handoff written and removed, foreign files kept, token checks, Ubuntu/Debian only, login shell rules; the handoff in real shells, as a user and as root | **real** shell, fake root | `tests/test_first_run.py` in `ci.yml` | every push |
| The research harnesses' pty driver: prompts answered in any order; a prompt that never matches, a program that keeps printing and endless defaults all end within their bounds, with the reason and the last line, and no process left | **real** pty | `tests/test_pty_driver.py` in `ci.yml` | every push |
| WSL2 install of Ubuntu and Debian, first-run non-root user without typing `exit` (the handoff ends the shell), Zsh as login shell and in a plain `wsl` session, the handoff file removed, `get.ps1` to `get.sh` handoff with this commit's build, packages, Zsh and the Fastfetch greeting, fonts, Terminal fragment, a second install, a cancel on the installed distribution with a space in `TMPDIR` (audit SSC-A05), restore in Linux, `get.ps1 -Restore` | **real**, Windows Server 2025 with WSL 2, PowerShell 5.1 and 7 | `Test-WslIntegration.ps1` in `windows-integration.yml` | by hand, or while a PR has the `windows-integration` label |
| Multiline paste (#110): the whole text written into a real console's input at once, as Windows Terminal pastes, in stock `pwsh` with PSReadLine and with SSC's candidate Enter handler; prints whether each line ran on its own | **real** console, diagnostic (does not fail the job) | `Test-Paste.ps1` in `windows-integration.yml` | as above |
| PowerShell 7 on Windows: `get.ps1 -PowerShell -WithTools` installs the missing tools and the optional ones (jq, ripgrep, fd, bat, lazygit) with real WinGet, each a native build, a new `pwsh` loads SSC with Oh My Posh, a second run, `-Restore` | **real**, Windows Server 2025 (x64) and `windows-11-arm` (ARM64), launched from PowerShell 5.1 | `Test-NativePowerShell.ps1` in `windows-integration.yml` | as above |

## How the real tests work

The Pester tests set `SSC_TEST_SANDBOX`: a call that reaches `get.ps1`'s
`Invoke-NativeConsole` without a mock throws instead of running WinGet or WSL.
`Test-NativePowerShell.ps1` and `Test-WslIntegration.ps1` install for real
and stop unless `GITHUB_ACTIONS` is `true` (a disposable hosted runner).

- **WSL2, not WSL1.** The runner image has WSL 2 with a hypervisor (see
  [actions/runner-images#10563](https://github.com/actions/runner-images/issues/10563)).
  The test checks `wsl --list --verbose` (version 2), the kernel
  (`microsoft-standard-WSL2`) and the default user in WSL's registry. No setup
  action is needed: the point is that `get.ps1` itself installs the
  distribution with `wsl --install --distribution NAME --no-launch`.
  [Vampire/setup-wsl](https://github.com/Vampire/setup-wsl) and Canonical's
  [Ubuntu WSL actions](https://ubuntu.com/wsl/docs/latest/reference/actions/)
  were evaluated: both install distributions for the workflow, which would
  skip the code under test, so neither is used.
- **A real console.** `get.ps1` and `get.sh` read a console, not a pipe
  (`Read-Host`, `/dev/tty`). `ConsoleDriver.psm1` starts `get.ps1` in its own
  console, reads the screen and types answers like a person, including the
  distribution's first-run user name and password (of a throwaway test
  account on the runner) and `sudo` prompts. It never waits without a
  bound: a total, a per-step and an idle limit end a session whose screen
  shows a question no step expects, with the step it waited for and the last
  screen line in the error, and the whole process tree is ended
  (`taskkill /T`), also when a check throws. The script's direct `wsl.exe`
  calls are bounded the same way. Only these tests know the vendors' prompt
  texts; `get.ps1` reads none of them.
- **The build under test.** The workflow builds `ssc-v0.0.0.tar.gz`, `get.sh`
  and `get.ps1` the way the release workflow does. The `v0.0.0` release is not
  published, so `Start-GetPs1.ps1` serves those three files in place of their
  GitHub URLs (a PowerShell function on Windows, a curl function through
  `BASH_ENV` in WSL). `get.ps1` and `get.sh` still check their SHA-256 as in
  a release; everything else (Microsoft's WSL catalog, APT, Git, Fastfetch)
  comes from the network.

## Not covered by any CI test

- A real restart and the continuation running at sign-in (simulated only).
- `wsl --install --no-distribution` on a Windows without WSL, and its UAC
  prompt: hosted runners already have WSL (simulated only).
- A PC whose virtualization is off, and the restart into UEFI with its
  continuation (simulated only; see TESTING.md, issues #89 and #90).
- Windows Terminal loading the fragment: the runner has no Windows Terminal;
  the test checks the file, the font files and registry values, and the
  record.
- Windows 10 and Windows 11 Home or Pro, other locales, proxies and VPNs.
- Ctrl+C during the Linux installer (`get.sh`'s own tests cover cancellation
  on Linux).
