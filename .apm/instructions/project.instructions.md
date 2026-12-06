---
description: Rules for every change to Sexy Shell Config (SSC)
---

## Design principles

[`DESIGN_PRINCIPLES.md`](../../DESIGN_PRINCIPLES.md) is the binding baseline for
all further development of SSC. Read it and apply it when designing,
implementing and reviewing changes. It is the single source of truth for these
principles: refer to it rather than restating or copying them elsewhere.

## Architecture documentation

When a change affects documented architecture, use the
[diagram maintenance guide](../../docs/DEVELOPMENT.md#maintaining-architecture-diagrams)
to find and review the affected diagrams against the implementation.

## Tests

Run the [tests](../../docs/DEVELOPMENT.md#tests) for every change, and add
regression tests for changed behavior. Never run the installer against your
own `HOME`. On a Mac a test `HOME` isolates files, not settings: read that
section before running the installer with terminal options.

## Agent configuration

The rules in `.claude/rules/` are generated from `.apm/` with APM. Change the
files in `.apm/` and regenerate the rules as described in
[agent configuration](../../docs/DEVELOPMENT.md#agent-configuration).
