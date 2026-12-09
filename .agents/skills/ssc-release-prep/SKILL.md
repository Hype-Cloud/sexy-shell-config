---
name: ssc-release-prep
description: Prepare a Sexy Shell Config release for the maintainer to approve. Use when asked to get a version ready; it stops before merging, tagging or publishing.
---

# Preparing a release

Only the maintainer merges, tags and publishes. Prepare everything up to that
point, then stop.

1. On a branch, move the entries under Unreleased in `CHANGELOG.md` to a
   section for the new version, as earlier releases do.
2. Check that the README, `docs/INSTALLATION.md`, `docs/USAGE.md`,
   `docs/TESTING.md` and the architecture pages describe what the release
   contains, and that `docs/TESTING.md` says what was tested where.
3. Run the checks (the `ssc-checks` skill) and wait for CI on the pull request.
4. Open the pull request as a draft. List what changed, what was tested and
   where, what still needs manual testing, and the steps left to the
   maintainer from `docs/DEVELOPMENT.md` (section "Continuous integration and
   releases"): merge, tag, check the draft release, publish.
5. Never create or push tags, start the release workflow with a tag, or
   create, edit or publish releases.
