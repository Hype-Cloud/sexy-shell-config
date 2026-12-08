# Development handoff: v1.2.0

Updated 2026-12-09. GitHub is authoritative; Claude's uncommitted local work
was unavailable. Resume with AGENTS.md, DESIGN_PRINCIPLES.md, DECISIONS.md,
TESTING.md and every comment on #107-#111/#72.

**Phase: stabilization. No merge, tag or release authorization.** The
integration branch remains `claude/eager-faraday-6pa8sb`, with no PR. The
maintainer's component branches, including #91, are unchanged.

## Current work

| Item | Implementation / remaining gate |
| --- | --- |
| #107 | Verified immutable local recovery copies, staged before deployment; atomic record promotion retains the installed predecessor, including repeated interrupted updates and different v0.0.0 builds. Profile selects exact installed version and executes the bytes it hashes. Printed offline commands pin the digest; online fallback checks same-release SHA256SUMS. Missing/404/network/checksum failures differ. Physical offline/scoped restore and upgrade interruption remain. |
| #108 | Stable/native/launch/version checks; Preview preserved; stale registration gets repair advice without force uninstall. Definitive prerequisite failure stops optional installations; per-target outcomes and real recovery command remain. Physical registration/cancellation/retry retest remains. |
| #109 | Existing width-aware overview, short path, prompt geometry, Terminal names/home preserved. Zsh adds logo background on/off via existing pairs/marker path; both glyph pairs exceed 4.5:1 standard-palette contrast; existing style stays default. Physical visual checks remain. |
| #110 | Existing colored/full tips, one filtered startup tip, live keys, independent preference and reload handling retained. Alias-target collisions, unavailable Git and a colliding ssc name now filter relevant tips. No new startup process/network/key override. Physical prompt/timing checks remain. |
| #111 | Restore leaves every package installed and prints no removal commands. Protected/unknown IDs stay; other tools optional to SSC, not proven unshared. Six version-specific manifests and WinGet dispatch/portable source reviewed; supplied incident evidence summarized in research/windows-cleanup-111.md. No established causal link. Controlled removal reproduction and physical network state unverified; explicit maintainer sign-off required. |

## Verification

- Original head `9c11d6d`, CI 48183706878: Linux/macOS installer jobs passed;
  Windows Pester had an overbroad assertion (word WinGet in keep message),
  profile Pester had missing-property reads under strict mode. Corrected.
- Local Python baseline and recovery check: 367 tests, 35 skipped, passed.
  Focused Zsh logo suite: 69 tests, 2 skipped, passed. Full suite before harness fixes: 369 tests, 35 skipped, passed.
  After both harness fixes: 373 tests, 35 skipped, passed (137.331 s). Skips are platform/tool prerequisites.
- ShellCheck 0.11.0: get.sh, install.sh, research detection and first-run.sh
  pass. Zsh syntax and PowerShell ASCII checks pass; workflow YAML parses.
- Recovery commit `88b24b7`: Windows Pester and every PowerShell profile
  platform passed. Candidate `a71f91c` CI 48188288749: all Linux, Windows
  Pester and PowerShell jobs passed; macOS still running at this checkpoint.
- Local pwsh is unavailable; repository instructions prohibit installing it
  just for tests. Pester/real Windows/real WSL verification use hosted CI.
- Existing CI startup measurement on Ubuntu x64 (`88b24b7`, 9 samples):
  profile load 1024 ms vs 1027 ms baseline; tip 92 ms vs 97 ms baseline.
  This is a noisy hosted comparison against the preceding recovery commit,
  not pre-feature or physical-first-prompt evidence.
- No physical hardware test or controlled package-removal reproduction was
  performed here. Incident raw archives were unavailable; the reviewed #111
  comments, manifest/source contents and their limitations are documented.

Original #110 before/after measurement (CI 48177338303, 9 medians each):

| Hosted platform | Load before / after | Tip lookup before / selection after |
| --- | --- | --- |
| Ubuntu x64 | 968 / 984 ms | 29 / 95 ms |
| Ubuntu ARM64 | 800 / 802 ms | 27 / 56 ms |
| Windows x64 | 1434 / 1419 ms | 34 / 84 ms |
| macOS ARM64 | 1964 / 1484 ms | 57 / 106 ms |

Before has no startup-tip function: its tip column is negative lookup overhead,
not a previous feature. Samples are informational and noisy, not a physical
first-prompt measurement. The scoped filtering changes add no new processes.

macOS follow-up: the install/startup check on `88b24b7` exposed an
incorrect resize-test assumption (`Disk (` exactly once). The transcript
shows the second overview is compact with no logo, but the first full
overview lists multiple mounted volumes. The check now separates the two
overviews and rejects disk rows/logos only in the resized one; focused cases
cover multiple initial mounts, a wrong full/logo resize and missing/duplicate
overviews. This is a test-only fix, not a change to the overview.

The first Debian WSL run at `064fb35` passed provisioning/restore and failed
only a stale hardcoded get-v0.0.0.ps1 filename in its recovery assertion.
The harness now follows the recorded digest-qualified filename, validates
version/hash and retains byte-for-byte comparison, like the native harness.
A replacement candidate matrix is required for these two test fixes.

## One hardware artifact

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
| Handoff/decisions/docs | #106 and the relevant component |
| Integration-only workflow branch triggers | Remove with the temporary branch; do not broaden release authority |

## Next steps

1. Finish final CI/build/Windows-integration verification and record exact
   run/artifact IDs and checksums here and in #72. A failed job is not a pass.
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
