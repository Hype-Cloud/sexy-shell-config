---
name: ssc-handoff
description: Checkpoint or resume Sexy Shell Config work across agent sessions with docs/HANDOFF.md. Use when starting work that a previous session left, after each coherent change, before long or expensive phases (test runs, compaction, session switches), when a usage or context warning appears, before a session ends, or when asked for a handoff.
---

# SSC handoff

`docs/HANDOFF.md` is a short rolling checkpoint, not a log. Policy lives in
`DESIGN_PRINCIPLES.md`, `AGENTS.md` and `docs/DECISIONS.md`; link them,
never copy them.

## Resume

1. Read `docs/HANDOFF.md`, then check it against the live state. It may be
   stale; Git and GitHub are authoritative.
   - Branch heads: `git fetch` and `git log -1` for each listed branch.
   - PRs: their state and base.
   - CI on each head: `gh api repos/OWNER/REPO/actions/runs?branch=B`.
   - New comments on the issues it names.
2. Note what changed since the handoff, and do not repeat finished research,
   audits or passing tests without a reason.
3. If another agent's handoff covers a branch, do not change that branch.

## When to checkpoint

A hard usage limit can end a session with no warning and no final turn, and
repository instructions cannot change that. A checkpoint therefore happens
throughout the work, not only at its end:

- after each meaningful, coherent change;
- before a long test run, context compaction, a session switch or another
  expensive phase;
- at once when a remaining-context or usage warning is visible, when a limit
  seems near, or before the session ends: start no new expensive work
  (implementation, research, test runs) until the checkpoint is saved.

Record pending CI run IDs and the commands that reproduce a check, instead of
waiting on every run. After the checkpoint, continue independent approved
work if budget remains. Never estimate or invent a provider quota or usage
telemetry that is not visible; add no runtime, polling service or provider
hook for this.

## Checkpoint

Commit and push coherent work to the assigned branch when that is
authorized. Never commit secrets, knowingly broken changes to a shared
integration branch or `main`, or over another agent's work; an isolated WIP
branch only when authorized and necessary. If the push fails, say exactly
where the unsaved work is and what was not saved.

Update the workstream's section of `docs/HANDOFF.md` on the branch it lives
on, and commit and push it with the work. Keep it concise and sanitized; no
redundant audits or per-message notes. Keep each section to what a fresh
session needs:

- **Branches and PRs:** a table with branch, base, PR, state and head SHA.
- **Done:** behavior, one line per item, with the PR.
- **Verification:**
  - by kind: source review, automated (local or CI, and which jobs),
    VM or container, physical hardware;
  - what was not run, and why;
  - never claim hardware validation that did not happen.
- **Decisions:** taken ones go to `docs/DECISIONS.md`; list the open ones
  here with the issue.
- **State:** actual branch and head, pending CI runs by ID, changes that are
  uncommitted or unverified and how to recover or reproduce them, and failed
  attempts worth not repeating.
- **Next steps:** exact and ordered; the blockers name what is missing
  (permission, hardware, a maintainer decision).

Then update the PR descriptions and issues the work touched. Concurrent
workstreams each get their own section, so agents do not overwrite each
other's state.
