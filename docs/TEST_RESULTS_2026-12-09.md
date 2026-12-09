# Integration verification, 2026-12-09

Candidate: `0d9a3388f6587cd3525a1903880fe27d9681ae4d`, branch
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
All final workflows below completed successfully. The corrected candidate supersedes the earlier failed matrix. Hosted runners
are disposable CI environments, not the maintainer's physical hardware.

- CI: [48191781457](https://github.com/Hype-Cloud/sexy-shell-config/actions/runs/48191781457).
- Artifact-only Release build: [48191781434](https://github.com/Hype-Cloud/sexy-shell-config/actions/runs/48191781434).
- Real Windows/WSL integration: [48191781422](https://github.com/Hype-Cloud/sexy-shell-config/actions/runs/48191781422).
- Windows Pester: 276 passed in PowerShell 7 and 276 passed in Windows
  PowerShell 5.1, no skips. This includes interrupted staging/promotion,
  predecessor preservation across retries, manual command integrity, stale
  registration, Preview/non-native rejection and conservative cleanup output.
- Native x64 and ARM64 installation/retry/offline unpublished-profile restore passed;
  the verified local copy exactly matches rendered get.ps1, scoped restore
  preserves other targets, full restore removes unchanged recovery copies,
  dependencies stay installed, and no removal commands are printed.

Final artifact: [ssc-test, ID 16232726095](https://github.com/Hype-Cloud/sexy-shell-config/actions/runs/48191781434/artifacts/16232726095). The downloaded ZIP's
SHA-256 matches GitHub's reported digest; every internal checksum passes;
all seven files match the independent `0d9a338` rebuild byte for byte, and
BUILD.txt contains the exact source SHA. Archive boundary, installer pins,
ASCII and byte-identical recovery reconstruction also pass.

| File | SHA-256 |
| --- | --- |
| ZIP | `f95f7f7da97cb9b501cea2d6dbcbb11db1a1877e19dc6abf1dbf1594afe42b5e` |
| ssc-v0.0.0.tar.gz | `b6c730dfd2e82bc19e4d57ba37ce640d9c91bc02b5287925ddb01d1ba8a556ab` |
| get.sh | `22d6cb1688872a8044038cd7debe17393fe8e6cf5501200c3a9783311e10240b` |
| get.ps1 | `aef1541e1816f1be5c6fc46d82f0395190c9ab6f9ff6f52c5ec80bb1165a867a` |
| BUILD.txt | `827b19acad4367e50490b5c1099c3691efdb1723cf4b8fa6a24ee0ca67096bd1` |
| Start-GetPs1.ps1 | `d785874b0f858e23defe5f97a1e6c3b48890a451116e9781cca3e7f2b39eeead` |
| TEST_CANDIDATE.md | `1e270c3e270b6a9a5bdf4239f5539ac9fb9c67b813cd448f33629e19ebc8041b` |

## Final candidate matrix

| Coverage | Result |
| --- | --- |
| Ubuntu 24.04 / 26.04, Debian 13, each x64 and ARM64 | All 6 jobs passed |
| PowerShell profile: Windows x64, macOS ARM64, Ubuntu x64/ARM64 | All 4 jobs passed |
| Windows simulated installer suite, PowerShell 7 and 5.1 | 276 passed in each shell |
| Native Windows x64/ARM64, real WinGet and offline unpublished-profile restore | Both passed |
| macOS native Homebrew install, startup/resize, dependencies and restore | Passed |
| Ubuntu/Debian real WSL2 from PowerShell 7 and 5.1 | All 4 passed |
| Consolidated artifact checksums and byte identity | All 7 files verified; draft-release step skipped |

Only test/documentation files differ between the product baseline `064fb35`
and final candidate `0d9a338`. The latter corrects the resize and WSL recovery
assertions and is the source to use for physical testing.

macOS CI's final native run passed all startup checks. Its approximate
startup measurement was shell 142 ms + Fastfetch 48 ms = 190 ms (medians;
noninteractive shell timing plus separately measured overview). The full
macOS Python suite passed 373 tests, 4 skips; this is still hosted evidence.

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
