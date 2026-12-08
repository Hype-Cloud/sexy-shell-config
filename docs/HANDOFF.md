# Development handoff: v1.2.0

The state of the v1.2.0 work, for whoever continues it: a later session or
another contributor. Update it at every checkpoint (a pushed commit, a
decision, a test result). Facts about how things work belong in the linked
documents; accepted decisions are in [DECISIONS.md](DECISIONS.md); this file
says where the work stands.

Last updated: 2026-12-08 (fixes from the first manual Windows test, and
PowerShell startup tips).

**Phase: release stabilization.** No new product features before v1.2.0
(DECISIONS.md), with one maintainer exception: PowerShell 7's startup tips
(#94, 2026-12-08). The goal is one verified integration candidate for the
maintainer's real-hardware tests. Nothing is merged, tagged or released.

## Takeover checkpoint (2026-12-09)

GitHub branch head was `9c11d6d`; Claude's uncommitted changes are unavailable.
All comments on #107-#111 and #72 reviewed. Run 48183706878 passed Linux and
macOS installer jobs; Windows Pester rejected the word "WinGet" in a keep
message, and PowerShell profile tests hit strict-mode missing properties.
Both are corrected here. Recovery now stages digest-named immutable copies,
promotes the record atomically, retains its predecessor, and verifies printed
manual commands before execution. Focused failure-injection tests cover
staging/promotion failure and interrupted/same-version updates.

Local baseline: 367 Python tests, 35 skipped (platform/tool prerequisites),
passed; ShellCheck 0.11.0 passes. No local pwsh: Pester runs on CI. Updated
candidate CI is running at `88b24b7` (48187596434); the consolidated hardware
artifact is pending. #109 now has the small Zsh background preference, with
standard-palette contrast and persistence/ownership tests; physical visual
review is still needed.
Validation of #108 additionally found Preview/non-native pwsh must stop before
optional installations; checks and focused cases now cover that. #107/#108/#111 remain open; physical tests and #111 maintainer sign-off remain
release gates. No merge, tag or release authorized.

#110 verification: the existing tip catalog, preferences, remapped key lookup,
color handling and startup/reload tests are retained. Review additionally
found zoxide alias-target collisions, missing Git for gp, and a taken ssc
name in shell-switch tips; requirements and focused cases now cover these.
No startup process, network call or key override was added. CI timing
comparison and final matrix are recorded in the consolidated test report.

## Branches and pull requests

The Windows stack, oldest first; each PR targets the one before it.

| PR | Branch | Base | Head | What |
| --- | --- | --- | --- | --- |
| #62 | `release/v1.2.0-prep` | `main` | `ac5703b` | v1.2.0 integration PR (merge last); already holds #36, #43, #44, #46, #49, #51, #53, #57, #60, #64, #68, #79-#82, #84, #85 and #83's patch |
| #87 | `release/windows-beta` | #62 | `fd36e30` | Windows publishing (`get.ps1` in the release) |
| #95 | `claude/sharp-ride-ruwi1i` | #87 | `7a5df4c` | #93: first run of a new WSL distribution |
| #98 | `claude/windows-setup-choices` | #95 | `e636a20` | #6: three setups, opt-in default Terminal profile |
| #100 | `claude/windows-firmware` | #98 | `3ec18ae` | #89, #90: UEFI guidance, restart into UEFI and continuation |
| #102 | `claude/windows-scoped-restore` | #100 | `dbb2d2b` | #94 (get.ps1): `-Restore -PowerShell`, `-DefaultShell`, version file |
| #106 | `claude/apm-handoff-99` | #102 | `cab0e40` | #99: `ssc-handoff`, `ssc-review`, DECISIONS.md, known limitations |

Beside it:

| PR | Branch | Base | Head | What |
| --- | --- | --- | --- | --- |
| #91 | `feature/pwsh-parity-88` | #62 | `fad2f4f` | PowerShell parity (#88). **Not changed by agents**: the maintainer tests it |
| #103 | `claude/pwsh-parity-94` | #91 | `43760f5` | #94 (profile): Windows `ssc update`/`restore`/`default-shell`/`shell zsh`, `admin`, `myip`, `ec`. Own PR after #91 |
| #86 | `docs/beta-testing` | #62 | `b412202` | Testers' checklist, feedback form, SECURITY.md |
| #105 | `claude/gitleaks-test-token` | `main` | `778a652` | `.gitleaksignore`: the synthetic #95 test token |
| #83 | `fix/clt-ctrl-c-test` | `main` | `88c14b5` | Same patch as `9c5cb65` in #62 |

## Integration candidate

Branch `claude/eager-faraday-6pa8sb`, no PR. Temporary: it exists for the
real-hardware tests and is deleted once v1.2.0 has landed. Built without
rewriting any branch:

1. Fast-forward to #106's head `cab0e40` (#62, #87, #95, #98, #100, #102, #106).
2. Merge #103 at `43760f5`, which brings #91 at `fad2f4f` unchanged. No conflicts.
3. Merge #105: no change (#95 and #103 already carry the same file).
4. Merge #86 at `b412202`. No conflicts.

#83 is not merged: `git patch-id` shows the same patch as `9c5cb65` in #62.

Its own commits, to carry into the component PRs before they merge:

| Commit | What | Belongs in |
| --- | --- | --- |
| `b4633b4` | Pester: the profile's Windows `ssc default-shell` and `ssc restore` against this repository's `get.ps1`, not a stand-in | #103, once #102 is in its base |
| `3ac9627` | Archive leaves out `docs/HANDOFF.md` and `research/`; the release build fails on contributor-only files or a missing `wsl/first-run.sh` | #62 (`research/` came with #36) |
| `7705afd` | SECURITY.md: private vulnerability reporting is the one channel | #86 |
| `ce10e91`, then handoff-only commits | DECISIONS.md rows, this handoff | #106 |
| `c00e2ed` | `test_shell_switch`: type only once a line editor has the terminal (test only) | #91, if the maintainer takes it |
| `67e12e0` | `Start-GetPs1.ps1` widens the console only on CI, so it can serve the test build by hand (test only) | #95 |
| `600e7fc` | get.ps1: `SSC - NAME` Terminal profiles (old names still read), PowerShell 7 profile in the home folder, the WinGet "already installed" message, closing lines with a restore command one can type | #102 (the top of the stack, which has every function it changes) |
| `aee62f7` | Zsh: the overview's layout for the window's width on every platform, read each time; `compact.jsonc` with the system's small logo | #62 |
| `0c7821b` | PowerShell 7: startup tips, the overview's width, Zsh's prompt shape and short path; CI renders the prompt with Oh My Posh and prints startup times | #103 |
| docs commit after it | CHANGELOG, USAGE, INSTALLATION, TESTING for the three commits above (each part with its commit's PR); this handoff and DECISIONS.md | the PRs above; #106 |

**#103 against #102** (source review, then the Pester test above on a real
Windows runner): the same state folder (`%LOCALAPPDATA%\Sexy Shell
Config`), the `version` file get.ps1 writes after the PowerShell target, the
rendered `$version = 'vX.Y.Z'` line the profile reads, `-PowerShell`,
`-Restore -PowerShell`, `-DefaultShell show|pwsh|zsh|restore` with
`-Distribution`, the record's `profiles[].file`, the fragment command line
`ssc shell zsh` parses, and the two profile files get.ps1 deploys (all of
`config/powershell`). No mismatch.

**Packaging** (`git archive`, as `release.yml`): 100 files. Present: both
installers, `install.sh`, the Python modules, `dependencies.json`,
`powershell_block.ps1`, `config/` (with `default-shell.sh` and
`powershell/`), fonts, `macos/`, `wsl/first-run.sh`. Left out: the agent
configuration, `docs/HANDOFF.md`, `research/`. `tests/`, `.github/` and the
docs stay as in v1.1.0 (the release build runs `tests/test_privacy.py` from
the extracted archive).

**Findings** (none above minor; each for its own PR):

- #91, minor, test only: `test_shell_switch` failed in 3 of 4 macOS runs
  on the candidate before `c00e2ed` (runs 47803423864, 47805491301 twice;
  passed in 47806919499): three of its four tests, a different set in
  each run (only the reload test never failed). It passed in all five
  completed macOS runs on #91 and #103, whose profile and installer code are
  the same as on the candidate. Each transcript shows a typed line that
  PSReadLine echoed but never ran. Likely cause (inferred, not observed):
  the line was typed while a starting pwsh still had the terminal in
  canonical mode, so Enter arrived as a line feed (ICRNL). `c00e2ed` types
  only once a line editor has taken the terminal out of canonical mode.
  Result: all four tests passed on macOS in both runs on `c00e2ed`
  (47808707227, 47808708825). Take it into #91 or leave it: the
  maintainer's call.
- #95, nit: `tests/test_first_run.py` (Lint) fails with ShellCheck 0.9 and
  0.10 (Ubuntu 24.04's and Debian 13's packages): SC2015 (info) at
  `wsl/first-run.sh:242` on correct code. 0.11 (CI's Homebrew) passes.
- #86, docs: `docs/BETA_TESTING.md` predates the Windows stack: no scenario
  for the first run (#93), the three setups (#6), UEFI (#89, #90) or the
  Windows `ssc` commands (#94). Update before a public beta.
- #103, unverified hypothesis: Windows `ssc update`, `restore` and
  `default-shell` run get.ps1 in the caller's scope, so a user's
  `Set-StrictMode` reaches it; get.ps1 was never tested under strict mode
  (nor is `irm | iex`). Not demonstrated.
- CHANGELOG, nit: #103's Windows-only bullets sit under "PowerShell 7 on
  macOS and Linux".

## Release blockers (#48, #63, #72)

Classified against the candidate; for the maintainer to confirm.

| Item | State | Evidence; what is missing |
| --- | --- | --- |
| SSC-A01 Touch ID fails closed | Implemented, awaiting validation | #51 in #62; isolated failure tests (refused write, failed read and transform, read-back mismatch) run on CI macOS. Real Apple Silicon test |
| SSC-A02 Windows restore ownership | Implemented, awaiting validation | #36 in #62, extended by #95-#102; Pester for foreign and edited fragments, fonts, registry values; real WSL2 runner restores. Physical PC (font in use, Terminal open) |
| SSC-A05 Handoff outcome, TMPDIR quoting | Implemented and verified (hosted) | `SSC_RESULT`, not `state.json`; cancel with a space in TMPDIR passes on real WSL2 runners on the candidate |
| SSC-A03 Installer promotion, offline recovery | Implemented and verified (automated) | #57 in #62; interrupted swaps, offline restore after a stopped update, v1.0.0/v1.1.0 tag upgrades. Mac offline restore in the real-device list |
| SSC-A09 Archive boundary | Implemented and verified | #43 plus `3ac9627`; checked on a local archive build and in the release test build |
| SSC-A10 PowerShell marker status | Implemented and verified (CI Pester) | #46 in #62; read-only markers |
| SSC-D01, D02 Docs | Implemented | #53 and #62; re-check wording at release prep |
| SSC-A04 Release-channel trust | Partly; **maintainer action** | INSTALLATION explains same-channel checksums; SECURITY.md (#86) now names only private vulnerability reporting, which is **off** and cannot be turned on from here. Turn it on before #86 merges. Tag ruleset for `v*`, immutable releases: optional |
| SSC-A06 Open/browse errors | Deferred | Tracked in #13 |
| SSC-A07, #76 Pin migration | Implemented and verified (automated) | #81 in #62; no pin changes in v1.2.0 |
| SSC-A08 CLT Ctrl+C test | Implemented and verified | `9c5cb65` in #62 (#83) |
| #74 Manifest | Implemented and verified (automated) | #79 in #62: `dependencies.json`, strict loader, `observe`; Homebrew `HOMEBREW_NO_INSTALL_UPGRADE`, WinGet `--no-upgrade` |
| #75 Capability checks | Implemented and verified (automated) | #80 in #62; real `pwsh` in CI |
| #63 No holds; OS patching | Verified by source review | No `apt-mark`, `brew pin`, `winget pin` or similar anywhere; the exercise itself not run |
| #63 Startup cost | Measured here, Mac still open | Ubuntu 24.04 container, `zsh -lic exit`, 30 runs each: v1.1.0 median 64 ms, candidate 59 ms. No terminal, so no greeting or instant prompt; first prompt on a real Mac not measured |
| #77, #78 | Deferred | After v1.2.0 (maintainer, #63) |
| #93 (#72 gate for publishing `get.ps1`) | Implemented, awaiting validation | Hosted WSL2 and chroot pass; physical PC list in TESTING.md |
| #89, #90 | Implemented, awaiting validation | v1.2.0 scope; Pester only; described as tested only after TESTING.md "Virtualization off" |
| gsudo, lazy PSFzf | Deferred, not blockers | DECISIONS.md |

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
- Native Windows lifecycle (#102 + #103). The profile downloads the
  release's `get.ps1` (the file `irm | iex` runs) over HTTPS and runs it only
  if it matches the release's `SHA256SUMS` (`Test-SscReleaseSum`). No
  second installer.
  - `ssc update`: the latest release with `-PowerShell`; never an older
    release.
  - `ssc restore`: after a yes, `-Restore -PowerShell` of the installed
    release (the `version` file `get.ps1` now writes in the state folder).
  - `ssc default-shell [pwsh|zsh [distro]|restore]`: `get.ps1
    -DefaultShell`. That reuses `Set-TerminalDefaultProfile`; `restore` is
    a `terminal` scope of `Restore-WindowsSetup`.
  - `ssc shell zsh [distro]`: runs `wsl.exe --distribution D --cd ~ --exec
    /usr/bin/zsh -l` in the same tab, for a distribution from the record's
    Terminal fragments, after checking `~/.local/share/ssc/state.json`.
    `exit` returns. No WSL-to-Windows `ssc shell pwsh` (#96: no reliable
    return path across the boundary).
- Deferred:
  - gsudo: automatic delivery waits for #67's validation on real Windows
    (Microsoft sudo enabled, disabled or absent; standard account; UAC;
    command resolution). Native `admin` is the fallback, and an existing
    `gsudo.exe` stays directly callable.
  - Lazy PSFzf: no measurement justifies it.
- #104 (renemarc/dotfiles research) is closed: no product action. Its only
  takeaway is a cross-shell capability table for docs; USAGE.md's Windows
  command table covers that.

**Fixes from the first manual Windows test, and PowerShell startup tips**
(2026-12-08, on the candidate; decisions in DECISIONS.md):

- PowerShell startup tips (variant B, #94): 37 tips in the profile's
  `requirements|text` form, filtered by the same checks `ssc tips` uses
  (shortcut ownership, tools, platform, elevation, PSReadLine keys read
  once per selection). Zsh's colors, wrapping at the width minus 2 and its
  footer breakpoints. `tips on|off` in `powershell-tips-off`, apart from
  Zsh's `tips-off` (the data folder is shared on macOS and Linux). Shown
  only for a plain interactive start on a terminal; `ssc reload` shows the
  overview and a tip again, like Zsh's `reload` (one handler, no duplicate).
- The overview fits the window on macOS, Linux, WSL and PowerShell: the
  Mac's rule (100 and 80 columns) now everywhere, through one function in
  each shell, read for the greeting and for each `status`. Without a
  terminal the full layout, so `status --format json` keeps its Disk row
  (CI's Linux job checks it).
- Deviation: on Windows the full layout lists every fixed drive. A layout
  file would be needed to limit it (Fastfetch 2.71 has no module options on
  the command line), and SSC writes no Fastfetch file on Windows. In TESTING
  "Known limitations".
- Prompt: plain Oh My Posh segments joined with Zsh's `\uE0B4`, a rounded
  start, a pointed `\uE0B0` end after the path or Git segment (as in
  `config/p10k.zsh`), `agnoster_short` with depth 1 (`~\…\my-project`,
  `C:\…\System32`). Oh My Posh prints no newline before the first prompt,
  so the profile prints the empty line after the greeting and tip.
- get.ps1 (`600e7fc`): both findings below are fixed; still to confirm on
  the PC.
- Startup time: CI prints the profile's load and tip times beside the
  previous commit's (`tests/powershell/Measure-Startup.ps1`). No local
  PowerShell here; numbers are under "Verification".

## Verification, by kind

- **Source review**: WSL's OOBE and `DefaultUid` handling (microsoft/WSL
  `b2145a3`), Ubuntu's `wsl-setup`, Debian's `oobe.sh`. Details and line
  references are in the research README.
- **Automated, here** (candidate, Ubuntu 24.04 container with Zsh 5.9):
  - The full suite at `0c7821b`: 367 tests, 2 failures, 31 skipped. Both
    failures also occur at `67e12e0` in this container, without the new
    commits: ShellCheck 0.9's SC2015 nit on `wsl/first-run.sh` (see
    Findings) and `test_an_optional_tool_that_failed_its_check_stays_off_until_it_changes`,
    which here finds the container's own `/usr/bin/fzf`. CI is the
    reference for both.
  - `tests/startup_check.py` on a scratch install (`--skip-deps`): every
    check passes, the new ones at 120, 90 and 70 columns and after
    narrowing the window included, except the instant-prompt cache (no
    Powerlevel10k without dependencies).
  - `shellcheck get.sh install.sh` (0.9, 0.10, 0.11) is clean; the
    PowerShell files are ASCII-only.
  - v1.1.0 and the candidate installed with `./install.sh install --yes`
    into temporary homes (as CI's Linux job), for the startup measurement.
  - Pester was not run here (no PowerShell 7 in the container); CI runs it.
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
  On the candidate it passed at `22f0f92` (run 47803420197) and `7705afd`
  (run 47805495401); later commits change only docs and a macOS/Linux test.
- **CI on the candidate**: push CI fully green at `ce10e91` (run
  47806919499), macOS Homebrew install, startup and restore included.
  At `c00e2ed` the push CI (run 47808708825) and the release test build
  (run 47808707227) are fully green: all of ci.yml (Linux containers x64
  and arm64, PowerShell jobs, Windows Pester, macOS with the Homebrew
  install and restore), then the `release` job. Its `ssc-test` artifact was
  checked here: `SHA256SUMS` verifies, both installers are rendered (no
  `@SSC_` left, `get.ps1` ASCII only), and the archive's 100 files are
  exactly `git archive` of `c00e2ed`, without contributor-only files.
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

Taken ones are in [DECISIONS.md](DECISIONS.md) (2026-12-07: stabilization,
#89/#90 in scope, #103 after #91, gsudo and lazy PSFzf deferred, #104 done,
private vulnerability reporting).

Open, need the maintainer:

- Confirm the classification above.
- Turn on private vulnerability reporting (Settings, Security); optionally a
  `v*` tag ruleset and immutable releases. Not possible from this
  environment (the API path is refused).
- Whether #28 and #29 (research PRs) are superseded by #36 and the stack.

## Manual tests still required

Hosted runners are not hardware validation. Done so far: the first part of
a Windows test (below); nothing on a Mac or on Ubuntu.

**Windows 11 x64, maintainer's PC, 2026-12-08** (test build of `c00e2ed`,
run by hand through `tests/windows/Start-GetPs1.ps1` from Windows
PowerShell 5.1 in Windows Terminal). WSL with Ubuntu that has SSC v1.1.0;
PowerShell 7 Preview (7.6.0-preview.4) in `Program Files\PowerShell\7-preview`.

- PowerShell 7 target, fresh: WinGet installed Oh My Posh, Fastfetch,
  zoxide, fzf and eza; a second run found them all. After the problem
  below was cleared, it installed PowerShell 7.7.0, set up the profile
  (Documents redirected to OneDrive) and added the Terminal profile.
  Whether the prompt loads in that Terminal profile: not reported yet.
- **Bug (get.ps1, #62's PowerShell target):** an uninstall entry
  "PowerShell 7.6.4.0-x64" without its program made WinGet answer
  "already installed" for `Microsoft.PowerShell`. SSC then said
  "PowerShell 7 was installed, but its command is not found", which is
  false, and gave no next step. It must say that WinGet lists it as
  installed but no `pwsh` is found, and what to do. Fixed in `600e7fc`
  (Pester); to confirm on the PC.
- **Unclear wording (get.ps1):** the closing line "Open PowerShell 7 (pwsh)
  (or its Terminal profile) to use SSC. To undo the Windows changes, run
  this command with -Restore." does not name the Terminal profile, and
  "this command with -Restore" is no command a person can type after
  `irm | iex`. Fixed in `600e7fc` (Pester; the windows-integration
  workflow's real installation checks the closing lines); to confirm on
  the PC.
- Ubuntu with SSC v1.1.0: the v0.0.0 test build refuses to go back
  (correct). The v1.1.0 update in WSL needs a pre-release, not the test
  build.
- Typed answers appeared on other lines: `Start-GetPs1.ps1` widened the
  console buffer to 220 columns (for CI's screen reader), wider than the
  window. Fixed in the commit above; not a product problem.
- The ASCII logo in a 76-column window is by design (78 needed).
- To check: SSC's profile is in `Documents\PowerShell\profile.ps1`, which
  PowerShell 7 Preview reads too.

- Real devices from #62's gates: Mac (clean install; v1.1.0 to the
  candidate with dependencies and an offline restore; Touch ID; PowerShell
  7, including #91), Ubuntu 24.04 x64, Windows 11 x64 and ARM64.
- Windows: [docs/TESTING.md](TESTING.md) "First run of a new WSL
  distribution" (#93, a gate for publishing `get.ps1`) and "Virtualization
  off" (#89, #90, physical UEFI PC).
- Build the candidate for these with the release workflow's test build
  (Actions, Release, Run workflow on `claude/eager-faraday-6pa8sb`): it
  stores the archive, `get.sh`, `get.ps1` and `SHA256SUMS` as the
  `ssc-test` artifact and publishes nothing. The one from run 47808707227
  (`c00e2ed`, kept until 2027-03-07) can be used as it is: later commits
  change only this file and a test helper, nothing that get.ps1 installs.
  Take `Start-GetPs1.ps1` from the branch, not from that archive. For the
  fixes of 2026-12-08, a new test build is needed (see Verification). In a
  test build the printed restore command names v0.0.0, which is not
  published: restore with `Start-GetPs1.ps1 ... -Restore` instead.

## Next steps

1. Maintainer: the real-device tests above on the candidate.
2. Maintainer: turn on private vulnerability reporting.
3. Carry the candidate's own commits into their PRs (table above), then
   review and merge in #62's order, #87 and the stack, #91, #103 (retargeted),
   #86 and #105; the candidate branch is then deleted.
4. A failure on real hardware: fix it in its component PR, merge that into
   the candidate again, re-run the release test build and the Windows
   integration workflow there.
5. Before a public beta: the BETA_TESTING.md update (#86) and the
   `ssc-release-prep` steps.
6. No merges, tags or releases without the maintainer.

## Links

- Issues: #6 (setup choices), #39 (Arch, v1.4.0), #72 (release gates),
  #89 and #90 (firmware, restart recovery), #92 (firmware research),
  #93 (first run).
- [research/wsl-first-run/README.md](../research/wsl-first-run/README.md),
  [docs/TESTING.md](TESTING.md),
  [docs/architecture/platform-and-dependencies.md](architecture/platform-and-dependencies.md),
  [tests/windows/README.md](../tests/windows/README.md).
