# Development handoff: v1.2.0

## Review pass on `claude/stoic-pascal-al34dh` (2026-12-13)

This branch now has the same tree as `claude/project-thread-i7nqql` at
2a6062f (819317b), plus the commit below. No reservation, build, tag or merge
(the overnight instruction above still applies); next internal version stays
beta.9.

| Commit | Change |
| --- | --- |
| 3f8431f | #94 regression from f01c092: in WSL, plain `ssc pwsh` treated the default or saved target as typed, so a Zsh that a PowerShell had started (SSC's `ssc zsh`) opened another PowerShell inside it instead of going back, unlike USAGE.md. Only `ssc pwsh win`/`local` typed now skips the return. New test fails on the old code. |

| b0b5ea9 | #109 tab title, Zsh side: back from Windows' PowerShell (`ssc pwsh`) the tab kept `PowerShell 7 (Windows)`, and a Zsh started from Windows' PowerShell showed wsl.exe's path. Now `Zsh (NAME)` (OSC 0, terminal only): after pwsh.exe returns, and once in a precmd hook for a Zsh started from Windows (not during the instant prompt). Tests in test_shell; CI 49169255445 14/14 green. |
| c176de6 | #109 optional VS Code integration (maintainer request, 2026-12-14): `ssc vscode [show\|on\|off]` in Zsh and PowerShell; Windows `get.ps1 -VsCode` (record field `vscode`, full `-Restore` removes, `-Restore -PowerShell` keeps), macOS/Linux `vscode_font.py` from the installer copy (`vscode-font.json`, `install.py restore` removes). One JSONC line only where the key is missing; own/Nerd fonts, duplicate/non-string keys, unreadable files, symlinks and a missing font change nothing; exact bytes back while unchanged. No installer question, no startup work, WSL only points to Windows. DECISIONS row. Local: Python 433 (2 known container failures), Pester VS Code 13 + profile 80 on Linux pwsh; CI 49190345781 on b8a8031 14/14 green (Pester 5.1 and 7 on windows-2025, macOS). Not physically verified. |

Remaining open items in the v1.2.0 issues were checked again (#72, #90,
#93, #94, #107-#110, #115, #65-#71): what is left needs physical tests,
maintainer decisions (WSL2 heading color role, zoxide/OMP init caching,
#90 policy continuation) or is optional and was left out (#108 version in
the keep label: only SSC's own PS7 profile could show one without guessing;
#94 Explorer script-path title).

Independent review of 1280b87..2a6062f (profile.ps1, get.ps1 default-shell
`last`/`original`, Explorer verb, WSL `A` selection, zshrc, get.sh editor
preference): no other defect found. Local: Python 420 tests, the 2 known
container-tool failures only; shellcheck clean; Pester tests/powershell on
Linux pwsh 7.5 79 passed, 0 failed. Hosted: CI 49157064891 on 05453c5
14/14 green (macOS included; 05453c5 limits the new test to Linux, since
macOS's ps names a script's interpreter); Windows integration 49155957352 on
3f8431f 7/7 green (wsl Debian/powershell.exe hit the 60-minute limit once
with no log, passed in 6 minutes on rerun: runner flake). Not physically
verified. To carry it over: cherry-pick 3f8431f, 05453c5, b0b5ea9, c176de6 and
the checklist lines in 2b97fee and later.

## Overnight checkpoint (2026-12-13, after beta.7)

Maintainer instruction 01:44: no beta builds, reservations, tags or
merges tonight; implementation, tests and docs only. **beta.8 is reserved
for 55b0abf (4288dae) and its Release run 49052481707 finished before that
instruction, but it was never verified or delivered: next internal version
is beta.9.** beta.7 (1280b87) is the physically benchmarked build (#72: PS
profile median ~1008 ms vs ~250 ms without profile); keep those gains.

| Commit | Change |
| --- | --- |
| f8f7605, dfc99e9, 55b0abf | #109/#72: PS7 Terminal profile `-NoProfileLoadTime` (7.3+), PowerShell tab title kept around Zsh launches, `ssc shell speed [on\|off]` in PowerShell and Zsh (measured during load, no startup work). In beta.8 only. |
| 4f0bcf1 | Internal prebuilds do not wait for macOS CI (`checks` without macOS, `checks-macos` apart); public releases still need it. Worked in run 49052481707. |
| e2d09cb | **Release blocker #94/#107:** `ssc default-shell restore` undoes SSC's most recent default-profile change (record field `last`), a second restore says nothing is left to undo, `restore --original` / `-DefaultShell original` and a full `-Restore` go back to the pre-SSC baseline (`previous`); old records without `last` fall back to `previous`. `ssc default shell` = `ssc default-shell` (PS and Zsh). RECOVERY.txt holds verified `-DefaultShell restore` / `original` commands for use without SSC. |
| 45966ba | **Release blocker #93:** `A) All existing distributions above` inside the existing group; `A` mixes with numbers (`A,3,4`, any case/separator), deduplicated, invalid answers refused whole, A never installs (`ConvertFrom-SscWslSelection`). |
| d40adb2 | **#94 blocker (beta.7 Fastfetch after reload):** the PATH name index was kept per PATH value, so a tool installed into a folder already on PATH stayed missing after `ssc reload`. Reload now drops the index and appends the saved user/machine PATH entries the session lacks (`Join-SscPath`). Startup unchanged. Needs physical retest of the exact sequence. |
| e87e38f..05465a8 | #110: runner (real console, PSReadLine 2.4.5) shows stock pwsh runs each pasted line on its own; `[Console]::KeyAvailable` does not help (PSReadLine reads ahead). SSC's Enter (`Invoke-SscEnter`, bound by `Set-SscPasteEnter` in the existing one-shot OnIdle action, only while Enter is `AcceptLine`) adds a line while PSReadLine's private `_queuedKeys` has keys: the block stays one input and runs once. `ssc shell paste [on\|off]`, Windows only. `Test-Paste.ps1` now a real check (stock printed; SSC direct and at idle must pass). Binding cost ~29-65 ms cold, off the startup path. Not tested in Windows Terminal on hardware. |
| 8a41ac1 | #115: in Recommended the `Install WSL now?` consent names the one-shot continuation; the separate continuation question is Read-SscRoutine (Custom asks). |
| e30320e | #107: `ssc restore`/`ssc-restore` ask `[Y/n]` (Enter yes only when typed; pipe/EOF never yes), `--all` keeps `[y/N]`. #108: keep label names `Windows PowerShell 5.1` / Terminal's PS7 only when positively identified (GUID + command line), no `; default`; summary rows at the heading's margin without blank lines; `-WithTools` hint reworded; `ssc reload` command-colored. |
| f01c092 | #94 optional: `ssc pwsh win\|local` and `--default [win\|local]` / `--reset-default` in WSL's Zsh, saved in `$_ssc_data/pwsh-target`; Windows is the default even with a local pwsh (DECISIONS row); local never a silent fallback; `pwshl`/`pwshdl`/`pwshrd` where free; help rows. Python tests only; not physically verified. |
| 8c04e75, c3db51b | #115 audit: Recommended keeps the editor preference (earlier answer, or `VISUAL`/`EDITOR`/Git `core.editor`; Nano only without one) and skips the default-profile question when new tabs open an SSC Zsh profile of a chosen environment already (Custom still asks); per-path question counts in INSTALLATION.md (from code, not hardware). |
| 0d7f1ac, 34a80f4 | #109 optional: `ssc logo label on\|off` hides/shows PowerShell's PS prompt label (marker `logo-label-off`, theme reads `SSC_SHELL_LABEL_OFF`); under `logo`, not `ssc prompt` (DECISIONS row). CI 14/14 green on 34a80f4. Left for the maintainer: WSL2 heading identity needs a new COLORS role. |
| 1bb5283, f55c676..09ec776, e84205c | #94 Explorer: `Set-SscExplorerVerb` in the PowerShell 7 setup writes HKCU `.ps1` verb `SscRunPwsh` (`-NoLogo -NoExit -File "%1"`, Store alias for MSIX), record field `explorer`, removed by `-Restore`/`-Restore -PowerShell` only while unchanged; `ssc explorer [show\|on\|off\|noexit on\|off]` via `-Explorer`. Optional script-path title deferred. Pester and the hosted native integration (runs the registered command on a path with spaces, an apostrophe and non-ASCII letters; restore removes it); the real right-click not exercised. VS Code font: docs only (#109). c3db51b: bash 3.2 empty `options` array under `set -u` when the earlier editor choice is kept (found by macOS CI). #108: `ssc default-shell zsh` and the restore replacement picker name the current default. |

Verification (later): Windows integration on 09ec776 green (all jobs); CI on c3db51b 14/14 green. Earlier: CI on 05465a8 14/14 green (Pester 5.1/7 included); Windows
integration on e87e38f 7/7 green; on 05465a8 native jobs green (paste
check passes), WSL jobs see the run. Not physically verified: everything
above. Still open: physical count of #115 questions per path; physical Explorer check of Run with PowerShell 7 (paths with spaces/Unicode, Store and MSI PowerShell).
Next internal build, when the maintainer asks: beta.9 from the head.

## Thread checkpoint on `claude/project-thread-i7nqql` (2026-12-12)

Branch `claude/project-thread-i7nqql`, from `claude/eager-faraday-6pa8sb`
(a8aa1ae), after the 2026-12-12 physical Windows round. No merge, tag,
release or reservation yet; beta.1-3 stay consumed, the next artifact is
**v1.2.0-beta.4** or higher. The physically tested build was most likely
375fe0a: its ~2 s PowerShell profile load predates 805bfce..d6e3ae5 (hosted
1870 -> 605 ms), so the physical number is not evidence about this source.

| Commit | Change |
| --- | --- |
| c2e6cbb | #107: `-Restore -Distribution NAME`, the orchestrated WSL restore and `ssc restore` in WSL Zsh remove that distribution's SSC fragment and Windows Terminal's persisted stub (pure stubs only, after a backup); a profile new tabs open is kept with a message. |
| 03b272f, e25f50a | #94: `ssc shell pwsh`/`pwsh` in WSL Zsh returns to the PowerShell it came from, else runs `pwsh.exe`; `ssc NAME`/bare distribution names; `zsh`; Terminal-default SSC Zsh as step 2 of the Zsh precedence. #72: OMP init in one process; per-PATH name set. Strict-mode fix. |
| (logo, help) | #109 bare `ssc logo` shows both settings; `default-shell show` lists SSC profiles with Terminal names. |
| 0917e45 | #93 menu: existing distributions apart from fresh installs, fresh instance under its own name (`wsl --install --name`, WSL 2.4.4+), never reusing a name. #115 Recommended/Custom across get.ps1, get.sh (`SSC_SETUP_MODE`) and install.py; inventory in INSTALLATION.md. |
| f9ec6d2 | #108 summary: counted, aligned, per-result colors, not-finished said once, short login-shell line, `changed=` markers hidden, short restore guidance with the verified offline command on its own line. |
| 36f56cb | #94 Terminal (Admin): documented upstream limitation (microsoft/terminal#13284, #11111; both open, no supported mechanism); `admin` stays. Docs and test fixes. |

Verification: local Python (test_get, test_install, test_shell,
test_default_shell, test_colors, test_privacy) passes; shellcheck clean. No
local pwsh: every PowerShell change relies on hosted Pester (5.1 and 7).
CI on c2e6cbb was green apart from macOS capacity. 0917e45 Pester found 7
stale tests and 1 help-row issue, fixed in 36f56cb (CI pending). Nothing
here is physically verified.

Open, needs the maintainer: zoxide init caching would write a cache at
startup; the maintainer decides after their own speed test (#72). #111
gate needs physical review and sign-off.

**Candidate: v1.2.0-beta.5**, source `16b04504116e6bdd200cd2c2c584ad5e89392fa7`
(product identical to 1032922: Windows integration run 49021510866, all 7
jobs pass), [Release run 49027832298](https://github.com/Hype-Cloud/sexy-shell-config/actions/runs/49027832298),
artifact `ssc-internal-v1.2.0-beta.5` (id 16640800950); BUILD.txt and all
six SHA256SUMS entries verified after download. beta.4 is reserved for
1032922 but was never built: the Release checks' macOS startup measurement
hung (since 2026-12-09, which also explains earlier unbuilt betas). That
job is now continue-on-error and step-bounded (maintainer approval
2026-12-12); faulthandler located the hang in `stop()` (fixed after the
candidate). Not physically verified.

After the candidate (not in beta.5): #90/#108 WSL platform UX (retry after
a yes, early status line in the continuation file, restart warning,
execution-policy check before scheduling the -File continuation).

After the candidate, second batch (fc606af..c006b31, not in beta.5, not
physically verified):

| Commit | Change |
| --- | --- |
| fc606af | #108: keep-current default profile is the next number and Enter (no K); one blank line before every menu heading; summary with a blank line between environments and plain `Login shell: Bash -> Zsh` (exact path for other shells); closing `Open Windows Terminal to get started` with the actual default; Recommended prints no Nano explanation; get.sh/install.py run by get.ps1 (SSC_RESULT) leave the next step and restore text to the Windows summary. |
| 647d020 | #72 CI: `stop()` keeps reading the pty until the killed shell exits (macOS waits for unread terminal output on exit; the job now failed with "did not end after SIGKILL" instead of hanging). |
| 8e5d8b2 | #109/#93: Windows Terminal's own WSL profile (WSL-written fragment GUID for the registration, else the generator v5 GUID) gets only SSC's font through an `updates` fragment (`native-<ssc guid>.json`, record kind `wsl-native`) when it is usable and the login shell is Zsh; otherwise `SSC - NAME`, with the reason. Unchanged earlier SSC duplicate removed with its stub; SSC-set default migrates; user default keeps it. Restore removes only the font fragment. default-shell, labels and profile.ps1 lookup follow. DECISIONS row. |
| c006b31 | Windows integration accepts either profile path (the runner decides). |
| 0be98b2 | Profile Pester: -ForEach key shadowed by a local variable (case-insensitive) in the new test. |
| 8f223de | **P0 #107/#94**: restore wrote the recorded earlier default back unchecked. Most likely cause of "CMD under the Ubuntu name": that GUID is a settings.json entry left from a WSL distribution that is no longer registered (removed or reinstalled); without a command line Terminal opens CMD under the entry's name. `Resolve-TerminalProfile` checks it first; invalid -> keep current, say why by name, numbered valid replacement (Enter keeps, record stays). Not physically confirmed: ask for the settings.json entry of the restored GUID (keys only) on retest. |
| 2054d30, b3787a4 | #72 (after beta.6): cherry-picked from the parallel `claude/stoic-pascal-al34dh` (f4cf980, d0c505a): `Get-SscTool` without Get-Command, one .NET PATH name index per session (hosted: missing-tool lookups 89/41/41 -> ~1 ms). That branch's ledger reserves beta.4 for c927431, which conflicts with this branch's ledger: never merge its ledger. |
| 60744c7 | `ssc default-shell NAME` shorthand for `zsh NAME`. |
| bbf46e0, e805906 | #108 (beta.6 feedback, issue body 2026-12-13): the default-profile picker lists WSL profiles, then PowerShell (SSC's PS7 profile, else Terminal's single visible PowershellCore profile, labelled "without SSC"), then "Keep the current default (<name from the effective defaultProfile>; default)". e805906 fixes `$powershell` shadowing the -PowerShell switch. |
| 2780e28, 23de015 | #108 final screen: after a success, `ssc restore` / `ssc default-shell restore` and the path of `RECOVERY.txt` (verified offline command, next to the installer copy, removed by a full restore); the ready line comes last; the full command only after a failure. |
| 23f9789 | #107: `ssc restore --offline` (local verified copy only, fails closed) and `--all` (full Windows restore) in PowerShell; strict options; Zsh accepts `--offline`. |
| 3832bc1 | #94 (required for v1.2): `ssc help COMMAND`, `ssc COMMAND help`, `--help` in Zsh (`_ssc_help_topic`) and PowerShell (`Show-SscHelpTopic`), routed before the command runs. |

Open from the 2026-12-13 issue bodies: #94 optional `ssc pwsh win|local`
(non-blocking, not started); #108 version in the keep label (omitted).

| 1280b87 | #109 root cause of beta.6's `SSC - Ubuntu`/`SSC - Debian` duplicates: WSL 2.x writes two entries in the registration's fragment (a hidden `updates` entry for the generator profile, then its own profile); SSC counted both and gave up. Entries with `updates` are now ignored. The hosted runner now uses the native profile through the whole lifecycle (integration run 49046951240, all 7 jobs). |

**Candidate: v1.2.0-beta.7**, source 1280b87a9b2f65b4a33cfc5cfe0906ed879a3077
(reservation 7945394), Release run 49047910070, artifact
`ssc-internal-v1.2.0-beta.7` (id 16647694021); BUILD.txt and all six
SHA256SUMS entries verified after download. Next internal version: beta.8.
Not physically verified.

Next, in order:
0. Maintainer's physical test of beta.7: one Terminal entry per
   distribution (native name and icon, Meslo font through `updates`),
   picker with PowerShell, the final screen, `ssc restore --offline`,
   `ssc help COMMAND`.
1. **v1.2.0-beta.6** reserved for 8f223de (CI 49034620817 and Windows
   integration 49034633841 all green, macOS startup-time included);
   Release run 49036279594, artifact `ssc-internal-v1.2.0-beta.6` (id
   16642979834), BUILD.txt and all SHA256SUMS verified; delivered. Next
   internal version: beta.7.
   #72 after beta.6, hosted windows-2025 n=10 same job: the cherry-picked
   lookup commits take profile load 978 -> 651 ms; 9cc07fb (one-time
   auto-loading preference) showed no gain and was reverted. Largest left:
   Oh My Posh init ~360 ms (one `oh-my-posh init` process per start) and
   ~230-250 ms per prompt render; caching the init script is the same kind
   of decision as zoxide caching: the maintainer's, after his speed test.
2. #90: under the default Restricted policy the -File continuation cannot
   run; now detected and not scheduled. A policy-respecting automatic
   continuation needs a maintainer decision if -File is not enough.
3. #109 retest needed physically: one entry per distribution, native
   name/icon, font applied by the `updates` fragment, restore keeps the
   native profile. WSL2 visual identity; #72 further PowerShell startup.

## Resumed Claude session checkpoint (after abfca5f, 2026-12-09)

Branch `claude/eager-faraday-6pa8sb`; this checkpoint is pushed with the
commits below. No merge, tag, release or new reservation. beta.1-3 remain
consumed; the next candidate needs **v1.2.0-beta.4** or higher, bound to a
source whose CI is green.

| Commit | Change | Verification |
| --- | --- | --- |
| 18d2fe5 | abfca5f CI 48236343949 had 3 Pester failures, all stale fixtures: GUID-less legacy fragments (scoped restore now needs identity) and the shell-zsh probe count after fd08b31. Fixtures fixed; no product change. | Hosted pending |
| 94229ca | #101 APM rule: project instruction + `ssc-handoff` skill (when to checkpoint, warnings, pending runs, no invented quota). Regenerated with pinned APM v0.39.4. | Local compile/install/audit/frozen pass; Agent configuration 48306804374 success |
| 8c1fc73 | #94: effective settings.json overrides by GUID (custom name shown; hidden, changed command line or ambiguous entry reported, never chosen); default-shell zsh discovers SSC in WSL without a fragment via bounded 5.1-safe probe and adds the minimal fragment only after a yes. | 4 new Pester cases; hosted pending |
| 270c8e1 | #72: attribution splits the 483 ms 'other profile statements' bucket per statement (scratch copy only). No optimization yet: wait for that output. | Hosted pending |
| f29b2fe | #109: modern `.wsl` distributions get the icon from WSL's own generated Terminal profile, bound to the registration GUID; else fallback. | 1 new Pester case; hosted pending |

| 881f91d | Windows integration: default-shell natively (console, verified local copy) and via the WSL bridge (show/restore). | Found two issues, below |
| 805bfce, 649a7f0, 810ed0c, ae6ab5f | #72 diagnostic then optimization: short shortcut names are looked up among loaded commands only (cmdlets are Verb-Noun); the auto-loading preference is set globally for one lookup and restored. | Pending on ae6ab5f/337df1f |
| 337df1f | #94 defect found by integration: the WSL bridge required the `version` marker, which only the PowerShell 7 part writes; WSL-only setups now use the record's current verified copy. Harness uses the runner's existing single Terminal settings file. | 2 bridge Pester cases; hosted pending |

| d6e3ae5 | #72: on Windows, one directory query per PATH folder (PATHEXT extensions only) instead of one existence check per name and extension. | Windows PowerShell Pester pass (14eb768) |
| 14eb768 | Integration diagnostics for the restore check (exit code and bytes separately). | Found the harness issue, below |
| 5090607 | Integration harness: the hosted runner's live Windows Terminal rewrote the minimal fixture in its own format after restore had set it back (restore printed success, file was 781 LF bytes with `$help`). The phase stops Terminal, uses the runner's own settings with Windows PowerShell as default, and reports a Terminal that ran. Not a product defect. | Hosted pending |

| c5e25ba | 5090607 also stopped the runner's Windows Terminal; that process hosts the hosted runner's console, so all four WSL jobs were shut down ("runner received a shutdown signal") at the phase start. The harness no longer stops it; the fixture stays the runner's own file. | Windows integration 48332668074: all 7 jobs success; restore byte-for-byte passes (2669 bytes) |

Startup evidence, hosted windows-2025, n=10 medians:

| Source | Profile load | Shortcut registration |
| --- | --- | --- |
| 29171ff (before) | 1870 ms | 1088 ms |
| 805bfce (diagnostic) | 1413 ms | 838 ms |
| 337df1f (loaded-only lookup) | 768 ms | 196 ms |
| 14eb768 (plus PATH query) | 605 ms | 94 ms |

805bfce diagnostic for the 15 names: lookup with module auto-loading
720 ms, loaded commands only 1 ms, PATH/PATHEXT scan 177 ms. Remaining larger
items: OMP init ~243 ms, zoxide ~151 ms (optimize only with new evidence).
Behavior boundary for maintainer review: a hyphenless function of an
installed but unimported module no longer blocks SSC's shortcut (USAGE.md
documents the remedy).

Hosted status on c5e25ba: every Windows integration job (native PS7
x64/ARM64, WSL Debian/Ubuntu from powershell.exe and pwsh) and every
non-macOS CI job passed. CI 48332668126's three macOS jobs (macos,
startup-time macos-15, powershell macos-15) are queued for runner capacity;
that is the only gate before reserving beta.4 for this source (or its
successor if code changes). 337df1f fixed the real bridge defect: show and
restore from WSL work on a WSL-only setup.

Local: full Python suite 405 tests, 34 skips, 2 failures that are this
container's tools only (ShellCheck 0.9 SC2015 in wsl/first-run.sh; Ubuntu
fzf too old for the integrations check), as recorded before. Color tests
pass. No local pwsh, so every PowerShell change needs hosted 5.1/7 Pester.

Next, in order:
1. Read the newest CI/Windows integration on this head; fix real failures.
2. Post the #72 startup table above (sanitized) when the WSL jobs are green.
3. Remaining #94: re-resolving renamed WSL registrations stays explicit
   re-selection (fail closed). ssc update target selection was reviewed:
   it already uses WSL registration names checked for SSC's Zsh
   (`Select-SscUpdateTargets`), never Terminal labels, so no change. #90 fine-grained optional-question continuation remains a
   documented limitation. #111 code side is complete (no uninstall, per-ID
   inspection); its gate needs physical review and maintainer sign-off.
4. When all hosted jobs are green on one source, reserve beta.4 for it in
   `.github/internal-versions.json`, run the Release workflow, download and
   verify the artifact (BUILD.txt, SHA256SUMS), then update TEST_CANDIDATE
   and #72. Until then nothing newer than 375fe0a is a verified artifact.


## Registration-bound owned Terminal profile follow-up

Scoped restore now classifies native PowerShell fragments by verified identity
rather than the reserved filename, preserving legacy WSL name collisions.
Durable pending state counts independently of RunOnce: full explicit restore
clears it, while scoped restore retains its recovery metadata/copies even when
no fonts/fragments remain. Three state regressions cover these cases. No
unfinished WSL continuation is dropped merely because its trigger was consumed.

Source review found a concrete named-instance collision: WSL powershell-7
used the native engine's powershell-7.json path. New such WSL fragments use a
GUID-derived distinct filename. An existing owned fragment with a different
actual GUID is refused, including legacy collisions, rather than overwritten
for another engine. Two Pester regressions preserve native/WSL bytes and
ownership counts. Existing ordinary filenames/GUIDs remain stable.

New fragment ownership entries include kind and the unique actual WSL
registration GUID when available. Discovery returns structured target/GUID/
label records, refuses changed launch commands, replaced bound registrations,
multi-profile owned fragments and duplicate GUID ownership, while retaining
legacy behavior for records with no registration binding. Explicit default
selection/show uses the verified stored GUID and fragment label independently;
custom labels in its choice menu include the underlying target for clarity.
No destructive provenance was relaxed, and no display-name prefix grants
ownership. Three Pester cases cover changed registration, duplicate GUIDs and
arbitrary fragment labels. Hosted 5.1/7 validation remains required.

This is incremental: native Terminal settings.json display/command overrides,
full legacy validation/migration, native default selection of independent WSL
SSC installs without fragments, and the complete shared identity contract are
still open. Do not equate fragment labels with effective GUI overrides or
claim #94 complete. This source is newer than beta.3 and needs a fresh higher
reservation once checked. No new artifact is verified.


## Reserved-build source metadata clarification

beta.3 permanently binds c29fafb232a65066b8adfa73a1705238b0e8192e in
b50ab2f51d74b5b5ac8e683f6a2b00410430b64a. Its Release run 48235310145 is
pending behind the older serialized build, not verified. TEST_CANDIDATE now
explains that a reserved build's workflow head is the reservation-only child,
while BUILD.txt identifies the exact pinned source parent. Verify against the
ledger at the execution revision, not an assumed equality to the workflow
head. The standalone checklist's handoff link now points to the repository.
This documentation follow-up is outside beta.3's exact source; any new
artifact including it requires a higher unused number. Keep all consumed
reservations even if their pending jobs are cancelled before producing bytes.


## Native startup attribution measurement follow-up

Hosted dbdd673 Windows profile Pester: 73 passed, zero failed, three skips.
Its existing noninteractive component benchmark (10 samples) measured load
median 1831 ms / p95 1982 ms and process-through-components 2675 / 2969 ms;
parent baseline 8d99d3b measured 1857 / 2585 ms and 2620 / 3444 ms. This does
not establish a meaningful improvement/regression or actual Terminal latency.
Ubuntu x64 load was 1021 / 1088 ms versus 991 / 1103 ms in that run. No safe
product optimization has yet been justified by phase evidence.

The existing Measure-Startup.ps1 now adds a no-profile process baseline and
a separate scratch-copy attribution pass (10 samples each), grouping top-level
statement costs: OMP, zoxide, PSFzf, file listing, PSReadLine, shortcut handling,
local overrides, definitions and remaining work. Instrumented timings are
explicitly separate, include timer overhead and are not compared as normal
startup performance. Canonical profile/user settings remain unchanged. Two
Pester cases verify preserved variable/function scope and refusal of invalid
source. Child/pipe waits are bounded. The first sample is labeled first, not
an asserted OS-cold boot. Hosted execution remains required; physical Terminal
first visibility/input readiness and cold/warm WSL remain open gates.


## Native WSL cancellation regression diagnosed

796620f native integration exposed a genuine pending-intent UX regression:
a successful explicit Cancel in get.sh left that target pending, so the next
ordinary invocation offered continuation while the restore harness expected
the Linux menu. It was not a frozen installer or WSL failure. Explicit Cancel
or Restore now discards only that target's pending setup intent, without
claiming it installed SSC and without deleting distro/configuration data.
Other failed/unfinished targets remain recoverable. A pending-state regression
and real-WSL assertion cover this boundary. Hosted revalidation is required;
no prompt matcher or integrity rule was weakened to hide the failure.

The preceding discovery full Python run passed: 405 tests, 35 skips,
163.172 seconds. Windows/WSL and macOS results for the latest source still
remain required before producing a verified candidate.


## Bounded initialized WSL discovery follow-up

PowerShell switching/update eligibility now refuses unknown, ambiguous,
root-only, OOBE-pending or non-WSL2 registrations before starting a probe.
Registry discovery carries the actual GUID/version without starting WSL.
The explicit read-only probe has a 15-second process deadline and one-second
pipe bound, discards output, and validates non-root execution, Ubuntu/Debian,
readable managed configuration and valid state JSON under the actual XDG path.
Plain Zsh or a lone state.json file is insufficient. Candidate switching uses
initialized registrations rather than fragment names, preserving independent
SSC installations. No startup or help probe was added. Existing switch
preference/default precedence remains, and destructive provenance is untouched.

Four isolated Linux fixtures pass for supported/XDG setup, malformed or missing
state/configuration, root and unsupported OS. Two Pester cases exercise real
bounded child success/failure/timeout and no probes for unsafe registrations;
existing switching fixtures now model registry version and mock only the
native transport. Hosted Pester must validate them. Native default-shell still
needs this discovery contract and complete registration-bound profile identity;
this focused safety change does not clear #94 or the physical gate.

Local full Python suite before this follow-up: 401 passed, 35 skips,
163.655 seconds. A new complete run covers the four added fixtures. Source
9ffc05d and later are not yet a verified versioned artifact. The queued macOS
jobs and serialized Release backlog remain external verification blockers.


## Pending platform target preservation

Pending WSL-platform targets now retain an explicitly chosen distribution even
before registration exists. Resume derives that choice from durable state,
not solely the legacy trigger file, and rejects distribution overrides outside
the saved exact scope or narrowing a saved multi-target operation. No new
registration GUID is invented for an uninstalled platform target. Pester adds
state and main-flow scope regressions; hosted validation remains required.


## Native integration failure visibility

beta.2 reservation native integration 48229814970 had one failure: Ubuntu/pwsh
reported the real-login-shell Fastfetch startup wrapper check failed. Native
PowerShell x64/ARM64, both Debian jobs and Ubuntu/5.1 passed. The wrapper
previously discarded startup_check.py output, so the exact failed assertion
cannot be established from that run; do not infer a product cause or call
this matrix green. The wrapper now prints only static failing assertion labels
using a transcript-free summary mode. A later exact-source run must establish
whether this reproduces and expose the condition without publishing machine
information. No product behavior or assertions were weakened.


## Native default-shell fallback policy

Native PowerShell default-shell now also refuses a missing or invalid local
recovery copy without silently downloading an installer. Update/restore retain
their existing version-checked fallback policy. This aligns both explicit
Terminal-selection routes with #94's latest no-automatic-download requirement.
Pester covers refusal with a downloader that must never be reached and uses
local lifecycle fixtures for native default selection. Hosted validation is
required. Other identity/discovery and physical gates remain open.


## WSL default-shell bridge follow-up

config/default-shell.sh now routes explicit WSL show/pwsh/zsh [distribution]/
restore to native Windows PowerShell, without Linux pwsh. The fixed payload
resolves the current Windows account's local state, selects the recovery copy
matching its installed version, hashes its bytes with .NET and executes those
same bytes with scoped -DefaultShell options. No profile loading, download,
elevation or second JSONC editor; --login remains Unix. Missing interop/copy
or changed bytes fail with native guidance. Closed argument parsing prevents
shell/PowerShell injection. Four POSIX fake-interop tests and three Windows
subprocess fixtures were added; CI explicitly includes the latter for 5.1/7.
POSIX helper tests: 14 pass locally. Windows execution and actual Terminal
new-tab behavior remain unverified. #94 discovery without fragments, effective
custom labels and stable WSL registration binding are still incomplete.

The preceding full Python run reached 397 tests with one failure because this
work changed the documented usage while that run was active. Its old usage
fixture is updated here; do not report the mixed-tree run as a passing source
checkpoint. A new complete run is required. No new artifact is verified.


## CI follow-up after 7eec413

Hosted CI 48231413901 passed the complete PowerShell profile, corrected
component benchmark and install.py --powershell on Ubuntu x64 and ARM64.
Windows found a real pending-state serialization defect: an empty array from
an if expression became null, then failed completed-target validation.
The array is now preserved; legacy null means no completed targets. Regression
coverage checks both, and orchestration fixtures now isolate persistence while
separate state tests exercise it. A failed recovery-copy write now explicitly
stops before starting a target, as durable continuation requires. Resume tests
supply a real pending scope rather than relying solely on the consumed trigger.
The Windows profile integration fixture now includes the deterministic GUIDs
that real legacy Terminal fragments already carried; names alone remain
ineligible. Hosted PS5.1/PS7 validation of these fixes is still pending.

The PTY reload benchmark had an unbounded output-draining loop. It now fails
after two seconds of continuous output or a closed shell, and uses a separate
reload marker so queued startup commands cannot satisfy reload readiness.
PTY cleanup kills its session process group, not only the parent shell. The
saved notice fixture records the current check time instead of zero, avoiding
an unintended background network request. The startup CI job is capped at
20 minutes; this is a harness fix, not evidence of faster product startup.
Focused local benchmark (five), semantic-color (six) and privacy (two) tests
pass. The full local suite and new hosted results must be recorded before
calling this a candidate; beta.1/beta.2 remain consumed, not verified.


## Durable continuation implementation (after beta.2 reservation)

pending-install.json is separate from the one-shot RunOnce value. It records
the owning account, exact release/archive/get.sh identity, immutable local
installer name/hash, remaining targets and registration GUIDs, completed
targets, tools option and restart stage. The ordinary installer offers
continue, explicit discard/new setup or cancel; noninteractive ordinary
reruns do not silently broaden scope. -Resume validates and executes the
recorded local installer, not latest, even if a different bootstrap was used.
RunOnce consumption leaves the pending file intact. Firmware rollback also
preserves an earlier pending file. The preferred trigger is a local immutable
loader containing the existing checksum-pinned recovery command; it uses
native file execution without bypassing policy. The complete manual command
is printed before a platform restart. A policy-blocked or missing automatic
trigger leaves manual recovery available.

Progress is written after successful core targets; repeat entry skips them.
If interruption occurs after all core targets complete but before optional
Windows integration finishes, resume reports that boundary without starting
another environment and directs an explicit new setup for optional Windows
integration. Fine-grained continuation of those optional questions remains a
limitation, not a fully satisfied #90 gate. Multiple saved WSL targets are
filtered before retry; replaced registrations, changed pins/copies, invalid
records and different accounts fail closed. Newly created registrations are
bound through the existing positive creation record. Corrupt pending data
is retained for repair; explicit Windows restore/discard removes the record.

Seven isolated pending-state tests cover missing/consumed triggers, repeated
stages, independent progress, changed registrations/accounts/bytes/pins,
failed persistence and the local policy-respecting loader. Hosted PS5.1/PS7
Pester and native integration are still required; no physical restart is
claimed. This source is newer than beta.2 and needs a new reserved version.
beta.1 and beta.2 remain consumed. Core unresolved work: WSL/native default
shell bridge and independent-profile discovery, complete identity contract,
full physical gates, final benchmark attribution and #111 sign-off. Do not
call any queued artifact a verified candidate.


## Active follow-up after ae6c3a2

394 Python tests passed (35 skips, 164.710 seconds) for the preceding local
checkpoint. edeebac profile Pester completed with 66 passes, zero failures,
six platform skips on Ubuntu; that job then failed in Measure-Startup.ps1,
not the profile. Its ordered dictionary used integer positional indexing
while adding keys. Fixed with string keys and a regression-tested statistics
helper; even medians average both middle values, p95 retains slow samples,
child processes have a 30-second timeout, nonzero exits/invalid or stderr
output fail measurement, parsing is locale-independent. Labels now explicitly
say noninteractive component/prompt-function timing, not Terminal launch.

Native icon implementation reads the exact current-user package family
(PowerShell identity or WSL registration), then its declared manifest logo
and an existing local image/scale variant. No network or Terminal-internal
resource path. Edited fragments stay untouched under existing ownership
rules. Unit fixtures added for identities, scaling, missing sources and
escaping paths. Named/imported WSL without package identity and non-MSIX
PowerShell still require a reliable source or documented fallback; physical
dropdown/tab rendering is unverified. #109 is not cleared by emitted JSON.

v1.2.0-beta.1 is permanently reserved for edeebac6120da862f74516d2be95f7ac6ac05a17
in ae6c3a23042f7b6c5372b3d4e86a80b5e2a4b702. Release run 48228965397 was
pending at the last inspection; the source benchmark failure prevents calling
it verified. Do not reuse beta.1 for this follow-up. Reserve a higher number
for the next exact source; public beta must be higher than internal numbers.
All unresolved identity/default-shell/continuation/performance/physical gates
remain open. No tag, release or destructive host experiment has occurred.


## Next checkpoint after cdf6d6f

Fixes the last observed cdf6d6f fixture failures (reload alias and automatic
incompatible-cache invalidation). New Terminal ownership records bind target,
GUID and launch command independently of display names; discovery accepts
renamed labels but refuses changed launch commands. Legacy records qualify
only with unchanged owned bytes and a uniquely known GUID. This is a focused
identity foundation, not completion of independent-profile discovery, icons,
WSL default-shell interoperability or destructive provenance review.

Internal version reservations now persist as exact source bindings in
.github/internal-versions.json, separately from expiring artifacts. Release
workflow planning can build the exact parent of a reservation-only commit,
with serialized version checks and no tags/releases. See DEVELOPMENT.md.
The ledger is initially empty: no candidate has yet been reserved or verified.
Full local suite and hosted validation must complete before recording one.


## Follow-up after f58877d (2026-12-09)

The final local f58877d suite finished: 392 tests, 35 skips, success
(161.692 seconds). Hosted native x64 and ARM64 installations succeeded in
48225095546. The full hosted candidate is not green: PowerShell profile
jobs in 48225095471 found the remaining cases addressed in this follow-up:
background preference was only initialized when OMP existed; the PS-segment
test still expected the removed color templates; a version-refusal fixture
captured success output but not Write-Host; the manual-check fixture expected
a stale cache. No downgrade execution was observed in that fixture.

Background preference now initializes independently of OMP. An incompatible
latest release atomically empties the cached offer (automatic and manual
checks), so an older Windows offer cannot remain advertised. Tests now check
the independent neutral PS segment, initialization without OMP, host-stream
refusal text and invalidated cache.

Explicit status and interactive reload add one blank line before Fastfetch;
first launch stays unchanged. Zsh uses a one-shot reload environment flag,
removed even if status is hidden. PowerShell uses its existing reload flag.

#111 now gives read-only exact-ID WinGet inventory commands for recognized
packages only. Unknown IDs get no executable command. Every dependency stays
installed; the warning explicitly covers sharing and unresolved uninstall
side effects for optional tools too. Commands use the semantic command role,
risk the warning role. No causal finding or incident reproduction is claimed.

Focused local checks: Zsh shell suite, six color tests, two privacy tests,
Bash/Zsh syntax and whitespace. No local pwsh or ShellCheck; hosted Pester
and final integration remain required. Do not mark the new source as a
verified versioned artifact. The remaining queue below still applies,
especially identity/default-shell discovery, durable continuation and version
reservations, icons, performance attribution and physical gates. Continue from
this commit without reimplementing these fixes; inspect its new CI first.


## Autonomous takeover checkpoint after 6c68d56

The physical baseline remains 375fe0a; later implementation is not physically
verified. The cancelled 6c68d56 matrices are not green. CI 48222219804 showed
real strict-mode failures in optional update-result hashtable fields, Unix
fixtures resolving chmod through an intentionally isolated PATH, and stale
help/notice fixture expectations. This checkpoint fixes those causes without
turning strict mode off. Public prerelease preflight now rejects a version
below a consumed internal prerelease, with regression coverage.

PowerShell logo background is independently selectable with
`ssc logo background on|off` (no argument reports it); default is a native
colored glyph on a neutral background. The PS segment stays neutral gray
independently of logo/color preferences. Existing monochrome and elevation
indicators remain. The clock stays removed. New Pester coverage requires CI;
no local pwsh is available and none was installed for testing.

Startup measurement now fails on a timed-out sample instead of silently
dropping it, reports p95, and defaults to ten runs. Two regression tests
verify timeout rejection and retention of a slow sample. This is PTY process
readiness evidence only, not Windows Terminal launch timing or physical WSL
cold-boot attribution. No performance gain has been measured here.

Validation: full Python run after initial baseline changes: 390 tests,
35 skips, success (163.970 seconds). Subsequent focused checks: five release
version tests, two benchmark tests, six semantic-color tests, Bash/Zsh syntax
and diff whitespace pass. Final full suite and hosted Pester/integration
must be recorded against the pushed checkpoint before declaring a candidate.

Still unfinished: identity-based Terminal/WSL discovery and WSL default-shell
bridge; durable resume state; native icons; blank-line UX; durable serialized
internal-version reservations (the new comparison alone is insufficient);
final notification/cache and optional removal review, #111 inspection UX,
and real startup attribution/optimization. No verified versioned artifact
has been produced by this checkpoint. Keep all corresponding #72 gates open,
including physical hardware and explicit #111 sign-off. Do not reuse beta
numbers, publish, merge, or weaken destructive eligibility.


Updated 2026-12-09. GitHub is authoritative; Claude's uncommitted local work
was unavailable. Resume with AGENTS.md, DESIGN_PRINCIPLES.md, DECISIONS.md,
TESTING.md and every comment on #107-#111/#72.

**Phase: stabilization. No merge, tag or release authorization.** The
integration branch remains `claude/eager-faraday-6pa8sb`, with no PR. The
maintainer's component branches, including #91, are unchanged.

Candidate for physical testing: `375fe0a` (next section);
previously `0d9a3388f6587cd3525a1903880fe27d9681ae4d`.
Later checkpoint commits change documentation only. See
[TEST_RESULTS_2026-12-09.md](TEST_RESULTS_2026-12-09.md) for the consolidated
evidence and [TEST_CANDIDATE.md](TEST_CANDIDATE.md) for the test procedure.

## Physical-test fixes (2026-12-09, resumed session)

New candidate: **`375fe0a118aaaeb608d4f7835c1be8314137b236`** on
`claude/eager-faraday-6pa8sb`; later commits touch docs only. All green on
that commit: CI 48215430078 (12 jobs), Windows integration 48215430032 (7
jobs: build, native x64/ARM64, Ubuntu/Debian WSL2 from 5.1 and 7) and Release
48215430083 (12 checks and packaging; draft release skipped, nothing
published). Artifact `ssc-test` 16242942543, ZIP sha256
`e79b44bf0f358ddec8c0adfe8258d1179b9759711ed8560b257b0f99c4a72866`:
downloaded, BUILD.txt = the commit, all 6 SHA256SUMS entries verify, the
installers pin the archive and get.sh, the launcher and TEST_CANDIDATE.md are
byte-identical to the commit's. The
`0d9a338` artifact is superseded; do not mix its files with this build.
Maintainer's 2026-12-09 decisions are rows in DECISIONS.md; the focused
retest list is in TEST_CANDIDATE.md ("Focused retest of this candidate").

| Finding | Fix (evidence) |
| --- | --- |
| #108 WSL 404 with relative artifact paths | Root cause confirmed: the launcher wrote the BASH_ENV shim through .NET, which resolves a relative path against the process directory, not PowerShell's location, so WSL got a path to nothing and real curl hit the unpublished release. The launcher now resolves paths with PowerShell's provider API, checks the files, refuses `$`/backtick paths, warns on UNC, appends to WSLENV and restores BASH_ENV/WSLENV/SSC_TEST_ARTIFACTS; the Invoke-WebRequest stand-in lives in the script's scope only. `tar` runs from inside the temp folder with relative names (ANSI code page argv). A WSL target that throws is reported for that target and the next one runs; Ctrl+C still ends the run. CI: integration from `SSC zkouška Jiří's build` (relative from 5.1, absolute from 7), native with TEMP in such a folder; Pester for relative non-ASCII launcher paths and target isolation. |
| #109 overview | Large logo only at >= 120 x 30; small logo beside, else above; none only when neither fits; long CPU names counted (Zsh and PowerShell). Python and Pester tiers. |
| #109 colors | `docs/COLORS.md` roles, `tests/test_colors.py` drift check, rule in `.apm/` (AGENTS.md regenerated). Alias values in `tips` moved from warning to secondary. Restore sections: Windows package notes as a section (title, secondary for kept items and the hint) and Linux cleanup commands in the command role, explanations secondary. |
| #109 Terminal names | Cause (from Windows Terminal's behavior, to confirm physically): Terminal keeps a copy of a fragment profile's name in settings.json, which overrides the fragment's new name. SSC renames only that copy (its GUID, exactly the old name), after a backup, compare-before-write; user names stay. Pester. |
| #109 right prompt | `time` segment (`15:04:05`, black on white, clock icon) after status and the 3-second duration, as p10k. Pester (theme and rendered). Visual parity needs the maintainer's eye. |
| #93 | Restore asks before setting the recorded shell back; no keeps Zsh and explains zsh-newuser-install and `chsh`; a later user choice is untouched (get.ps1 and install.py). |
| #94 | `ssc shell zsh` order: argument, SSC choice, WSL default with SSC Zsh, question; `--list`, `--default`, `--reset-default`; restore removes the choice. ADMIN fallback without Oh My Posh. Elevated session lacking SSC: not reproduced; likely 5.1 or another account; retest records version/account. |
| #107 | `-Restore -PowerShell` asks which profile new tabs open when SSC's was the default; closing lines say what stays and how to restore WSL offline. |
| #110 | `pwd` tip in both catalogs (no requirement, no new process). |
| #111 | Unchanged mitigation (no uninstall, per-app guidance, residual risk in research/windows-cleanup-111.md). Needs maintainer sign-off. |

CI regressions found and fixed on the way: a `$Name:` drive-qualified
variable in a get.ps1 string (parse error in 5.1; every integration job ended
at once), the console driver's `-Command` quoting with an apostrophe in TEMP,
a relative path in a byte comparison, the ADMIN check running before its
function existed, and the left-prompt test seeing the new clock.

Local (Linux container): full Python suite 351 passed, 31 skips; the
remaining failures are this container's ShellCheck 0.9 (SC2015 in
`wsl/first-run.sh`, CI's newer ShellCheck passes) and its fzf, both
pre-existing; `shellcheck get.sh install.sh` clean. No local pwsh: Pester
runs in CI only. Nothing here is physical evidence.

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
