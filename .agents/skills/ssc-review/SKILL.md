---
name: ssc-review
description: Review a Sexy Shell Config change independently against its issue, with risk-based acceptance tests and evidence. Use when asked to review, verify or accept a change or a PR, or before marking a change ready.
---

# SSC review

The method is #97's (independent acceptance scenarios, targeted fault
injection, stop conditions). This is the checklist; the issue stays
canonical.

1. **Scope:** read the issue's acceptance criteria and the decisions it
   cites, not the PR's own description of itself. List what the change must
   and must not do, including what must stay as it was.
2. **Risk:** rank the parts by what a failure costs: data loss, privilege,
   security (downloads, verification), restore, the user's own
   configuration. Review the high-risk parts line by line.
3. **Scenarios:** write the acceptance scenarios from the issue first, then
   map them to existing tests. Add only the missing ones (regression tests
   for changed behavior).
4. **Fault injection, where practical:** break one guarded line at a time
   (a check, a hash comparison, an ownership test) and confirm a test fails.
   Restore it afterwards. If the needed tool is not available here, say so;
   do not install around a refusal.
5. **Evidence:** run the `ssc-checks` skill. Report each result by kind
   (source review, local test, CI job and run, VM, physical hardware) and
   what was not run.
6. **Stop:** when every high-risk part has a passing test that fails when
   that part breaks, and no open finding is above "minor". Report findings
   with file:line, a concrete failure scenario and severity. Do not approve
   or merge.
