# Development handoff: the Windows installer

The state of the Windows installer work, for whoever continues it: a later
session or another contributor. Update it at every checkpoint (a pushed
commit, a decision, a test result). Facts about how things work belong in
the linked documents; this file says where the work stands.

Last updated: 2026-12-07.

## Branches and pull requests

The stack, oldest first. Each PR targets the one before it.

| PR | Branch | Base | State | What |
| --- | --- | --- | --- | --- |
| #62 | `release/v1.2.0-prep` | `main` | open | v1.2.0 integration candidate |
| #87 | `release/windows-beta` | `release/v1.2.0-prep` | draft | Windows publishing (`get.ps1` in the release) |
| (new) | `claude/sharp-ride-ruwi1i` | `release/windows-beta` | draft | #93: first run of a new WSL distribution |
| #91 | (its own) | | open, head `fad2f4f`, 12 CI jobs green | PowerShell parity. **Leave untouched**: the maintainer tests it on Apple Silicon |

v1.2.0 is paused. Nothing is merged, tagged or released from this work.

## Done

**#93, first run of a new WSL distribution** (on `claude/sharp-ride-ruwi1i`):

- `wsl/first-run.sh` (POSIX sh, run as root by `get.ps1` through
  `wsl --user root --exec sh -s`): `prepare` checks for Ubuntu or Debian,
  installs curl and CA certificates when missing, and writes a token-scoped,
  one-shot `/etc/profile.d` handoff. `finish` removes it. `login-shell` makes
  Zsh the login shell of the account SSC watched being created.
- `get.ps1`: offers a first run only where WSL's `RunOOBE` is still 1. It
  prepares as root, runs the vendor's own OOBE unchanged (`wsl -d NAME`, with
  the token in `WSLENV`), always runs `finish`, and installs SSC as the new
  account. It then changes the login shell. The Terminal fragment starts
  `zsh -l`.
- The installer reads no prompt text: it acts on registry values, exit
  codes, `os-release` and UIDs, so a reworded or translated OOBE changes
  nothing.
- Tests:
  - `tests/test_first_run.py` (fake root, real shells)
  - Pester in `get.Tests.ps1` and `native.Tests.ps1` (simulated WSL)
  - `Test-WslIntegration.ps1` steps for the real WSL2 workflow
  - `tests/test_pty_driver.py` for the bounded research harness
- Test harnesses are bounded: `research/wsl-first-run/tools/pty_driver.py`
  and `tests/windows/ConsoleDriver.psm1`. Each has total, per-step or idle
  limits, names the prompt it waited for and the last line when it stops,
  and kills the process group or tree. Direct `wsl.exe` calls in the
  integration script are bounded too.
- Docs: architecture diagram and rows, INSTALLATION, ARCHITECTURE, TESTING
  matrix, CHANGELOG, and
  [research/wsl-first-run/README.md](../research/wsl-first-run/README.md),
  which holds the sources, experiments and decisions.

## Verification, by kind

- **Source review**: WSL's OOBE and `DefaultUid` handling (microsoft/WSL
  `b2145a3`), Ubuntu's `wsl-setup`, Debian's `oobe.sh`. Details and line
  references are in the research README.
- **Automated, here**:
  - `tests/test_first_run.py` and `tests/test_pty_driver.py` pass.
  - The full suite fails exactly the same 68 tests as the base commit (this
    container has no Zsh), so nothing regressed.
  - `shellcheck` is clean, and the PowerShell files are ASCII-only.
  - Pester was not run here (no PowerShell 7 in the container); the
    `ci.yml` windows job runs it.
- **Chroot (official images, not WSL)**: the whole sequence passes on the
  official Ubuntu 26.04.1 and Debian 13 `.wsl` images:
  1. `prepare` as root
  2. the vendor OOBE, answered for a throwaway account
  3. the handoff
  4. `get.ps1`'s exact Linux command
  5. `login-shell`
  6. the ordinary login session as SSC Zsh

  It passed twice, the second time on freshly extracted images with the
  bounded harness.
- **Real WSL2 (hosted runner)**: not run yet. It needs the
  `windows-integration` label on the draft PR.
- **Physical hardware**: not run. See below.

## Maintainer decisions

- Taken (task brief): no custom images or forks; Arch deferred to v1.4.0
  (#39); no password automation (#93); Fedora and openSUSE parity not
  required; #91 left alone; no merges or releases.
- **Needs confirmation:** SSC otherwise never changes a login shell. This
  work makes one exception: the account SSC watched being created in a
  distribution SSC installed. Only Bash or sh is replaced, and the change is
  reversible with `chsh -s /bin/bash`. It is needed so that the first
  ordinary terminal after the install is SSC Zsh (#93's goal). It is flagged
  in the draft PR.

## Manual tests still required (a real Windows PC)

From [docs/TESTING.md](TESTING.md), "First run of a new WSL distribution":

1. On a PC without WSL: run `get.ps1`, choose Ubuntu, and complete the
   restart. Create the account in Ubuntu's own setup, then confirm that
   `get.ps1` continues by itself, without `exit` or a second installer.
2. Repeat with Debian.
3. Afterwards, Windows Terminal's Ubuntu or Debian profile and plain `wsl`
   both open SSC Zsh as the account.
4. Cancel the account setup (Ctrl+C), then run `get.ps1` again. Expect no
   leftover handoff file and the first run offered again.
5. A non-English Windows display language: the flow is the same.

## Next steps

1. Open the draft PR for #93 (base `release/windows-beta`) and add the
   `windows-integration` label. Read the Pester and real-WSL2 results, then
   fix any failures.
2. #6: the three setup choices (Zsh + PowerShell recommended, PowerShell
   only, Zsh only). PowerShell is configured first and kept across WSL
   failures and restarts. Make SSC Zsh the default Windows Terminal profile
   only after success and explicit consent, with backup and restore. Use a
   branch stacked on this one; ask before creating another branch name.
3. #89 and #90: firmware guidance and restart recovery, reusing #92's
   research. Cover:
   - the virtualization state (enabled, disabled or unknown)
   - UEFI hints from the BIOS registry values
   - `shutdown /r /fw` after two confirmations
   - resuming after the firmware restart
4. Keep the #72 release gates; v1.2.0 stays paused.

## Links

- Issues: #6 (setup choices), #39 (Arch, v1.4.0), #72 (release gates),
  #89 and #90 (firmware, restart recovery), #92 (firmware research),
  #93 (first run).
- [research/wsl-first-run/README.md](../research/wsl-first-run/README.md),
  [docs/TESTING.md](TESTING.md),
  [docs/architecture/platform-and-dependencies.md](architecture/platform-and-dependencies.md),
  [tests/windows/README.md](../tests/windows/README.md).
