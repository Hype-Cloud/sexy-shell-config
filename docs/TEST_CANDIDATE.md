# Consolidated physical-hardware candidate

This is an unpublished integration test build, not a release. `BUILD.txt`
contains its exact source commit. Use only one artifact set: do not mix
installers, checksums or archives from different runs. CI results and remaining
gates are tracked in [#72](https://github.com/Hype-Cloud/sexy-shell-config/issues/72)
and the [repository handoff](https://github.com/Hype-Cloud/sexy-shell-config/blob/claude/eager-faraday-6pa8sb/docs/HANDOFF.md). Hosted CI does not validate physical hardware.

## Verify and start

Extract the `ssc-test` ZIP (version v0.0.0) or an internal build's
`ssc-internal-v1.2.0-beta.N` ZIP (#108) from the Release workflow on
`claude/eager-faraday-6pa8sb`. It contains the archive, rendered installers,
`SHA256SUMS`, `BUILD.txt`, this checklist and the matching `Start-GetPs1.ps1`.
For a regular v0.0.0 build, compare `BUILD.txt` with the Actions run's
source commit. A reserved internal build deliberately checks out the source
bound in `.github/internal-versions.json` at the workflow execution revision:
the Actions run's commit is the reservation-only child, while `BUILD.txt`
names its exact source parent. Verify that the version's ledger value equals
`BUILD.txt` and that the run used that reservation. Do not mistake this
expected difference for a mixed artifact or assume the workflow head is the
candidate source.

In PowerShell, from the extracted folder, verify every file before running:

```powershell
Get-Content .\SHA256SUMS | ForEach-Object {
    if ($_ -notmatch '^([0-9a-f]{64}) [ *]([A-Za-z0-9._-]+)$') { throw 'Invalid checksum entry' }
    $expected = $Matches[1]; $file = $Matches[2]
    $hash = [Security.Cryptography.SHA256]::Create()
    try { $actual = ([BitConverter]::ToString($hash.ComputeHash([IO.File]::ReadAllBytes((Join-Path $PWD $file))))).Replace('-', '').ToLowerInvariant() }
    finally { $hash.Dispose() }
    if ($actual -cne $expected) { throw "Checksum mismatch: $file" }
    "Verified $file"
}
```

Run from ordinary Windows PowerShell 5.1, without changing execution policy:

```powershell
.\Start-GetPs1.ps1 -GetPs1 .\get.ps1 -Artifacts . -ExitFile .\ssc-test-exit.txt
```

Relative and absolute paths both work, also with spaces, an apostrophe or
non-English letters in the folder or user name (#108). The helper checks that
`get.ps1`, `get.sh`, `SHA256SUMS` and the archive of the version `get.ps1`
names are in the folder before it starts, serves only that version's three
files, and puts back `BASH_ENV`, `WSLENV`, `SSC_TEST_ARTIFACTS` and
`SSC_TEST_VERSION` afterwards. A folder
with `$` or a backtick in its path is refused (Bash would expand it), and a
network path cannot serve WSL: copy the files to a local folder.

The helper serves this checksum-pinned build in place of its unpublished
release URLs. It does not bypass product verification. Console widening is
CI-only; a physical terminal keeps its width. If local policy prevents running
a script, use the policy already approved for this machine; do not bypass it.

On macOS/Linux, `shasum -a 256 -c SHA256SUMS` (or `sha256sum -c`) verifies
the files. Extract `ssc-v0.0.0.tar.gz` (or the internal build's archive) and use its `install.sh` for a clean
scratch account/home; it is the real installer but this direct archive path
is not an end-to-end `get.sh` network-bootstrap test.

**Version limitation:** `v0.0.0` correctly refuses an upgrade from v1.1.0.
Do not edit installed versions or disable downgrade checks. Test `ssc-test`
on a clean/disposable account or distribution. For a real upgrade from
v1.1.0, or from one internal build to the next, use an internal build
(`v1.2.0-beta.N`, never published): it upgrades older versions like a
release. A stable v1.1.0 reinstall over it, or an earlier internal build over
a later one, is correctly refused; to go back, use a verified restore and then
the approved reinstall, or a disposable snapshot. Automated historical-tag
upgrade tests remain part of the CI matrix.

## Physical test matrix

Record OS/version, CPU and native pwsh architecture, `BUILD.txt`, scenario,
result and sanitized reproduction steps. Keep personal paths and raw logs
private. Stop on a failure; report it before repeating the entire installation.

| Scenario | Expected behavior | Gate |
| --- | --- | --- |
| Windows x64/ARM64: PowerShell only, Zsh only, combined | Explicit outcomes per target; independent successes remain usable; cancellation does not trigger other changes | #108, #72 |
| Stable usable; Preview only; stale registration; missing WinGet; declined install; unusable/non-native pwsh | Stable native launch/version checked; Preview preserved; accurate repair guidance; no force reinstall, registry cleanup or useless optional installs | #108 |
| Native PowerShell offline restore | Install this build; open SSC PowerShell; disconnect network only in a controlled environment; `ssc restore`; WSL/Zsh/shared fonts/unrelated Terminal settings and profile.local.ps1 stay | #107 |
| Recovery without loaded profile | Use the complete printed checksum-pinned command. In an isolated test copy, changing recovery bytes causes a checksum refusal before execution | #107 |
| Update interruption | Disposable environment only: stage, stop before promotion, stop after record promotion before version marker, retry; installed version still has its verified recovery copy. Automated fault injection covers these boundaries; hardware upgrade needs a versioned candidate | #107 |
| Restore preservation | Edit a managed Terminal fragment/profile file and unrelated settings, then scoped/full restore; edits remain; unchanged owned items removed; a retained recovery copy stays while more remains to undo | #107, SSC-A02 |
| Ubuntu and Debian first run | No WSL, reboot, vendor account prompts, automatic continuation, first ordinary terminal in SSC Zsh; repeat the interruption/retry cases in TESTING.md | #93 |
| Virtualization off / UEFI / refused UAC | Follow TESTING.md's physical-UEFI cases; accepted consent, retained continuation, no firmware setting changed by SSC | #89/#90 |
| Windows/WSL/Mac overview: maximized, half and three-quarter width on 1080p and 4K, very narrow, and short windows | Large logo only at 120 columns and 30 rows or more; otherwise the small logo beside the information, else above it; no logo only when neither fits; chosen again on every `status`; no greeting for commands/redirected streams. Record columns x rows | #109 |
| Zsh logo background on/off, Ubuntu/Debian/unknown distro | Persisted colored-segment or colored-glyph preference; color off/NO_COLOR wins; user colors/separators preserved; visually inspect both light/dark/custom palettes | #109 |
| PowerShell tips and prompt | One valid tip; available command/live remapped key only; tips on/off persists independently from Zsh; full colored tips command; NO_COLOR/redirects honored; Ctrl+L stays user/native; reload accumulates no handlers | #110 |
| Windows Terminal | Short SSC profile names also for a profile an earlier SSC added (Settings, Name), a name you gave it stays; PowerShell starts at home; stable GUIDs and user edits preserved; `ssc default-shell show/change/restore` offline | #109, #107 |
| Mac and Ubuntu real devices | Clean install, scoped optional pwsh, restore offline; Mac Touch ID failure/enable/disable and first-prompt timing; historical upgrade with approved versioned build | #48, #63, #72 |
| Post-restore Windows dependencies | All packages stay installed, no bulk removal command. Verify current network still works; do not uninstall packages or change network bindings to reproduce #111 on the working PC | #111 |

## Physical results to date — 2026-12-09

Maintainer-reported observations on a real Windows 11 Pro 25H2 x64 PC (Ryzen 5 3600, PowerShell 7.7.0; Ubuntu and Debian 13 WSL2). The active verified artifact is **`0d9a3388f6587cd3525a1903880fe27d9681ae4d`**, [artifact 16232726095](https://github.com/Hype-Cloud/sexy-shell-config/actions/runs/48191781434/artifacts/16232726095). The maintainer checked BUILD.txt and all six entries in SHA256SUMS. The observations below apply to this artifact unless explicitly marked otherwise. Later source changes are not physically verified by these results.

PASS means the specific observed behavior passed, not that the whole issue or release gate is closed. PARTIAL/FAIL require the indicated focused retest. Use the linked issues for the current acceptance criteria rather than treating this historical observation table as a replacement specification.

| Scenario | Physical result / evidence | Next action |
| --- | --- | --- |
| Artifact provenance and checksums | PASS: matching BUILD.txt and six checksums | Repeat on next candidate |
| Fresh Debian on an already WSL-enabled Windows PC | PASS on an earlier prebuild, exact SHA not established: official distro install, root preparation, native username/password setup, automatic handoff, sudo authentication, SSC installation, Zsh login shell and Terminal integration | #93: retest exact new candidate; no-WSL/reboot and Ubuntu fresh provisioning remain open |
| Interactive first-run questions | FAIL on earlier prebuild: corrupted consent/prompt text; source text itself intact | #93: confirm rendering/input behavior on exact new candidate, PS5.1 and PS7 |
| Native PowerShell installation/reinstall | PASS for existing usable dependencies: all seven recognized; launcher-based profile deployment and Terminal profile creation succeeded, even though WSL targets failed | #108: remaining clean/prerequisite/repair/cancel cases |
| Existing Ubuntu + Debian combined selection | PARTIAL: both attempted independently after ordinary failures; PowerShell remained successful | #108: mixed actual success/failure, exception isolation and downgrade refusal; do not downgrade existing stable Ubuntu |
| Direct execution of unpublished get.ps1 | Expected limitation: v0.0.0 release URLs return 404 | Use matching test launcher, not direct script |
| Launcher using relative artifact paths | FAIL: Windows archive served locally and PS setup succeeded, but both WSL get.sh downloads returned HTTP 404 | #108: suspected relative path/WSLENV/BASH_ENV issue; absolute-path retest pending; Unicode/space/literal path compatibility is a release gate |
| Offline PS restore | PASS for observed scenario: scoped SSC PS restore succeeded offline, Windows Terminal profile disappeared after restarting Terminal, WSL remained; existing packages left installed | #107: verify shared ownership, default-profile choice, manual integrity failure and interruption cases separately |
| Direct Debian configuration restore | PARTIAL: restore reported success; afterward no Zsh startup files and native first-run wizard appeared; login shell remained /usr/bin/zsh, no original-shell guidance seen | #93: explicit choice to restore original recorded shell or keep plain Zsh; verify first-run ownership record and provenance |
| Package retention | PASS: PS WinGet tools remain, Linux cleanup lists installed APT packages and protects Python/Zsh; no automatic removal observed | #111: removal guidance/incident review and sign-off still open; do not uninstall for reproduction on working PC |
| Restore visual output | FAIL visual acceptance: unstyled cleanup sections and insufficient paragraph spacing in PS/Zsh | #109: semantic style contract, consistent roles, developer/agent rule and regression checks |
| PowerShell profile/tips | PARTIAL: reload repeatedly works; tips on/off, colored tips, ll and native path navigation observed | #110: live remapping, collisions, NO_COLOR, startup timing and other boundaries not fully physically checked |
| PS to WSL switch | PARTIAL: ssc shell zsh opened Debian; native WSL default is Ubuntu; behavior for multiple eligible distributions not accepted | #94: explicit target, persistent SSC preference and WSL-default precedence |
| Terminal profile naming | FAIL on legacy profile: installer printed short name but Settings Name was still long; later reinstall printed SSC - PowerShell 7, actual effective name not reverified | #109: migration, actual name/title, stable GUID, preservation |
| Right prompt | PARTIAL: command duration shown; wall-clock absent | #109: clock parity, preserve duration and status |
| Fastfetch responsive layout | FAIL visual acceptance: 4K appeared appropriate; 1080p half-width showed no logo, roughly 75% still large; actual columns/DPI not recorded | #109: full/compact/no-logo fit across monitors, widths, font/DPI and panes; latest small Windows full-layout logo not verified |
| Elevated PowerShell | OPEN: maintainer saw plain admin shell, engine/account/install state not established | #94: confirm PS7 vs 5.1, same account, profile loading and ADMIN indicator |
| Windows/Linux ARM64 physical, Mac/Ubuntu real device, UEFI/reboot, versioned upgrade, all remaining matrix cases | NOT YET physically verified in this record; native hosted evidence is separate | #72: record hardware limitations, do not waive gates |

### Focused retest of this candidate

Fixed since `0d9a338` (CI evidence in HANDOFF.md; none physically verified
yet). Retest these first, in this order, and record `BUILD.txt` and the
window's columns x rows where it matters:

- [ ] **#108 launcher paths.** Run the helper with relative paths from a
  folder whose path has a space, an apostrophe and Czech letters (for example
  `Downloads\SSC zkouška Jiří's build`). Choose Zsh only and Debian: the WSL
  step prints `SSC test: serving get.sh from the CI build`, no 404.
- [ ] **#108 one target fails.** With Ubuntu (stable, newer than v0.0.0) and
  Debian both chosen: Ubuntu refuses the downgrade with its own message,
  Debian still installs, the summary lists each, the exit code is 1. Ctrl+C
  during a target stops the whole run. Do not change Ubuntu's version marker.
- [ ] **#93 restore in WSL.** `ssc restore` (or `-Restore`) in a distribution
  where SSC set Zsh: it asks `Set /bin/bash back as its login shell? [Y/n]`.
  Answer n once (Zsh stays, the message explains zsh-newuser-install and
  `chsh`), then y on a second install/restore. After `chsh` to another shell
  yourself, restore does not ask and leaves it.
- [ ] **#94 Zsh target.** In PowerShell 7: `ssc shell zsh --list`, then
  `ssc shell zsh` (WSL default Ubuntu with SSC: opens Ubuntu), `ssc shell zsh
  --default Debian` then `ssc shell zsh` (opens Debian), `--reset-default`.
- [ ] **#94 elevated.** `admin` from SSC's PowerShell 7: the new window shows
  ADMIN in the prompt. Also start PowerShell 7 with Run as administrator from
  the Start menu: same account, SSC loads. Windows PowerShell 5.1 as
  administrator stays plain by design. If an admin window lacks SSC, record
  `$PSVersionTable.PSVersion`, `whoami` and `$PROFILE.CurrentUserAllHosts`
  (both windows) without sharing the paths: a different account or 5.1 is the
  expected cause; anything else is a finding.
- [ ] **#107 restore of PowerShell.** With `SSC - PowerShell 7` as Terminal's
  default, `ssc restore` asks which profile new tabs open (1 earlier default,
  2 PowerShell 7 without SSC); the last lines say PowerShell 7 stays, 5.1 is
  separate, and how to restore what remains (WSL) offline.
- [ ] **#109 Terminal names.** On the PC whose PowerShell profile still says
  `Sexy Shell Config - PowerShell 7` in Settings, Name: run this build; after
  Terminal reloads, the Name is `SSC - PowerShell 7`, the GUID and your other
  settings for it are unchanged (a backup is in
  `%LOCALAPPDATA%\Sexy Shell Config\terminal`). Rename one profile yourself
  and run again: your name stays.
- [ ] **#109 right prompt (no clock again).** PowerShell 7: nothing on the
  right after a quick command; after `Start-Sleep 4`, `4s`; after a failing
  command its exit code. Then resize Windows Terminal (narrower, wider,
  maximize and back, a split pane): earlier prompts get no gray or colored
  bars and no extra lines; ordinary wrapping of long text by the terminal is
  expected. If bars still appear after a failed or slow command, that is a
  finding for the right prompt itself.
- [ ] **#109 overview and colors.** The overview row of the matrix, then
  restore/cleanup output in PowerShell and Zsh: headings, commands, kept and
  optional items in the colors of `docs/COLORS.md`, with a blank line between
  sections; `NO_COLOR=1` gives plain text.
- [ ] **#110.** A new tab can show `Type pwd to see your full current path`
  (several tabs, or `tips` to see it listed).

### New in this pass (#94, #107, #108)

None physically verified yet. A disposable WSL instance is one you can lose:
see "Disposable named WSL instances" below.

- [ ] **#108 internal build upgrade.** With an internal build
  (`ssc-internal-v1.2.0-beta.N`): on a disposable instance with SSC v1.1.0,
  run the helper and choose that instance: it upgrades (no downgrade refusal)
  and `cat ~/.local/share/ssc/version` shows the internal version. With a
  later internal build, the same instance upgrades again; the earlier build
  over the later one is refused. Never change the working stable Ubuntu for
  this.
- [ ] **#94 PowerShell update notice.** In SSC's PowerShell 7 on Windows:
  `ssc update check` answers (v1.1.0 is the latest release and has no
  `get.ps1`, so it says there is no Windows update; an internal build is
  newer than it, so nothing is offered). `ssc update notify off`, `on`; the
  startup screen shows no notice and opens without a delay; with the network
  off, startup is the same and `ssc update check` says it could not reach
  GitHub. Over SSH, no notice and no check.
- [ ] **#107 optional removal, disposable only.** On a VM or test account
  where SSC itself installs Debian (or Ubuntu) from scratch: after a full
  `-Restore`, SSC asks `Delete Debian and all of its data? [y/N]`. Enter
  keeps it. Again with y, an export to a new file (check the file is there),
  then a wrong phrase (`delete Debian`): kept. Then `DELETE Debian`: WSL no
  longer lists it; other distributions are unchanged. A distribution that
  existed before SSC, or one you installed yourself, is never offered. Never
  on the working PC's distributions.
- [ ] **Extras line.** After a Zsh install, the welcome list ends with one
  dim `Optional: Extras are more shortcuts, not programs ...` line; after a
  Windows run with PowerShell 7 and without `-WithTools`, one
  `Optional: jq, ripgrep, fd, bat and lazygit ...` line.

### New since the 2026-12-12 round (v1.2.0-beta.5)

None physically verified yet. Record `BUILD.txt` first. Use a disposable
instance where a step installs or restores.

- [ ] **#107 profile removal.** On a disposable instance with SSC: `ssc
  restore` in its Zsh (yes) ends with SSC's Windows Terminal profile for it
  gone after Terminal restarts; other profiles, PowerShell 7 and the fonts
  stay. `-Restore -Distribution NAME` from PowerShell does the same. If that
  profile is Terminal's default, SSC keeps it and says to choose another.
- [ ] **#94 switching.** In SSC's PowerShell 7: `zsh` opens Zsh (the
  Terminal-default SSC distribution when no `--default` is chosen); `pwsh`
  or `exit` there comes back to the same PowerShell. `debian`/`ubuntu`
  (or `ssc NAME`) open that distribution. In a Debian tab opened from
  Terminal: `ssc shell pwsh` opens PowerShell 7 on Windows (no longer
  "not installed"); `exit` comes back to Zsh. `ps` stays the usual command
  on both sides.
- [ ] **#72 startup.** Record `Measure-Command { pwsh -Command exit }` and
  with `-NoProfile` five times each (mean) on PowerShell 7, and how soon a
  typed command runs after the prompt appears. Compare with the ~2000 ms of
  the previous round (an older build).
- [ ] **#93 WSL menu.** With Debian installed: the menu shows it under
  "Configure existing WSL distributions" and "Fresh Debian installation"
  under the new group; choosing the fresh one asks a name (Enter for
  `Debian-2`), refuses `debian`, and installs a separate instance without
  touching the existing one. No "Install Debian in WSL now?" after the
  choice. Disposable instances only; remove them afterwards.
- [ ] **#115 Recommended.** The first question after the targets is
  Recommended (Enter) or Custom. Recommended asks no font, profile, curl,
  menu, Nano, Python or alias question (each says its default in one gray
  line) but still asks before WinGet packages, WSL, restarts and the
  Terminal default. Custom asks them all.
- [ ] **#108 summary.** After a run with two or more environments: one
  aligned `Summary: N of M environments ready` block, each line in its own
  color; the "To use what SSC set up" line green even when one failed; no
  `changed=/bin/bash`; the restore command on its own line.
- [ ] **#109 logo.** `ssc logo` alone shows the color and background
  settings.
- [ ] **#94 Terminal (Admin).** Expected limitation: with an SSC Zsh profile
  as Terminal's default, Win+X Terminal (Admin) opens it elevated; `admin`
  in PowerShell 7 opens an elevated PowerShell 7. Nothing to fix in SSC
  (microsoft/terminal#13284).

### New after beta.7 (2026-12-13 overnight; first in a build after beta.8)

Implemented and covered by hosted tests; none physically verified. Not in
beta.7 or beta.8.

- [ ] **#94/#107 default-shell undo (release blocker).** From Windows
  PowerShell 5.1 as default: `ssc default-shell pwsh`, then `ubuntu`, then
  `debian`; `ssc default-shell restore` opens Ubuntu again (not 5.1); a
  second restore says nothing is left to undo; `ssc default-shell restore
  --original` gives 5.1 back. `ssc default shell ...` behaves the same in
  PowerShell and Zsh. Without SSC loaded (plain Windows PowerShell 5.1),
  the `-DefaultShell restore` command in `RECOVERY.txt` does the same.
- [ ] **#93 WSL menu.** `A) All existing distributions above` sits under
  the existing ones; `A,3` (and `a 3`) takes all existing plus fresh 3;
  `A` alone never installs; `A,9` asks again with nothing done.
- [ ] **#94 reload.** Repeat the beta.7 sequence (scoped restore, then the
  setup in the same window): `reload` then shows Fastfetch and `status`
  works without a new tab.
- [ ] **#107 Enter.** `ssc restore` asks `[Y/n]`; Enter restores, `n`
  cancels. `ssc restore --all` still asks `[y/N]`.
- [ ] **#108 picker and summary.** The keep line reads `Keep the current
  default (Windows PowerShell 5.1)` only when 5.1 is the default (another
  default shows its own name); summary rows start at the heading's margin
  without blank lines; `ssc reload` alone is colored in the reload hint.
- [ ] **#115 WSL install.** In Recommended, `Install WSL now?` mentions the
  one-shot continuation and no separate continuation question follows;
  `Restart now?` is still asked.
- [ ] **#110 paste.** Stock PowerShell 7 runs a pasted multiline block line
  by line (reproduced on the runner with PSReadLine 2.4.5). In SSC's
  PowerShell 7 tab in Windows Terminal, paste a block of several lines: it
  stays one input and runs once; after `ssc shell paste off` and a new tab
  it behaves like a stock `pwsh -NoProfile` tab.
- [ ] **#94 `ssc pwsh win|local` (WSL).** In SSC's Zsh in WSL: `ssc pwsh`
  opens PowerShell 7 on Windows; `ssc pwsh local` opens the distribution's
  own (or says it is not installed); `ssc pwsh --default local`, then
  `ssc pwsh` opens the local one; `ssc pwsh --reset-default` goes back.
  Return (3f8431f): from PowerShell, `ssc zsh` into WSL, then `ssc pwsh`
  goes back to that same PowerShell (no second one inside it), also with
  `--default local` set; only a typed `ssc pwsh local` opens another.
  Tab title: PowerShell 7 (Windows) while in Windows' PowerShell, `Zsh
  (Ubuntu)` again after `exit`; from PowerShell, `ssc zsh` shows `Zsh
  (NAME)` at the first prompt and PowerShell's title after coming back.
- [ ] **#115 fewer questions.** Recommended in WSL with an editor of your
  own (for example Git's `core.editor`) keeps it and says so; running the
  Combined setup again when an SSC Zsh profile is the default does not ask
  for the default profile again. Count SSC's questions per path against the
  table in INSTALLATION.md.
- [ ] **#94 Explorer Run with PowerShell 7.** After a PowerShell 7 setup,
  right-click a `.ps1` file (Windows 11: Show more options): Run with
  PowerShell 7 runs it in PowerShell 7 and the window stays open; try a
  path with spaces and non-ASCII letters, and a downloaded script under
  RemoteSigned (PowerShell refuses it as before). `ssc explorer noexit off`
  lets the window close; `ssc explorer off` removes the entry and a new
  `get.ps1` run does not add it back; `ssc restore` removes it.
  Double-click and Windows PowerShell's own Run with PowerShell unchanged.
- [ ] **#108 default-shell picker.** `ssc default-shell zsh` (from Zsh in
  WSL and from PowerShell) with two Zsh profiles shows `Keep the current
  default (NAME)` with the real current default, never `(default)`.
- [ ] **#109 `ssc vscode`.** With VS Code installed and started once: `ssc
  vscode` names the font in use; `ssc vscode on` (PowerShell on Windows;
  Zsh or PowerShell on a Mac) makes a new VS Code terminal and the
  PowerShell extension's console show the prompt's icons; your other
  settings and comments in settings.json unchanged; with a font of your own
  set it changes nothing; `ssc vscode off` gives the file back as it was; in
  WSL it only points to Windows.
- [ ] **#109 PS label.** `ssc logo label off` hides PS in the PowerShell
  prompt at the next prompt and in new tabs; `ssc logo label on` brings it
  back; logo color/background unchanged either way.

### Disposable named WSL instances

To test without touching your working distributions, make a copy under a
new name and remove it afterwards:

```powershell
wsl --export Ubuntu "$env:TEMP\ubuntu-test.tar"
wsl --import Ubuntu-SSC-Test "$env:LOCALAPPDATA\Ubuntu-SSC-Test" "$env:TEMP\ubuntu-test.tar"
wsl -d Ubuntu-SSC-Test
# afterwards:
wsl --unregister Ubuntu-SSC-Test
```

Newer WSL versions can also install a fresh copy under its own name:
`wsl --install Ubuntu --name Ubuntu-SSC-Test` (if `wsl --help` lists
`--name`). An imported copy logs in as root until you set its default user
(`/etc/wsl.conf`, `[user]` `default=NAME`). SSC lists such instances as
existing distributions and never offers to remove them (it did not install
them); to test removal, SSC must install the distribution itself, so use a VM
or a test Windows account without Ubuntu or Debian.

Still not physically verified: no-WSL/reboot provisioning, UEFI, ARM64
hardware, Mac/Ubuntu real devices, offline/interrupted update and the
versioned upgrade. Do not repeat known failures, remove optional
dependencies on the working PC, or attempt network/firmware experiments.
Keep raw logs and identifying paths private.

## Ethernet incident boundary

The supplied issue evidence documents a real transient Ethernet/DHCP failure,
not its cause. See [the investigation](../research/windows-cleanup-111.md) on
GitHub (research is excluded from release archives). There is no confirmed
causal link to SSC or any package. The mitigation is to leave dependencies
installed and give no removal commands. Native settings remain available for
an independent, per-package user decision after checking identity and sharing.

A controlled package-removal reproduction still requires a disposable Windows
VM/snapshot with recovery connectivity, exact versions and per-step network
observations. It was not performed in this workspace. Hosted virtual NICs
cannot validate the maintainer's physical Realtek/VPN/filter combination.
Do not repeat private log collection or deliberately disturb the working PC.
#111 stays blocked until documented review and explicit maintainer sign-off.
