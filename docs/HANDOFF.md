# Development handoff: v1.2.0

Updated 2026-12-09. GitHub is authoritative; Claude's uncommitted local work
was unavailable. Resume with AGENTS.md, DESIGN_PRINCIPLES.md, DECISIONS.md,
TESTING.md and every comment on #107-#111/#72.

**Phase: stabilization. No merge, tag or release authorization.** The
integration branch remains `claude/eager-faraday-6pa8sb`, with no PR. The
maintainer's component branches, including #91, are unchanged.

Candidate for physical testing: `0d9a3388f6587cd3525a1903880fe27d9681ae4d`.
Later checkpoint commits change documentation only. See
[TEST_RESULTS_2026-12-09.md](TEST_RESULTS_2026-12-09.md) for the consolidated
evidence and [TEST_CANDIDATE.md](TEST_CANDIDATE.md) for the test procedure.

## Visual follow-up (2026-12-09)

Maintainer reports a substantial visual improvement on Windows, approves the
small logo and installer/download bar, and requests that the large logo not
outgrow its text and normal progress not be red. Windows now uses the small
built-in logo for full layouts too, without removing information. WinGet
gets --retro per invocation (terminal foreground, not Windows accent); no
user settings are rewritten. Accepted width rules elsewhere are unchanged.
Focused PowerShell/WinGet argument checks updated. Local Python: 373 tests,
35 prerequisite/platform skips, passed (133.500 s); ShellCheck passes.
New Pester/CI results are pending.
The hardware checklist command now supplies the required -ExitFile, avoiding
an unexplained parameter prompt when copied.
The verified 0d9a338 artifact remains the previous checkpoint and does not
contain this follow-up. Do not mix its files with a later build.

## Current work

| Item | Implementation / remaining gate |
| --- | --- |
| #107 | Verified immutable local recovery copies, staged before deployment; atomic record promotion retains the installed predecessor, including repeated interrupted updates and different v0.0.0 builds. Profile selects exact installed version and executes the bytes it hashes. Printed offline commands pin the digest; online fallback checks same-release SHA256SUMS. Missing/404/network/checksum failures differ. Physical offline/scoped restore and upgrade interruption remain. |
| #108 | Stable/native/launch/version checks; Preview preserved; stale registration gets repair advice without force uninstall. Definitive prerequisite failure stops optional installations; per-target outcomes and real recovery command remain. Physical registration/cancellation/retry retest remains. |
| #109 | Existing width-aware overview, short path, prompt geometry, Terminal names/home preserved. Zsh adds logo background on/off via existing pairs/marker path; both glyph pairs exceed 4.5:1 standard-palette contrast; existing style stays default. Physical visual checks remain. |
| #110 | Existing colored/full tips, one filtered startup tip, live keys, independent preference and reload handling retained. Alias-target collisions, unavailable Git and a colliding ssc name now filter relevant tips. No new startup process/network/key override. Physical prompt/timing checks remain. |
| #111 | Restore leaves every package installed and prints no removal commands. Protected/unknown IDs stay; other tools optional to SSC, not proven unshared. Six version-specific manifests and WinGet dispatch/portable source reviewed; supplied incident evidence summarized in research/windows-cleanup-111.md. No established causal link. Controlled removal reproduction and physical network state unverified; explicit maintainer sign-off required. |

## Verification (final candidate `0d9a338`)

- Full local Python: 373 tests, 35 platform/tool skips, passed (137.331 s).
  Focused Zsh: 69 tests, 2 skips; focused resize acceptance: 4 passed.
  ShellCheck 0.11.0, Zsh syntax, PowerShell ASCII and workflow YAML passed.
- CI 48191781457: all 12 jobs passed. Linux Ubuntu 24.04/26.04 and Debian
  13, x64/ARM64; PowerShell profile on Windows, macOS and Ubuntu x64/ARM64;
  Windows installer Pester; native macOS Homebrew install/startup/restore.
- Windows Pester: 276 passed in PowerShell 7 and 276 in 5.1, no skips.
- Windows integration 48191781422: all 7 jobs passed (build; native x64 and
  ARM64; Ubuntu/Debian WSL2 from PowerShell 7 and 5.1). Native unpublished
  profile-to-installer restore worked offline; dependencies stayed installed
  and no removal commands were printed. WSL first run, second install,
  cancellation, Linux restore and Windows restore passed.
- Release artifact-only run 48191781434: all 12 checks and the packaging job
  passed. Draft-release creation was skipped. No publication.
- macOS final Python: 373 tests, 4 skips. All startup checks passed, including
  resize. Approximate startup: shell 142 ms + Fastfetch 48 ms = 190 ms,
  measured separately as hosted medians, not a physical first prompt.
- Independent local rebuild of `0d9a338`: 122 archive files, checksum pins,
  ASCII, archive boundary and byte-identical recovery reconstruction passed.
  All 7 final artifact files match that rebuild byte for byte; ZIP digest,
  internal checksums and source SHA verified after download.
- Local pwsh unavailable: no local Pester or PowerShell mutation checks;
  instructions prohibit installing it just for tests. No physical test or
  controlled package-removal reproduction was performed in this workspace.
- All 11 component branch heads were checked and match the table below;
  none was changed here. main advanced independently; it was not merged.

Superseded evidence: original 9c11d6d CI 48183706878 failed strict-mode
property reads and an overbroad cleanup-output assertion. Fixed. Intermediate
macOS runs exposed the one-disk resize-test assumption, and 064fb35's WSL
runs exposed a stale fixed recovery filename; both harnesses are corrected.
The final all-green candidate above supersedes those failed matrices.

Original #110 before/after hosted medians (run 48177338303, nine samples):

| Hosted platform | Load before / after | Tip lookup before / selection after |
| --- | --- | --- |
| Ubuntu x64 | 968 / 984 ms | 29 / 95 ms |
| Ubuntu ARM64 | 800 / 802 ms | 27 / 56 ms |
| Windows x64 | 1434 / 1419 ms | 34 / 84 ms |
| macOS ARM64 | 1964 / 1484 ms | 57 / 106 ms |

Before has no startup-tip function: its tip column is negative lookup overhead,
not a former feature. Samples are informational/noisy; physical timing remains
open. The filtering changes add no startup process or network call.

## One hardware artifact

Verified artifact: [ssc-test, ID 16232726095](https://github.com/Hype-Cloud/sexy-shell-config/actions/runs/48191781434/artifacts/16232726095), run 48191781434,
source `0d9a3388f6587cd3525a1903880fe27d9681ae4d`. ZIP SHA-256:
`f95f7f7da97cb9b501cea2d6dbcbb11db1a1877e19dc6abf1dbf1594afe42b5e`.
Archive SHA-256:
`b6c730dfd2e82bc19e4d57ba37ce640d9c91bc02b5287925ddb01d1ba8a556ab`.
All seven files were downloaded and compared with an independent local
rebuild; every internal checksum and the exact BUILD.txt source SHA match.

The existing Release workflow produces `ssc-test` from this branch, with
BUILD.txt (exact commit), SHA256SUMS, both rendered installers, the archive,
matching Start-GetPs1.ps1 and TEST_CANDIDATE.md. Branch pushes run test-only
builds and Windows integration; the release-creation step accepts only tags
or explicitly tagged manual runs. No tag or release is created here.

See TEST_CANDIDATE.md for checksum commands and the complete physical matrix.
The v0.0.0 artifact must use a clean account/distribution; it correctly cannot
upgrade v1.1.0. Do not edit version markers or weaken downgrade protection.
A physical end-to-end upgrade requires a separately approved newer versioned
candidate. Historical v1.0.0/v1.1.0 upgrade tests remain in CI.

## Release gates still open (#72)

- #107/#108 physical retests and scoped ownership preservation.
- #111 incident review, conservative mitigation verification and explicit
  maintainer sign-off; no speculative network/driver changes or repeated raw
  log collection on the working PC.
- Windows x64/ARM64 hardware; Ubuntu/Debian first run (#93); physical UEFI
  off/restart/continuation (#89/#90); Mac and Ubuntu real devices.
- Independent candidate review, Mac first-prompt timing, Touch ID fail-closed
  and offline recovery (SSC-A01/A03), font/Terminal in-use restore (A02).
- Private vulnerability reporting must be enabled before SECURITY.md ships
  (SSC-A04). Its current setting has not been reverified here.
- Component PR review and maintainer authorization before any merge/tag/beta.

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

## Integration and commit routing

The candidate was assembled from #106 (`cab0e40`, Windows stack), #103
(`43760f5`, carrying #91 unchanged), #105 and #86 (`b412202`). #83's patch
is already in #62 as `9c5cb65`; do not implement it again.

Candidate-only commits must be routed into their component PRs during review,
not merged blindly through the integration branch:

| Commit(s) | Destination |
| --- | --- |
| b4633b4 lifecycle contract test | #103 after #102 |
| 3ac9627 archive boundary | #62 |
| 7705afd security reporting text | #86 |
| c00e2ed shell-switch harness timing | #91 only if maintainer accepts it |
| 67e12e0 physical helper width fix | #95 |
| 600e7fc installer UX; 9c11d6d recovery/cleanup groundwork | #102 / #103 as appropriate |
| aee62f7 responsive Zsh overview | #62 |
| 0c7821b, 83581e5 PowerShell tips/overview/prompt | #103 |
| 3e709c6 startup-check raw logo recognition | #62 tests |
| 88b24b7 transactional recovery/strict-mode fix | #102 and #103 with focused tests/docs |
| 0019022 Zsh background preference | #62 |
| b0896e1 usable stable/native prerequisite | #102 |
| a71f91c tip collision/availability checks | #103 |
| 0d9a338 resize and recorded recovery-file acceptance | #62 / #95-#102 tests, no product behavior change |
| Handoff/decisions/docs | #106 and the relevant component |
| Integration-only workflow branch triggers | Remove with the temporary branch; do not broaden release authority |

## Next steps

1. Use only the verified artifact below, not the superseded 064fb35 build.
2. Maintainer uses the single verified artifact and TEST_CANDIDATE.md for
   physical testing. Keep #107/#108/#111 open until their gates are met.
3. Independent review, private reporting setting, then route candidate commits
   into component PRs in existing dependency order. Do not change #91 without
   the maintainer's accepted review decision. Merge #62 last.
4. Beta/community work remains gated; BETA_TESTING.md now points to the
   expanded candidate scenarios. No publication authorized.

Accepted decisions live in DECISIONS.md. gsudo delivery and lazy PSFzf remain
deferred, Arch targets v1.4.0, #77/#78 remain post-v1.2.0. No new feature scope
was introduced by this takeover.
