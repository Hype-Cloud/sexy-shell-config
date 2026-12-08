# Integration verification, 2026-12-09

Candidate: `064fb356a51d1663b0842e3399b1becb5cb80bef`, branch
`claude/eager-faraday-6pa8sb`. This records automated evidence and its limits;
it does not clear physical release gates or authorize publication.

## Local verification

| Check | Result |
| --- | --- |
| Full Python suite | 373 tests, 35 platform/tool skips, passed (137.331 s), after harness fixes |
| Focused Zsh logo suite | 69 tests, 2 skips, passed |
| ShellCheck 0.11.0 | get.sh, install.sh, research detection, first-run.sh passed |
| Zsh syntax / PowerShell ASCII / workflow YAML | Passed |
| Deterministic artifact rebuild | Installer pins, archive boundary, ASCII, checksums and byte-identical recovery reconstruction passed |
| Local Pester / PowerShell mutation checks | Not run: pwsh unavailable; repository instructions prohibit installing it for tests |

## Hosted verification

The first complete matrix at 064fb35 exposed a macOS test assumption about
exactly one mounted disk in the initial full overview. The post-resize output
was correctly compact. The test now compares overviews separately and has
four focused acceptance cases. The WSL harness also still expected the old
fixed recovery filename; it now verifies the recorded immutable name, version,
hash and byte identity. Product behavior is unchanged by these test fixes; a new candidate matrix supersedes that run.
Final workflow evidence is recorded below after completion. Hosted runners
are disposable CI environments, not the maintainer's physical hardware.

- CI: [48190119431](https://github.com/Hype-Cloud/sexy-shell-config/actions/runs/48190119431).
- Artifact-only Release build: [48190119466](https://github.com/Hype-Cloud/sexy-shell-config/actions/runs/48190119466).
- Real Windows/WSL integration: [48190119399](https://github.com/Hype-Cloud/sexy-shell-config/actions/runs/48190119399).
- Windows Pester: 276 passed in PowerShell 7 and 276 passed in Windows
  PowerShell 5.1, no skips. This includes interrupted staging/promotion,
  predecessor preservation across retries, manual command integrity, stale
  registration, Preview/non-native rejection and conservative cleanup output.
- Native x64 and ARM64 installation/retry/offline unpublished-profile restore passed;
  the verified local copy exactly matches rendered get.ps1, scoped restore
  preserves other targets, full restore removes unchanged recovery copies,
  dependencies stay installed, and no removal commands are printed.

The Windows integration build artifact (`ssc-windows-test`, ID 16230962132)
was downloaded and checked against its GitHub SHA-256 digest and internal
checksums. Its archive and both installers match the independent local
rebuild byte for byte. The final consolidated artifact adds the matching
helper, source SHA and checklist with their own checksums.

## Startup measurement limits

Original before/after numbers for #110 are preserved in HANDOFF.md from run
48177338303 (nine samples per median). The pre-feature tip column measures
negative command lookup overhead, not a prior startup-tip implementation.
Current hosted timing is informational; neither set proves physical
first-prompt performance. No network request or additional process was added
to tip selection. Physical timings remain required under #63/#72.

## Physical and investigation limits

Use [TEST_CANDIDATE.md](TEST_CANDIDATE.md) for the single-artifact checksum
procedure and full physical test matrix. No physical Windows/Mac/Ubuntu,
UEFI restart, real font-in-use/Terminal behavior, or versioned hardware
upgrade was verified in this workspace. The v0.0.0 artifact must not bypass
the v1.1.0 downgrade guard.

#111's source/evidence investigation is committed in
[research/windows-cleanup-111.md](../research/windows-cleanup-111.md). Private
incident archives were unavailable here. No controlled package-removal
reproduction, original Realtek/VPN/filter validation or current physical
binding/link confirmation was performed. No causal link to SSC/WinGet/a
particular package is established. The mitigation is dependency preservation,
with no uninstall commands. #111 stays blocked pending review and explicit
maintainer sign-off; #107/#108 need their physical retests too.

No merges, tags or releases were performed.
