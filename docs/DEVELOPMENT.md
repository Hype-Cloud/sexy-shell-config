# Development and releases

[← Back to the README](../README.md)

## Layout

- `get.sh`: the one-line installer attached to each release. It asks the
  questions, installs Homebrew and Python where needed, downloads and verifies
  the release archive, and runs `install.py`.
- `install.py`, `install.sh`, `terminal_setup.py`: the installer itself, with
  backups, rollback, recovery and restore. `alias_import.py` reads the aliases
  of the configuration before SSC as text, never running it (issue #10).
- `config/`: the managed shell configuration (`zshrc`, `zprofile`, `tips.zsh`,
  `extras.zsh`, `p10k.zsh`, Fastfetch layouts).
- `fonts/meslo/`: the MesloLGS NF fonts. `macos/`: the Apple Terminal font
  script.
- `tests/`: the regression tests.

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
  screen. Startup only reads `~/.local/share/ssc/version` (written by get.sh)
  and the files in `~/.local/share/ssc/updates` (`latest`, `checked` with the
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

## Tests

```sh
python3 -m unittest discover -s tests
shellcheck get.sh install.sh
```

After installing into a test `HOME`, `python3 tests/startup_check.py` drives
real login shells through a pseudo-terminal and checks the startup overview
with Powerlevel10k's instant prompt, `reload`, `status`, the compact layout and
non-interactive shells. CI runs it on macOS and Linux.

## Continuous integration and releases

`.github/workflows/ci.yml` runs the tests on macOS and in Ubuntu and Debian
containers for branch pushes and pull requests. `bootstrap-macos.yml`
installs SSC with `get.sh` on a macOS runner whose Homebrew was moved away.

A `vMAJOR.MINOR.PATCH` tag runs the release workflow, which repeats the checks
and creates a draft release with the archive, the rendered `get.sh` and
`SHA256SUMS`. Archives are built with `git archive` and are byte-for-byte
reproducible from the tag. The workflow also scans the archive for secrets and
checks it for private data before rendering `get.sh` with the archive's
SHA-256.

## Branches

`variant/clt-bootstrap` keeps the earlier bootstrap that installed Apple's
Command Line Tools before Homebrew. It is a fallback and is not part of the
current release.
