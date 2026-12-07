# Development handoff: the Windows installer

The state of the Windows installer work, for whoever continues it: a later
session or another contributor. Update it at every checkpoint (a pushed
commit, a decision, a test result). Facts about how things work belong in
the linked documents; this file says where the work stands.

Last updated: 2026-12-07 (overnight autonomous session).

## Branches and pull requests

The stack, oldest first. Each PR targets the one before it.

| PR | Branch | Base | State | What |
| --- | --- | --- | --- | --- |
| #62 | `release/v1.2.0-prep` | `main` | open | v1.2.0 integration candidate |
| #87 | `release/windows-beta` | `release/v1.2.0-prep` | draft | Windows publishing (`get.ps1` in the release) |
| #95 | `claude/sharp-ride-ruwi1i` | `release/windows-beta` | draft | #93: first run of a new WSL distribution |
| #98 | `claude/windows-setup-choices` | `claude/sharp-ride-ruwi1i` | draft | #6: three setups, opt-in default Terminal profile |
| #100 | `claude/windows-firmware` | `claude/windows-setup-choices` | draft | #89, #90: UEFI guidance, restart into UEFI and continuation |
| #102 | `claude/windows-scoped-restore` | `claude/windows-firmware` | draft | #94 (get.ps1 part): `-Restore -PowerShell` |
| #103 | `claude/pwsh-parity-94` | `feature/pwsh-parity-88` (#91, unchanged) | draft | #94 (profile part): `admin`, `myip`, `ec`, full name, live tips, ADMIN prompt |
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
- Retry and ownership (maintainer's completion list for #93): one
  root-owned state file in the distribution
  (`/var/lib/sexy-shell-config/wsl-first-run`) holds the accounts at
  `prepare`, the adopted account and the login-shell decision with the shell
  it replaced. `get.ps1` decides from it, not from its own run, so an
  interrupted first run is finished by the next run. The handoff is one file
  per run (`00-ssc-first-run-TOKEN.sh`); leftovers are swept once the account
  exists. A restore through `get.ps1` gives the earlier shell back unless it
  was changed since; `ssc restore` inside Linux says how. The summary has a
  "Login shell:" line.
- Test harnesses are bounded: `research/wsl-first-run/tools/pty_driver.py`
  and `tests/windows/ConsoleDriver.psm1`. Each has total, per-step or idle
  limits, names the prompt it waited for and the last line when it stops,
  and kills the process group or tree. Direct `wsl.exe` calls in the
  integration script are bounded too.
- Docs: architecture diagram and rows, INSTALLATION, ARCHITECTURE, TESTING
  matrix, CHANGELOG, and
  [research/wsl-first-run/README.md](../research/wsl-first-run/README.md),
  which holds the sources, experiments and decisions.

**#6, setups and the default Terminal profile** (on
`claude/windows-setup-choices`, stacked on #95):

- One question before WSL is looked at: 1) Zsh + PowerShell (recommended,
  Enter), 2) PowerShell only (no `wsl.exe` started), 3) Zsh only (no
  profile change); then the distributions when there are several.
  PowerShell is configured first. `-PowerShell`, `-Distribution` and
  `-Resume` skip the question.
- After a verified Zsh install and its fragment: a separate question, No by
  default, for the Terminal's default profile. Only the top-level
  `defaultProfile` in the one `settings.json` changes (JSONC scanned, not
  rewritten), after a backup and a record entry; `-Restore` sets it back
  unless changed since. None or several Terminals: the way by hand.
- Not done here (out of this PR's scope): shell labels and switching with
  #88/#91; Windows on ARM follow-up.

- Acceptance scenarios from #97 (independent of the implementation): the
  main flow of `get.ps1` now runs in Pester with its own top-level
  statements unchanged and its functions mocked ("The setup flow" in
  `get.Tests.ps1`). Covered: cancellation, PowerShell only, Zsh only,
  PowerShell before any WSL change (also before the WSL restart), WSL
  failure with per-target outcomes and exit code, resume (WSL only, the
  earlier distribution), the default profile only for verified Zsh profiles
  and the exact one chosen, a Terminal settings failure, dry run. Terminal
  restore preservation (comments, BOM, later edits, unrelated settings) was
  already covered byte for byte.

**#89 and #90, virtualization off** (on `claude/windows-firmware`, stacked
on #98):

- `Get-VirtualizationState`: enabled, disabled or unknown.
- Disabled, in the existing WSL-missing branch only: Windows' own way into
  UEFI, an entry-key hint for Dell, HP, Lenovo (ThinkPad or not), ASUS
  (laptop or board) and MSI, and a URL-encoded Google link from the BIOS
  registry identity (system, or motherboard for a custom build;
  placeholders dropped; a BIOS code only as a fallback). Virtual machines
  get a nested-virtualization line instead.
- Restart into UEFI: interactive, UEFI boot, not a dry run; two questions,
  No by default; the existing RunOnce continuation plus `resume-stage`;
  `shutdown.exe /r /fw /t 0` (no `/f`), elevated only after it is refused;
  any failure puts an earlier continuation back. `-Resume` checks
  virtualization first; still off stops, and no second offer in that run.
- Per-model menu paths from #92 are not used (outside #89).

**#94, PowerShell parity** (decisions in #96), in two draft PRs:

- #102 (`get.ps1`, on this stack): `-Restore -PowerShell` removes only the
  PowerShell 7 target and keeps the Zsh fragments, the Terminal default,
  the fonts and a pending continuation in the record.
- #103 (profile, stacked on #91's branch without changing it): `ec`,
  `sexy-shell-config`, `gp` (only where PowerShell's alias is gone),
  `myip` (api.ipify.org only when run, 5 s, IPv4 checked), Windows
  `admin` (RunAs in a new window, folder via `pwsh -WorkingDirectory`), an
  ADMIN/ROOT theme segment, and tips from PSReadLine's live bindings with
  native and Windows-only administrator examples.
- Not done (blocked or deferred, see "Maintainer decisions"): Windows
  `ssc update`/`ssc restore` dispatch, Windows `ssc default-shell`,
  Windows-to-WSL `ssc shell zsh`, gsudo (#67), lazy PSFzf.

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
- **Real WSL2 (hosted runner)**: the windows-integration workflow passed
  on #95 at `c052d0f` and `06a1187`: Ubuntu and Debian, `powershell.exe`
  and `pwsh`, plus native PowerShell 7 on windows-2025 and windows-11-arm.
  The retry, adoption and restore changes are re-run there with each push.
- **Version matrix (chroot, official images)**: Ubuntu 26.04.1, Ubuntu
  24.04.5 and Debian 13 pass everything, adoption and restore included.
  Ubuntu 22.04.5 is not supported: its first run works, but SSC's installer
  stops (no `eza` package), and the login shell stays Bash.
- **#89/#90**: Pester only (simulated). Nothing about a real firmware
  restart is verified; see TESTING.md, "Virtualization off".
- **Not possible here**: Pester locally (installing PowerShell in this
  container was refused), so the #97 mutation spot checks are not done;
  CI is the only Pester run.
- **gitleaks**: `gitleaks git` reads every fetched branch, not only the
  one under test. The fixed test token in #95's history (`c052d0f`) is
  therefore found on any branch without #95's `.gitleaksignore`. #103 now
  carries the same file. #91, and any PR from `main`, will fail the same
  way on its next run until it has that file too. #91 is left unchanged
  (maintainer's instruction). gitleaks 8.30.1 can be built here with
  `go install` to reproduce CI's scan.
- **Physical hardware**: not run. See below.

## Maintainer decisions

- Taken (task brief): no custom images or forks; Arch deferred to v1.4.0
  (#39); no password automation (#93); Fedora and openSUSE parity not
  required; #91 left alone; no merges or releases.
- **Confirmed 2026-12-07:** SSC otherwise never changes a login shell. This
  work makes one exception: the account SSC watched being created in a
  distribution SSC installed. Only Bash or sh is replaced, and the change is
  reversible with `chsh -s /bin/bash`. It is needed so that the first
  ordinary terminal after the install is SSC Zsh (#93's goal). Limits set
  by the maintainer: never an existing initialized account; the original
  shell kept and restored unless the user changed it since; the installation
  summary says what happened. Done in #95 (see "Done").

- **Open, needs the maintainer:** how #103 lands. It extends #91's
  profile, so it targets #91's branch. Retarget it after #91 merges, or
  fold it into #91. Windows `ssc update`, `ssc restore` and
  `default-shell` need the profile to call `get.ps1`'s operations (#98's
  `defaultProfile`, #102's scope). That means a way to get and verify the
  pinned `get.ps1` from the profile, which is a design decision across
  #91 and this stack.

## Manual tests still required (a real Windows PC)

The list is in [docs/TESTING.md](TESTING.md), "First run of a new WSL
distribution": fresh install, interruptions at each stage, two runs at once,
restore, an existing account, a non-English display language. None of it is
done; nothing here counts as hardware validation.

## Next steps

1. CI (all green on the current heads):
   - #95 at `7a5df4c`: CI and real WSL2. Its automated acceptance passes.
   - #98 at `e636a20`: CI and real WSL2. The WSL2 harness had stopped
     at #6's new default-profile question; it now declines it and checks
     that the record has no Terminal entry.
   - #102 at `4b44ab4`: CI. #100 has the same code and its run was still
     going when this was written.
   - #103 at `1480c09`: CI, after the theme-test and gitleaks fixes above.
2. #97: the pilot record is posted on #97 (scenario mapping). Mutation
   spot checks still need a session where Pester can run locally.
3. Release preparation (#62/#72): review, without changing the gates.
4. Keep v1.2.0 paused; no merges, tags or releases.

## Links

- Issues: #6 (setup choices), #39 (Arch, v1.4.0), #72 (release gates),
  #89 and #90 (firmware, restart recovery), #92 (firmware research),
  #93 (first run).
- [research/wsl-first-run/README.md](../research/wsl-first-run/README.md),
  [docs/TESTING.md](TESTING.md),
  [docs/architecture/platform-and-dependencies.md](architecture/platform-and-dependencies.md),
  [tests/windows/README.md](../tests/windows/README.md).
