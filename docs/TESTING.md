# How v1.0.0 was tested

[← Back to the README](../README.md)

SSC includes automated regression tests and has also been tested by hand on
real Macs, in Ubuntu containers and under WSL2. This page lists exactly what
was tested and how, so nobody has to guess. Practical tests used release
candidates of v1.0.0; later changes before the release were covered by the
automated tests. The detailed record is in
[issue #3](https://github.com/Hype-Cloud/sexy-shell-config/issues/3).

To help test a later pre-release, see [Testing a pre-release](BETA_TESTING.md).

## v1.2.0 integration candidate (2026-12-09)

Use [TEST_CANDIDATE.md](TEST_CANDIDATE.md) for the single verified artifact,
checksum commands, physical test matrix and version limitations. Historical
v1.0.0 results below are not evidence that the v1.2.0 hardware gates passed.
Current automated evidence is in HANDOFF.md and #72. #107/#108 need physical
retests; #111 also needs incident review and explicit maintainer sign-off.

The Windows integration workflow (`tests/windows/Test-WslIntegration.ps1`,
`Test-NativePowerShell.ps1`) runs the test launcher from a folder named
`SSC zkouška Jiří's build`, with a relative path from Windows PowerShell 5.1
and an absolute one from PowerShell 7, and the native job with `TEMP` in such
a folder (#108). Pester covers the same names with relative paths, the
environment the launcher puts back, and one WSL target failing while the next
runs.

## macOS on Apple Silicon (primary platform)

**Tested by hand on real Macs**

- A clean MacBook Air M4 with macOS 26.1 and 27, without Apple's Command Line
  Tools (earlier release candidates): installing Homebrew from its signed
  package, the full SSC installation without the Command Line Tools, the
  terminal fonts and iTerm2 profile, the aliases, `tips`, startup controls and
  `ssc-restore`, and installing the Command Line Tools through Apple's update
  service.
- A MacBook Pro M3 Pro with macOS 27.2.1, with Homebrew, the Command Line Tools
  and an existing Zsh configuration (later release candidates): first
  installation with a backup, update, reinstallation, and the final look of
  the installer.

**Covered by automated tests only (simulated)**

- The final order on a clean Mac, where one password covers both Homebrew and
  the Command Line Tools. Earlier builds tested by hand asked for it twice.
- The Command Line Tools error, skip and fallback paths: no package offered, a
  timeout, S or Ctrl+C, a failed installation, and Apple's installation window
  as a fallback.
- Refusing a Homebrew package with a wrong signature, and non-interactive runs.

No further test on a clean Mac is planned for v1.0.0.

## Ubuntu (x86-64)

- A full installation on Ubuntu 24.04 in clean Docker containers, as a normal
  user with `sudo`, starting without Python and `tzdata`: once without a time
  zone and once with one already chosen, which the installation kept. Global
  system configuration was compared before and after and did not change.
  This is a Linux test, not a WSL test.
- The Linux system overview layout was checked with Fastfetch 2.71.0 (Ubuntu
  24.04) and 2.57.1 (Ubuntu 26.04).

## Ubuntu under WSL2 (x86-64)

- Tested by hand on Ubuntu 26.04.1 under WSL2, over SSH (release candidates
  rc11 and rc12): installation, the new shell, `tips`, `aliases`,
  `ssc-restore`, and the system overview showing only the system disk.
- Not verified: opening files and websites in Windows (`o`, `browse`) and the
  font setup in Windows Terminal.

## First run of a new WSL distribution (issue #93, Windows installer)

Seamless means: one Windows command, no Linux command typed, and the first
ordinary session after it is SSC's Zsh as the new account. Only the
distribution's own account prompts (user name, password) and `sudo` remain.

| Distribution (WSL catalog name) | Image tested | Seamless path | Evidence so far |
| --- | --- | --- | --- |
| Ubuntu (`Ubuntu`, 26.04.1) | `ubuntu-26.04.1-wsl-amd64.wsl`, SHA-256 as in Microsoft's catalog | Yes | Official image in a chroot (2026-12-07): preparation as root, Ubuntu's own `wsl-setup`, the handoff, `get.ps1`'s Linux command as the new account, adoption, Zsh as login shell once, restore of Bash. Real WSL2: windows-integration workflow passed (Ubuntu and Debian, `powershell.exe` and `pwsh`, before the retry and restore changes). |
| Ubuntu 24.04 (`Ubuntu-24.04`, 24.04.5) | `ubuntu-24.04.5-wsl-amd64.wsl`, SHA-256 as in Microsoft's catalog | Yes | As for Ubuntu 26.04, all checks pass in a chroot. Not run under real WSL2 (the workflow installs `Ubuntu` and `Debian`). |
| Debian (`Debian`, 13) | `Debian_WSL_AMD64_v1.26.0.0.wsl`, SHA-256 as in Microsoft's catalog | Yes | As for Ubuntu, with Debian's own `oobe.sh`; all checks pass. |
| Ubuntu 22.04 (`Ubuntu-22.04`, 22.04.5) | `ubuntu-22.04.5-wsl-amd64.wsl` | No: SSC does not support 22.04 | The first run itself works (preparation, Ubuntu's setup, handoff, adoption), but SSC's installer stops (no `eza` package), so SSC leaves the login shell as it was. Not a supported version. |
| Arch Linux | Deferred to v1.4.0 (#39) | No | Refused as not Ubuntu or Debian. |
| ARM64 images | Not tested | Same code path | Not verified (Windows on ARM, #6 follow-up). |

The chroot runs use the real images and their own first-run scripts, but not
WSL itself: when WSL starts the first-run setup, the registry values it sets
and `WSLENV` come from WSL's source (commit `b2145a3`) and from the real-WSL2
CI run. Not verified on a physical Windows computer yet. Details and exact
commands: [research/wsl-first-run](../research/wsl-first-run/README.md).

Still to test on a physical Windows PC (x64), each with Ubuntu and Debian:

1. From no WSL: `get.ps1`, the restart, then the distribution's own account
   setup. `get.ps1` continues by itself; the summary names the login shell;
   Windows Terminal's profile and a plain `wsl` open SSC's Zsh.
2. Interruptions, each followed by running `get.ps1` again: closing the
   window during the account setup (offered again as "not set up yet"),
   after the account exists but before SSC is installed, and after SSC is
   installed but before the login shell is set. Each time the next run
   finishes it, and no `00-ssc-first-run-*.sh` is left in `/etc/profile.d`.
3. Two `get.ps1` windows on the same new distribution at once: neither
   removes the other's handoff.
4. A restore through `get.ps1` (option 2 in Linux) gives Bash back; after
   `chsh -s /usr/bin/fish` first, it is left alone; a later install does not
   set Zsh again.
5. An account that existed before (a distribution set up by hand): its login
   shell is never changed.
6. A non-English Windows display language: the same flow.

## Windows setups and the default Terminal profile (issue #6)

Automated: Pester (simulated) for the three setup answers, the JSONC scan of
`settings.json` (comments, strings, nested keys, duplicates), setting the
default with a backup and record, the way by hand when there are no or
several Terminals, and `-Restore` (back, kept after a user change, dry run).
The hosted WSL2 and native runs pass `-Distribution` or `-PowerShell`, so
they skip the question; neither runner has Windows Terminal.

Still to test on a physical Windows PC, with Windows Terminal installed:

1. Each setup with and without WSL distributions: PowerShell only leaves WSL
   untouched (no `wsl.exe` started); Zsh only leaves `$PROFILE` unchanged;
   both configure PowerShell first and keep it when WSL is declined, needs a
   restart or fails.
2. After a yes to the default profile, a new Windows Terminal window and tab
   open SSC's Zsh in the chosen distribution (this also checks that the
   Terminal keeps the GUID in SSC's fragment); PowerShell is still in the
   dropdown. A no keeps the old default. Several distributions: the chosen
   one.
3. `-Restore` sets the earlier default back; after changing the default in
   the Terminal's settings, it is kept.
4. Adding the other environment later by running `get.ps1` again.

## PowerShell tips, the overview's width and the Windows prompt (issue #94)

Automated:

- Pester on Linux, macOS and Windows: the startup tip (shown once, `tips
  off` / `on` kept apart from Zsh's setting, tips for missing tools or keys
  and for names you use left out, your own key bindings shown as bound, the
  footer at 30 to 120 columns, `NO_COLOR`, nothing without a terminal, one
  handler after `ssc reload`); the overview's layout (full from 120 columns
  and 30 rows, small logo beside or above, no logo only when neither fits,
  with a long CPU name) and without a terminal; the prompt rendered by Oh My Posh
  v33.4.2 (rounded start, pointed end, short paths for home, a project
  folder, `C:\Windows\System32`, `C:\`, another drive, Linux paths, a narrow
  window; on the right the exit code and a duration from 3 seconds, and no
  clock, #109).
- Python: Zsh's layout for each width, for the greeting and `status`, read
  again in the same shell; `tests/startup_check.py` on real terminals at
  120, 90 and 70 columns and after narrowing the window.
- CI prints the PowerShell profile's load and startup-tip times next to the
  previous commit's (`tests/powershell/Measure-Startup.ps1`).

Still to test on a physical Windows PC, in Windows Terminal:

1. Prompt: open **SSC - PowerShell 7**; it starts in your home folder (`~`).
   The prompt has a rounded start, the **PS** segment, rounded joins and a
   pointed end after the folder, with an empty line above it after a
   command's output. Then `cd ~\Documents`, a project folder in a Git
   repository (the pointed end follows the branch), `cd C:\Windows\System32`
   (shows `C:\…\System32`), `cd C:\`, and another drive such as `D:\`.
   `pwd` shows the full path each time.
2. Narrow the window to about 60 and 40 columns: the prompt stays on one
   line and short, and nothing is cut off at the right.
3. Overview: `status` maximized, at half and three-quarter width and in a
   short window: the large logo only at 120 columns and 30 rows or more,
   otherwise the small logo beside the information, else above it, and no
   logo only when neither fits; no line wraps. Note columns x rows. The same in WSL's Zsh
   (`status` and a new tab). Narrow the window, then `status` again.
4. Startup tip: a new tab shows the overview, an empty line, one tip and its
   footer, then an empty line and the prompt. `tips off` (no tip in the next
   tab, Zsh's tip in WSL unchanged), `tips on`. With `$env:NO_COLOR = 1`,
   `ssc reload` shows no colors. A key bound with `Set-PSReadLineKeyHandler`
   in `profile.local.ps1` shows as bound in `tips`.
5. Installer wording: the profile names **SSC - PowerShell 7** and
   **SSC - Ubuntu**; an existing *Sexy Shell Config - …* profile is renamed
   when you run SSC again. The last lines name the profile to choose and a
   restore command that works when pasted into PowerShell.

## Virtualization off: UEFI guidance and restart (issues #89 and #90)

Automated: Pester (simulated) for the virtualization state (enabled,
disabled, unknown), the identity from the BIOS registry values (a PC from a
manufacturer, a custom build with placeholder system fields, placeholders
only, a missing key, a virtual machine), the entry-key hints, the search
link's encoding, both confirmations, dry run, a session without a person,
no UEFI, a failed or refused `shutdown.exe /r /fw /t 0`, a declined
administrator prompt, a continuation that cannot be registered, an earlier
continuation put back, and the check after the restart (no second offer).
No hosted runner has virtualization off, UEFI to enter, or a restart.

Still to test on a physical UEFI Windows PC with virtualization off (none of
it is done):

1. The guidance names the PC or motherboard correctly; the hint and the
   search link fit it. Record the BIOS registry values and the model.
2. Both confirmations, each declined once: nothing restarts, no RunOnce value.
3. Both yes, as a standard user and as an administrator without elevation:
   does `shutdown.exe /r /fw /t 0` need administrator rights? The PC
   restarts into UEFI; open apps can still stop it.
4. After enabling virtualization and signing in: the continuation opens a
   visible console, says virtualization is on, and continues the WSL part
   with the same release and distribution; PowerShell 7 is not set up again.
   Also with a standard account (Microsoft documents cases where its RunOnce
   does not run) and without network at sign-in.
5. Signing in with virtualization still off: SSC says so, stops, and offers
   no second restart; the next run asks again.
6. A PC whose firmware refuses the request: the message, and the earlier
   pending continuation (if any) still in place.
7. Windows on ARM: whether the firmware has a virtualization setting at all.

## Debian (x86-64)

- Supported and covered by the automated tests of the APT installation path.
- Not practically validated for v1.0.0. The Linux overview layout was not
  checked with Debian 13's Fastfetch, because the Debian package archive was
  not reachable from the test environment.

## Linux without Zsh (issue #17, after v1.0.0)

Checked in December 2026 on the code after v1.0.0, in clean Docker containers
(x86-64) that had neither Zsh nor, unless stated, Python:

- **Ubuntu 24.04 and 26.04, a normal user with `sudo` and Bash as login
  shell** (`./install.sh install --yes` from a checkout): APT installed Zsh
  with the other packages, the installation succeeded and ended with
  `exec zsh -l`, and the new Zsh loaded Powerlevel10k. The login shell stayed
  `/bin/bash`: SSC never changes it. After `restore`, Zsh stayed installed and
  was left out of the suggested removal commands.
- **The published one-line installer** (`get.sh` of v1.0.0) on Ubuntu 24.04
  with only `curl`: it installed Python with APT after asking, then Zsh and
  the rest, and ended with `exec zsh -l`.
- **Failures:** without `sudo` rights, and with no APT source that has Zsh,
  the installation stopped with an error and exit status 1. It did not
  report success, and `~/.zshrc` stayed as it was.
- **Zsh already installed:** it was not installed again and not recorded as
  installed by SSC.
- The automated CI installs on clean `ubuntu:24.04`, `ubuntu:26.04` and
  `debian:13` containers as root, starting from Bash without Zsh.

Not checked here: Debian 13 by hand (its package archive was not reachable
from the test environment), WSL2 on Windows, cancelling at the `sudo`
password prompt, and APT failing halfway through on a real network.

## Ubuntu and Debian on ARM64 (issue #38)

- The automated CI installs, starts and restores SSC in clean `ubuntu:24.04`,
  `ubuntu:26.04` and `debian:13` containers on native ARM64 runners, as on
  x86-64, and checks that the container is not emulated. On Ubuntu 24.04 this
  installs the official ARM64 Fastfetch package, verified by its checksum.
- Not tested: real ARM64 computers by hand, and WSL2 on Windows on ARM.

## Not supported

Intel Macs and 32-bit systems. Other Linux distributions than Ubuntu and
Debian are not supported.

## Known limitations

Accepted on purpose; each names where it is decided. What still needs a
test is in the sections above, and open defects are in the issues.

- Ubuntu 22.04 in WSL: its first run works, but SSC's installer stops (no
  `eza` package), so the login shell stays Bash. Supported: Ubuntu 24.04
  and 26.04, Debian 13 (#93).
- Arch Linux: v1.4.0 (#39).
- Windows: `ssc shell zsh` goes from PowerShell to SSC's Zsh in WSL, and
  `exit` comes back. There is no `ssc shell pwsh` from WSL back to Windows
  (#96: no reliable return path across the boundary).
- Windows: gsudo is not installed for you until #67's checks on real
  Windows are done. `admin` (Windows' own RunAs) works without it, and a
  `gsudo.exe` you installed stays usable (#94).
- Windows: update needs online release assets. Restore/default-shell use
  the exact installed release's verified local recovery copy offline;
  legacy/missing/corrupt copies require the same release online (#107).
- Windows: Fastfetch uses the system disk; width selects the full/compact/no-logo
  layout. Physical visual checks remain in TEST_CANDIDATE.md (#109).

## Automated tests

The local regression suite (`python3 -m unittest discover -s tests`) and
ShellCheck run before commits. Current CI evidence and exact commits are
recorded in HANDOFF.md and #72; pending hardware results are never inferred
from those jobs. See
[Development](DEVELOPMENT.md).

If something does not work on your computer, please
[open an issue](https://github.com/Hype-Cloud/sexy-shell-config/issues).

### WSL default-shell bridge retest (#94)

On the exact candidate, from SSC Zsh in each supported initialized WSL distro,
run `ssc default-shell`, `ssc default-shell pwsh`, and
`ssc default-shell zsh DISTRIBUTION`. Reopen a Terminal tab and verify the
actual engine and distro, then test `ssc default-shell restore` and later
user edits. Linux pwsh must be unnecessary. Check disabled interop and a
missing or checksum-mismatched local Windows recovery copy: actionable native
guidance, no download and no settings change. Keep `--login`, WSL's default
distro and SSC's switch preference separate. CI covers bridge dispatch and
local-byte refusal in isolation; physical Terminal behavior and independent
profile discovery are not established by those tests.

### Interpreting PowerShell startup attribution

`pwsh -NoProfile -File tests/powershell/Measure-Startup.ps1 -Runs 10`
prints a no-profile process floor, unchanged profile/component measurements,
then a separate instrumented scratch-copy phase pass. A baseline profile can
be supplied with `-Baseline PATH`. Each process and output-pipe wait is bounded;
failed or invalid samples fail the run. The first sample is not an OS-cache
cold-start claim. Phase timings include instrumentation overhead and must not
be substituted for the normal results or summed into a claimed first prompt.
The script does not measure Windows Terminal creation, first visible frame,
actual interactive input readiness, PSReadLine's normal host lifecycle, or WSL
boot. Those require the existing physical/native terminal retests. Keep exact
source, runtime versions and hosted versus physical evidence distinct.
