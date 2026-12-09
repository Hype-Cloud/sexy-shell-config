---
description: Rules for every change to Sexy Shell Config (SSC)
---

## Design principles

`DESIGN_PRINCIPLES.md` is the binding baseline for all further development of
SSC. Read it and apply it when designing, implementing and reviewing changes.
It is the single source of truth for these principles: refer to it rather than
restating or copying them elsewhere.

Accepted technical decisions are in `docs/DECISIONS.md`; do not undo one
without a new maintainer decision.

## Architecture documentation

When a change affects documented architecture, use the diagram maintenance
guide in `docs/DEVELOPMENT.md` (section "Maintaining architecture diagrams") to
find and review the affected diagrams against the implementation.

## Tests

Run the checks for every change (the `ssc-checks` skill, or the "Tests"
section of `docs/DEVELOPMENT.md`), and add regression tests for changed
behavior. Never run the installer against your own `HOME`. On a Mac a test
`HOME` isolates files, not settings: read that section before running the
installer with terminal options.

## Colors

Color SSC's own output only by meaning (principle 1 in `DESIGN_PRINCIPLES.md`),
with the semantic roles in `docs/COLORS.md` (title, command, secondary,
success, warning, error...): never pick a color for a new message. A new role
or shade changes that table, the code and `tests/test_colors.py` together.
Other programs' output, the prompt and the documented exceptions keep their
own colors.

## Privacy in public material

Issues, comments, pull requests, commits, research notes, test evidence,
screenshots and diagnostics are public. Sanitize them: leave out user names,
host and computer names, personal paths, hardware serials and other
fingerprints, network configuration (addresses, MACs, SSIDs, adapters) and
registration GUIDs, exact timestamps of a person's incident, and raw logs;
summarize what they show instead. Publish any of these only with the
maintainer's explicit approval for that item.

## Shell scripts

- `get.sh` and `install.sh` run with the system's bash: on macOS that is bash
  3.2. Use no newer bash features, such as associative arrays, `mapfile`,
  `${var,,}` or `&>>`.
- `touch_id.sh` is POSIX sh, because `get.sh` runs it before Python exists.
- Keep `shellcheck get.sh install.sh` clean. A disabled check says why in the
  same comment.

## Checkpoints and handoff

Use the `ssc-handoff` skill proactively, not only at the end of a session: a
provider limit can end a session without a final turn. Keep a recoverable
checkpoint after each coherent change and before long or expensive phases,
and when a usage or context warning appears, stop starting new work and
checkpoint first. The skill holds the procedure.

## PowerShell scripts

- Code that Windows PowerShell 5.1 runs, such as the Windows installer,
  supports 5.1 and PowerShell 7; test both. Code for PowerShell 7 only,
  such as a profile, returns early in 5.1.
- A script run as `irm URL | iex` runs in the user's own session: never call
  `exit`; return, and set `$global:LASTEXITCODE` where a caller needs a code.
- Keep the files ASCII only. Windows PowerShell 5.1 decodes downloaded and
  BOM-less files with a legacy code page.
- Never bypass or change the execution policy, and never use
  `-EncodedCommand`.
- Compute hashes with .NET `SHA256`: `Get-FileHash` cannot load in Windows
  PowerShell 5.1 started from PowerShell 7.

## Agent configuration

`AGENTS.md`, `CLAUDE.md` and the skills in `.agents/skills/` and
`.claude/skills/` are generated from `.apm/` with APM. Change the files in
`.apm/` and regenerate them as described in `docs/DEVELOPMENT.md` (section
"Agent configuration"); never edit the generated files.
