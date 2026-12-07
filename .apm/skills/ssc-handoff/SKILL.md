---
name: ssc-handoff
description: Checkpoint or resume Sexy Shell Config work across agent sessions with docs/HANDOFF.md. Use when starting work that a previous session left, before a session ends or runs low on usage, or when asked for a handoff.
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

## Checkpoint

Update `docs/HANDOFF.md` on the branch it lives on, and commit and push it
with the work. Keep each section to what a fresh session needs:

- **Branches and PRs:** a table with branch, base, PR, state and head SHA.
- **Done:** behavior, one line per item, with the PR.
- **Verification:**
  - by kind: source review, automated (local or CI, and which jobs),
    VM or container, physical hardware;
  - what was not run, and why;
  - never claim hardware validation that did not happen.
- **Decisions:** taken ones go to `docs/DECISIONS.md`; list the open ones
  here with the issue.
- **Next steps:** exact and ordered; the blockers name what is missing
  (permission, hardware, a maintainer decision).

Then update the PR descriptions and issues the work touched. Concurrent
workstreams each get their own section, so agents do not overwrite each
other's state.
