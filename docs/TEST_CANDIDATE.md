# Consolidated physical-hardware candidate

This is an unpublished integration test build, not a release. `BUILD.txt`
contains its exact source commit. Use only one artifact set: do not mix
installers, checksums or archives from different runs. CI results and remaining
gates are tracked in [#72](https://github.com/Hype-Cloud/sexy-shell-config/issues/72)
and [HANDOFF.md](HANDOFF.md). Hosted CI does not validate physical hardware.

## Verify and start

Extract the `ssc-test` ZIP from the Release workflow on
`claude/eager-faraday-6pa8sb`. It contains the archive, rendered installers,
`SHA256SUMS`, `BUILD.txt`, this checklist and the matching `Start-GetPs1.ps1`.
Compare `BUILD.txt` with the Actions run's commit before testing.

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

The helper serves this checksum-pinned build in place of its unpublished
release URLs. It does not bypass product verification. Console widening is
CI-only; a physical terminal keeps its width. If local policy prevents running
a script, use the policy already approved for this machine; do not bypass it.

On macOS/Linux, `shasum -a 256 -c SHA256SUMS` (or `sha256sum -c`) verifies
the files. Extract `ssc-v0.0.0.tar.gz` and use its `install.sh` for a clean
scratch account/home; it is the real installer but this direct archive path
is not an end-to-end `get.sh` network-bootstrap test.

**Version limitation:** `v0.0.0` correctly refuses an upgrade from v1.1.0.
Do not edit installed versions or disable downgrade checks. Test this artifact
on a clean/disposable account or distribution. End-to-end v1.1.0 upgrade on
hardware needs a separately approved, verified version newer than v1.1.0;
no such release is authorized by this checklist. Automated historical-tag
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
| Windows/WSL/Mac overview at 120, 100, 99, 80, 79 and very narrow columns | Full/compact/no-logo selection on every status call; readable system disk/GPU info and spacing; no startup greeting for commands/redirected streams | #109 |
| Zsh logo background on/off, Ubuntu/Debian/unknown distro | Persisted colored-segment or colored-glyph preference; color off/NO_COLOR wins; user colors/separators preserved; visually inspect both light/dark/custom palettes | #109 |
| PowerShell tips and prompt | One valid tip; available command/live remapped key only; tips on/off persists independently from Zsh; full colored tips command; NO_COLOR/redirects honored; Ctrl+L stays user/native; reload accumulates no handlers | #110 |
| Windows Terminal | Short SSC profile names, PowerShell starts at home, stable GUIDs and user edits preserved; `ssc default-shell show/change/restore` offline | #109, #107 |
| Mac and Ubuntu real devices | Clean install, scoped optional pwsh, restore offline; Mac Touch ID failure/enable/disable and first-prompt timing; historical upgrade with approved versioned build | #48, #63, #72 |
| Post-restore Windows dependencies | All packages stay installed, no bulk removal command. Verify current network still works; do not uninstall packages or change network bindings to reproduce #111 on the working PC | #111 |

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
