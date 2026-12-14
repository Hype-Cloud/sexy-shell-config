# Development and releases

[← Back to the README](../README.md)

See [SSC architecture](ARCHITECTURE.md) for the component map and diagrams of
installation, recovery, platform integration, cleanup, releases, update checks
and shell configuration.

## Layout

- `get.sh`: the one-line installer attached to each release. It asks the
  questions, installs Homebrew and Python where needed, downloads and verifies
  the release archive, and runs `install.py`.
- `install.py`, `install.sh`, `terminal_setup.py`: the installer itself, with
  backups, rollback, recovery and restore. `alias_import.py` reads the aliases
  of the configuration before SSC as text, never running it (issue #10).
  `cleanup.py` records what SSC installs and prints the removal commands after
  a restore (issue #16).
  `vscode_font.py` is `ssc vscode` on macOS and Linux (issue #109).
  `dependencies.json` holds every pin and package name `install.py` uses, and
  `dependencies.py` checks it strictly and observes what a computer has
  (issue #74). Change a pin or package name there only; tests compare the
  copies `get.sh` and `get.ps1` keep. See
  [Dependency manifest](architecture/dependencies.md).
  `touch_id.sh` (POSIX sh, so `get.sh` can run it before Python exists) is
  SSC's only code that reads or changes PAM: Touch ID for sudo, one marked
  line in `/etc/pam.d/sudo_local` (issue #34). `ssc touch-id`, `get.sh` and
  `install.py` all run it. Every change is staged and checked before sudo
  runs, and the root command writes only while `sudo_local` is unchanged.
  Tests set `SSC_PAM_DIR` to a fake folder and use a fake sudo (and fake
  failing tools for the fail-closed cases); no test reads the real
  `/etc/pam.d`.
- `config/`: the managed shell configuration (`zshrc`, `zprofile`, `tips.zsh`,
  `extras.zsh`, `p10k.zsh`, Fastfetch layouts).
- `fonts/meslo/`: the MesloLGS NF fonts. `macos/`: the Apple Terminal font
  script.
- `config/powershell/`: the PowerShell 7 profile and its Oh My Posh theme
  (issue #38), deployed by `get.ps1` on Windows and by `install.py
  --powershell` on macOS and Linux; see
  [PowerShell 7 profile](#powershell-7-profile-issue-38-draft).
- `.apm/`, `apm.yml`, `apm.lock.yaml`, `AGENTS.md`, `CLAUDE.md`,
  `.agents/skills/` and `.claude/skills/`: instructions and skills for coding
  agents that work on SSC (see [Agent configuration](#agent-configuration)).
  SSC itself does not use them, and `.gitattributes` keeps them out of the
  release archive.
- `tests/`: the regression tests.
- `get.ps1`: the Windows installer (issues #6 and #38), attached to each
  release from v1.2.0 on, with its tests in `tests/windows/` (see
  [Windows tests](../tests/windows/README.md)). `wsl/first-run.sh`: what
  `get.ps1` runs as root in a new WSL distribution before and after its own
  first-run setup (issue #93), shipped in the release archive.
  `research/one-command/`: the one-command research with its detection proof
  of concept (issue #7); see [the research notes](../research/one-command/README.md).
  `research/wsl-first-run/`: how WSL, Ubuntu and Debian run a new
  distribution's first run, with sources and test evidence (issue #93).
- [`COLORS.md`](COLORS.md): the semantic color roles every SSC message uses,
  with their shades per platform and the exceptions; `tests/test_colors.py`
  keeps code and table in step (#109).
- [`HANDOFF.md`](HANDOFF.md): the current state of the Windows installer work
  for the next session or contributor: branches, PRs, decisions, open tests.

## Commands and shortcuts

SSC's commands live under one dispatcher, `_ssc_command` in `config/zshrc`,
reachable as `ssc` and `sexy-shell-config`. Shortcuts such as `tips` or
`ssc-update` are thin entries that forward to it with `"$@"`, so arguments and
exit codes pass through unchanged.

- Add a shortcut with `_ssc_alias NAME='VALUE' # Description` (an alias; the
  comment feeds `tips` and `aliases`; `_ssc_alias -s EXT=...` for a suffix
  alias) or `_ssc_want function NAME 'BODY'`.
  Never with a plain `alias` or function definition: `_ssc_register` defines
  them after plugins and `~/.zshrc.local`, only where the name is free (no
  alias, function, builtin, keyword or `PATH` command, and not in
  `ssc_skip_shortcuts`). The first entry for a name wins, so the main
  configuration's entries come before `extras.zsh`.
- Every SSC command ships with its help (#94): a topic in `_ssc_help_topic`
  (`config/tips.zsh`) and in `Show-SscHelpTopic`
  (`config/powershell/profile.ps1`), with only the forms that work on that
  platform, and a row in `ssc help`. `ssc help TOPIC`, `ssc TOPIC help` and
  `ssc TOPIC --help` reach it before the command runs, so help never has a
  side effect. Wrappers that pass arguments to other programs (`o`, `ll`)
  are not routed.
- `ls` and `cd` are the only names SSC replaces on purpose. Keep that list
  short; a new unqualified name needs a reason, and a new command belongs
  under `ssc` first.
- **Never add `ssc install`.** `ssc install` is Stata's package command, and
  people paste it from Stata guides. SSC rejects it with a pointer to
  `ssc update`; keep it that way.
- Messages that name a command use `_ssc_name COMMAND SHORTCUT...`, which sets
  `REPLY` to the first form that works in this shell: a shortcut, `ssc
  COMMAND`, `sexy-shell-config COMMAND`, or `_ssc_command COMMAND`. A tip that
  depends on a shortcut uses the `cmd:NAME` requirement.
- The lookup is pure: `_ssc_free` reads Zsh's tables (`aliases`, `functions`,
  `builtins`, `reswords`, `commands`) and runs nothing. Sourcing `~/.zshrc`
  again first removes SSC's own definitions that are still unchanged
  (`_ssc_release`), before plugins and `~/.zshrc.local` load, as in a new shell.
- The startup tip is chosen before plugins and `~/.zshrc.local` load, for the
  Powerlevel10k instant prompt. A `cmd:NAME` tip is skipped when the name is
  taken so far, appears on an alias, function, `unalias` or
  `ssc_skip_shortcuts` line of `~/.zshrc.local` or as `NAME()` there (read,
  never run), or was taken when the last interactive shell started
  (`~/.local/share/ssc/shortcuts-taken`, written only when it changes).
- Imported aliases (issue #10) use this: `~/.ssc-imported-aliases.zsh` is
  sourced after plugins and before `~/.zshrc.local` and `_ssc_register`, so its
  names win over SSC's shortcuts, and `~/.zshrc.local` wins over both. The
  installer finds conflicts statically: `shortcut_rows`, the `_ssc_want
  function` lines and the Oh My Zsh files, read with the same parser
  (`ssc_names`). `alias_import.parse` must stay conservative: anything it
  cannot read with certainty is skipped with a reason, never guessed.
  `config/zshrc` sources the file only through the glob qualifier
  `(#qN.U^IW)` (plain file, owned by the user, not group- or world-writable),
  and removes aliases whose name `~/.zshrc.local` defines as `NAME()` before
  sourcing it (read with `$(<file)`, which does not fork), because Zsh would
  expand the alias in the definition. Test inputs adapted from other projects
  are listed in `THIRD_PARTY_NOTICES.md`, which ships in the release archive.
- Update notices (issue #12) live in `config/zshrc`, before the startup
  screen. Startup only reads `~/.local/share/ssc/version` (written by
  install.py when get.sh runs it) and the files in `~/.local/share/ssc/updates` (`latest`, `checked` with the
  number of failures in a row, `dismissed`, `notify-off`) with `read` and a
  glob qualifier for the age: no process starts unless a check is due. The
  check runs as `_ssc_update_check_auto &!` with all output discarded, under a
  `mkdir` lock that expires after 10 minutes and that it re-checks
  `_ssc_update_due` under (so `notify off` stops a scheduled check), and asks only for the redirect
  of `releases/latest` (`curl -q`, no body, 10-second limit). Every version
  read from GitHub or from these files must match the release tag format
  before it is compared (number by number) or printed. The folder must match
  `(#qN/U^IW)`; files are written with `mktemp` in it and `mv` over the old
  one (not `$$`, which background jobs and the shell share), never into a
  folder; a `checked` that is not a plain file stops automatic checks. A
  failure count outside 0–99 reads as 0, so no arithmetic warnings. Tests replace curl
  with a fake that logs its arguments: no test may reach the network.
- A future PowerShell port can keep the same model: one `ssc` function with
  subcommands, and shortcuts defined only where `Get-Command NAME` finds
  nothing.

## Prompt logo colors (issue #9)

The prompt's OS icon (Powerlevel10k's `os_icon`) takes its colors from
`_ssc_logo_pairs` in `config/zshrc`: one `'FOREGROUND BACKGROUND'` entry
(256-color) per system, keyed by `ID` in `/etc/os-release` on Linux and by the
lowercased platform elsewhere (`darwin`). `mono` is SSC's default pair, the
one `config/p10k.zsh` sets; a system without an entry gets it. To color
another distribution or platform, add one entry with at least 4.5:1 contrast
between its two colors, and a test case in `tests/test_shell.py`; nothing else
changes. SSC applies the colors after `~/.p10k.zsh` loads and only while that
file still uses one of the pairs in the table, so colors a user chose stay.
`logo background off` (`~/.local/share/ssc/logo-background-off`) selects the
`SYSTEM-glyph` pair where present; otherwise the normal fallback applies.
The table includes both styles so toggling still recognizes SSC-owned colors.
Keep at least 4.5:1 contrast for each pair. The existing background stays the
default pending visual review.
`logo color off` (`~/.local/share/ssc/logo-color-off`) and `NO_COLOR` select
`mono`.

## What SSC installed, and removal commands (issue #16)

- **Recording:** each installer step that installs something calls
  `cleanup.record(data, CHANNEL, names, **details)` with only the names that
  were absent before and present afterwards, also when the step fails
  partway (`finally`). `get.sh` passes what it installed before `install.py`
  runs as `--installed-by-get=homebrew|command-line-tools|python-apt|python-brew`.
  The inventory is `complete` only when it starts with the first
  installation; records of a component that is gone when SSC next installs
  are dropped. What `get.sh` installed is not recorded if the run stops
  before `install.py` starts; such components are then treated as
  pre-existing (never offered), on purpose, rather than adding a second
  record in `get.sh`.
- **Shared logic** (`cleanup.summary` and `cleanup.render`): groups the
  records by channel, asks the channel's adapter what is still installed, keeps
  the adapter's `shell_package` (always) and `protected` names out, asks the
  adapter which others must stay (`kept`), and renders its command with
  `shlex.join`. iTerm2 is always a separate command. Nothing is ever executed
  except the adapters' read-only queries (`dpkg-query`, `apt-get -s`,
  `brew info --json=v2 --installed`, `brew list --cask`).
- **An adapter** is a class with `title`, optional `note`, `protected`
  (`{name: reason}`), `shell_package`, and four methods: `supported()`,
  `present(names)` (`None` when the query fails: restore then says it could
  not check), `kept(names)` (`{name: reason}`) and `command(names)`
  (an argv, or `None` when no safe command exists, in which case the items
  are listed with that reason). A channel without an adapter, or whose
  adapter is not supported on this computer, is never offered.
- **Adding a distribution** (for example Arch with pacman or Fedora with DNF,
  in line with the community proposal in #8): write the adapter next to `Apt`
  in `cleanup.py` (installed state from the package database, dependencies
  from the package manager's own simulation), add it to `adapters()`, record
  its installs in the installer step for that distribution, and add tests
  with a fake package manager as in `tests/test_cleanup.py`
  (`test_a_new_channel_needs_only_an_adapter` shows that the shared logic
  needs no change). Review package names and commands like any privileged
  installer change.

## Maintaining architecture diagrams

The contributor changing a documented component checks the affected pages
with the code review. Use GitHub's **Files changed** tab or
`git diff --name-only origin/main...HEAD` to match changed paths against the
[architecture index](ARCHITECTURE.md#detailed-architecture). For example, a
change in `cleanup.py` prompts a look at the cleanup page. If the inventory
flow and adapter contract still match, leave the diagrams alone.

- **Meaning.** Trace the depicted behavior against the implementation and
  relevant tests, including any changed failure or recovery paths. Update the
  affected diagram in the same PR when the architecture changes. Add a new
  platform or module to the existing index row if it fits there. Keep the
  page's source links current when files move.
- **Structure.** Open changed source and test links to check that the targets
  still exist and are relevant. Links and the path map help locate the
  implementation. A path match flags a review candidate and cannot tell
  whether the diagram has drifted.
- **Syntax and rendering.** Preview changed Mermaid blocks on GitHub and
  check that branches, labels and arrows are readable. The preview checks how
  the diagram renders. The existing CI and release checks cover code,
  behavior, security and packaging. Diagram review is advisory and does not
  add a CI or release gate.

Prefer diagrams that explain stable responsibilities, handoffs or recovery
decisions. Use the existing page and add a diagram only when it answers a
question more clearly than the surrounding text or source. If a diagram
takes more time to maintain than it saves in reading or review, simplify
it, replace it with a short explanation, or remove it and clean up its links.

## Tests

```sh
python3 -m unittest discover -s tests
shellcheck get.sh install.sh
```

After installing into a test `HOME`, `python3 tests/startup_check.py` drives
real login shells through a pseudo-terminal and checks the startup overview
with Powerlevel10k's instant prompt, `reload`, `status`, the compact layout and
non-interactive shells. CI runs it on macOS and Linux, followed by
`python3 tests/check_dependencies.py`, which prints what the installation
resolved (versions, sources, CPUs; no paths) and fails when a checkout is not
at its pin.

`tests/test_checkouts.py` replaces a checkout with real Git against a local
upstream (`file://`, `uploadpack.allowAnySHA1InWant`), laid out as v0.1.0 to
v1.1.0 left it, and checks bytes and digests after each failure, interruption
and recovery. A pin bump needs no test change there: the tests bring their own
commits.

**What tests may change: files in their own temporary `HOME`, nothing
else.** A test `HOME` does not hold packages or system settings, and
`--skip-deps` is only an argument that a script can lose on the way (on
2026-12-06 `get.sh` dropped it in a follow-up run and a test installed a
real Homebrew formula). So every test module first imports
`tests/sandbox.py`, which sets `SSC_TEST_SANDBOX`, an environment variable
that every child process inherits:

- `install_dependencies` in `install.py` stops before Homebrew or APT runs,
  and `install.py` refuses `--macos-terminal`, `--iterm2-profile` and
  `--with-iterm2` (outside `--dry-run`);
- `touch_id.sh` stops unless `SSC_PAM_DIR` names a fake folder;
- in the Pester tests, `get.ps1`'s `Invoke-NativeConsole`, which every
  WinGet, WSL and App Installer change goes through, throws instead of
  running; the scripts that install for real on Windows run only when
  `GITHUB_ACTIONS` is `true`.

A test that fakes those steps entirely turns the variable off for that call
only (`mock.patch.dict(os.environ, SSC_TEST_SANDBOX="")`). A test that builds
a child's environment from scratch adds `sandbox.ENV`. As a second line, the
test run fails at exit when Homebrew's `Cellar` or `Caskroom` or dpkg's
status file changed while it ran (also when you installed something yourself
meanwhile: run it again). `test_install.py` checks that every test module
imports `sandbox`.

**A test `HOME` on a Mac isolates files, not settings.** macOS keeps app
preferences per user account, not per `HOME`: `defaults` and AppleScript
reach the real iTerm2 and Apple Terminal settings whatever `HOME` says.
`--iterm2-profile`, which `get.sh` adds when iTerm2 is installed, and
`restore` (and `uninstall`) read and may write iTerm2's default profile, and
`--macos-terminal` changes Apple Terminal profiles. On your own Mac, test
with `./install.sh` and without those options, or in a separate macOS user
account or virtual machine. Fonts, the iTerm2 profile file and everything else
go into the test `HOME`.

## PowerShell 7 profile (issue #38, draft)

`config/powershell/profile.ps1` and `ssc.omp.json` are the canonical
PowerShell 7 profile and Oh My Posh theme for Windows, macOS and Linux (WSL
included). On Windows, `get.ps1` installs them for the PowerShell 7 target
(see [platform and dependencies](architecture/platform-and-dependencies.md#windows-installer-issues-6-and-38)):
in `%LOCALAPPDATA%\Sexy Shell Config\powershell`, loaded by a marked block at
the top of PowerShell 7's own profile. On macOS and Linux, `install.py
--powershell` (asked by `get.sh` when a native `pwsh` is found, remembered in
`powershell.json`) copies them to `$data/powershell` and adds the same kind of
block, placed by `get.ps1`'s own functions run through `powershell_block.ps1`
inside install.py's transaction. Restore removes the block in Python, without
pwsh, and only while it is exactly as SSC wrote it. As on Windows, the record
keeps the SHA-256 of SSC's two files: they are replaced or removed only while
they still match, and what cannot be taken out stays recorded for the next run. Oh My Posh comes from Homebrew on macOS; Linux has no APT package, so
PowerShell keeps its own prompt there unless the user installs it.

- Starting a shell runs nothing from the network (the theme turns Oh My
  Posh's update check off) and changes nothing outside the session. Oh My
  Posh, zoxide, eza, Fastfetch, fzf with PSFzf and Terminal-Icons are each used
  only when installed.
- PowerShell's own conventions: `cd`, `ls` and `Get-ChildItem` stay as they
  are. zoxide adds `z` and `zi`; `l`, `ll` and `la` list with eza or, without
  it, return `Get-ChildItem`'s objects.
- Like `_ssc_alias`, SSC's shortcuts (`ssc`, `status`, `logo`, `l`, `ll`, `la`,
  `docs`, `o`) are defined only where the name is free, after
  `profile.local.ps1` has loaded, so the user's own definitions win.
  `$SscSkipShortcuts` in that file skips names. Aliases and functions that
  the rest of the profile defines later replace SSC's anyway (an alias comes
  first), and so do functions of a module it imports. A function would hide
  a cmdlet or a program, so at the first idle moment at the prompt
  (`PowerShell.OnIdle`, from PSReadLine) SSC removes a shortcut of its own
  where the profile brought in such a command later (issue #65). Without
  PSReadLine that check does not run. A module that is never imported, only
  loaded on first use, cannot be seen: list its command in
  `$SscSkipShortcuts`. `ssc update` and `ssc restore` come
  with the installer.
- `status off` and `logo color off` use the same files as Zsh in SSC's data
  folder (on Windows `%LOCALAPPDATA%\Sexy Shell Config`). With `NO_COLOR` the
  logo is monochrome. The overview shows only when pwsh starts without a
  command or script.
- Windows PowerShell 5.1 ignores the profile: it starts the Windows installer
  but is not a managed shell.

The reference projects named in #38 were reviewed at
[TerminalNinja `3c45b9c`](https://github.com/naufalkmd/terminal-ninja/tree/3c45b9c72d70171ee477bf63b2d2014c85eda9e4),
[renemarc/dotfiles `7bbbfdc`](https://github.com/renemarc/dotfiles/tree/7bbbfdc2ed95732b01a4078c93deeaf016a3e12e),
[Excalith Dotfiles `fbe580c`](https://github.com/excalith/.dotfiles/tree/fbe580c991eb3ffa632bbc4ae5783b8ea41457cc)
and [Squintless `57497cf`](https://github.com/sameer-zahir/squintless/tree/57497cfa74dd53e7bc08022ef9c7d796018532a9)
(all MIT). No code was copied. Adopted patterns: set up only the tools that
are installed, and keep PSReadLine's predictions in their own `try` because
they fail in some hosts (Squintless); a separate local file for personal
settings (renemarc/dotfiles); target objects with an ID and a label for the
later environment menu (TerminalNinja). Not adopted: installing fonts or
modules at startup, bundled module binaries, Starship, and WSL interop
commands as substitutes for native tools.

Run the profile's tests with PowerShell 7 and Pester 5:
`Invoke-Pester -Path tests/powershell`. CI runs them, and on macOS and Linux
`install.py --powershell` with the system's own `pwsh`, on Ubuntu x86-64 and
ARM64, macOS and Windows. On ARM64 it fails unless `pwsh` is an ARM64 build.

## Continuous integration and releases

`.github/workflows/ci.yml` runs the tests on macOS and in Ubuntu and Debian
containers for branch pushes and pull requests. `bootstrap-macos.yml`
installs SSC with `get.sh` on a macOS runner whose Homebrew was moved away.
`tests/test_upgrade.py` installs v1.0.0 and v1.1.0 with their own installers
from their tags into a scratch home, updates them with the current one, starts
the new shell and restores without the network; the macOS job fetches those
two tags for it, and without them it is skipped.

A `vMAJOR.MINOR.PATCH` tag runs the release workflow, which repeats the checks
and creates a draft release with the archive, the rendered `get.sh` and
`get.ps1`, and `SHA256SUMS`. `get.ps1` pins the rendered `get.sh` and the
archive by their SHA-256; the workflow checks the three pins, that it is
ASCII only, and that it parses. Archives are built with `git archive` and are byte-for-byte
reproducible from the tag. The workflow also scans the archive for secrets and
checks it for private data before rendering `get.sh` with the archive's
SHA-256.

A tag on a commit whose message contains `[skip ci]` starts no workflow. For
such a tag, run the release workflow by hand (`workflow_dispatch`) with the
tag as input: it checks out exactly that tag, runs the same checks and creates
the draft release. Without a tag it builds a `v0.0.0` test archive, kept as a
workflow artifact. On the temporary integration branch
`claude/eager-faraday-6pa8sb`, a push also builds only the v0.0.0 test artifact
and runs Windows integration. The draft-release step is restricted to tags
or an explicit tagged manual run; a branch test cannot create a release.
The artifact includes a source SHA, matching helper and hardware checklist.
A draft is published only by hand.

**Internal builds (#108).** To test real upgrades (v1.1.0, or an earlier
internal build, to the candidate), run the release workflow by hand on the
branch with `internal_version` set to a pre-release version, for example
`v1.2.0-beta.3`, and no tag. It builds that branch's head with that version,
renders and checks the installers exactly as for a release, and keeps them
only as the workflow artifact `ssc-internal-VERSION`, whose `BUILD.txt` marks
it as a DEV internal build: no tag, no draft, no release, and GitHub's latest
release does not change. Before building, `tests/release_versions.py` refuses
a version that a tag or an earlier internal build already has, one that is
not above every earlier pre-release of its X.Y.Z (tagged or internal), and one
whose X.Y.Z is already released; a tagged release is refused a version that
an internal build used, so one version never names two sets of bytes. Choose
the next number after the last one recorded in `docs/HANDOFF.md` and #72.
`tests/windows/Start-GetPs1.ps1` serves the version that the artifact's
`get.ps1` names, and only the three files its `SHA256SUMS` lists. Product
version checks are unchanged: an internal build upgrades older versions and
is refused over a newer one. Pushes to the branch still build `v0.0.0`.

To release: update `CHANGELOG.md`, merge to `main` and wait for CI, tag that
commit (`git tag -a vX.Y.Z -m "Sexy Shell Config vX.Y.Z"`), push the tag,
check the draft release, its `SHA256SUMS`, `get.sh` and `get.ps1`, then
publish it.

A pre-release for testers takes the same path with a `vX.Y.Z-beta.N` or
`vX.Y.Z-rc.N` tag (N from 1). Its draft is marked as a pre-release; keep it
marked when you publish, so GitHub's latest release, which `ssc update` and the
update notice use, stays on the last stable version. Testers install it with
that release's own `get.sh`. A later `ssc update` moves them to the next
stable release once it is newer, and never back to an older one.

## Agent configuration

The instructions and skills for coding agents that work on SSC are managed
with [APM](https://github.com/microsoft/apm), Microsoft's Agent Package
Manager (Apache-2.0), for Claude Code and Codex. It is a development tool
only: SSC neither installs nor runs it. `apm.yml` declares no packages;
everything is SSC's own.

- `.apm/instructions/project.instructions.md` holds the instructions: design
  principles, architecture documentation, tests, and the rules for shell and
  PowerShell scripts. `apm compile` writes them to `AGENTS.md`, which Codex
  reads, and a `CLAUDE.md` that imports it for Claude Code, so each agent
  reads every rule once. They have no `applyTo` glob: APM would also write a
  scoped rule to `.claude/rules/`, where Claude Code would read it a second
  time (APM 0.39.4).
- `.apm/skills/NAME/SKILL.md` holds the skills: `ssc-checks` (run the checks
  and report them), `ssc-platform-change` (what must agree when SSC supports
  a new platform or package manager), `ssc-release-prep` (prepare a release
  up to the maintainer's approval), `ssc-handoff` (checkpoint and resume work
  with `docs/HANDOFF.md`) and `ssc-review` (an independent risk-based review,
  #97). `apm install` copies them to
  `.claude/skills/` for Claude Code and `.agents/skills/` for Codex, and
  records their hashes in `apm.lock.yaml`.
- Commit the sources, the generated files and the lockfile together; never
  edit the generated files by hand.

After a change, with APM v0.39.4 (the version CI pins,
[installed](https://microsoft.github.io/apm/getting-started/installation/)),
compile first, so that `apm install` finds the instructions in `AGENTS.md`
and writes no copy to `.claude/rules/`:

```sh
apm compile
apm install
apm audit --ci
```

The agent configuration workflow (`.github/workflows/agent-config.yml`) runs
when these files change. It installs APM v0.39.4 with a pinned SHA-256 and
fails when the sources, the generated files and the lockfile disagree, or
when `.claude/rules/` exists, or when the release archive (`git archive`)
would contain any of these files. It is not part of the release checks. Update the
pinned version and checksum there before anyone commits a lockfile from a
newer APM.

## Branches

`variant/clt-bootstrap` keeps the earlier bootstrap that installed Apple's
Command Line Tools before Homebrew. It is a fallback and is not part of the
current release.


### Durable internal build reservations (#108)

Internal versions are permanently bound to exact source commits in
`.github/internal-versions.json`. Never remove or change a consumed entry,
including after an artifact expires or a build fails. No tag or release is
created. Reserve only one version per source commit; use a new version and
source for different bytes. The release workflow serializes builds and checks
both the durable ledger and existing tags/artifacts. Public prereleases must
be higher than consumed internal versions.

After a tested source commit is pushed, a separate reservation-only commit
may append `"v1.2.0-beta.N": "FULL_SOURCE_SHA"` for its immediate parent.
That push plans an artifact-only build of the exact parent, running the
existing checks against that same source. Other pushes remain v0.0.0 tests.
Alternatively dispatch Release with both `internal_version` and the matching
full `internal_source`; never use the `tag` input for this. A retry may only
rebuild the same pinned source, never assign different bytes to that version.
Check the Actions source SHA, BUILD.txt, all checksums and skipped draft-release
step after downloading. The reservation commit is workflow metadata, not the
candidate's source commit. An empty ledger reserves nothing.
