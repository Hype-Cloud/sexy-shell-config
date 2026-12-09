---
name: ssc-platform-change
description: Checklist for adding or changing a platform, CPU architecture, Linux distribution or package manager that Sexy Shell Config supports. Use when changing platform detection or dependency installation.
---

# Changing what SSC supports

Read `DESIGN_PRINCIPLES.md` and `docs/architecture/platform-and-dependencies.md`
first. Advertise only what CI or a documented manual test has run, and say
what is untested.

These places must agree:

- `get.sh`: the `uname` check and its refusal message, and `ensure_python`,
  which installs Python before the installer runs. On Windows, `get.ps1`:
  its architecture check and the WSL distributions it accepts.
- `install.py`: `detect_platform()` and its refusal message, the dependency
  installer of the package manager and its package lists, and
  `record_get_installs` with the `--installed-by-get` choices.
- `cleanup.py`: an adapter for each package-manager channel, registered in
  `adapters()`, so a restore lists what SSC installed with a safe removal
  command.
- `config/zshrc`: plugin paths of the distribution's packages, and
  `_ssc_logo_pairs` for its logo color (at least 4.5:1 contrast).
- `.github/workflows/ci.yml`: a job or matrix entry on the platform, on a
  native runner where one exists.
- `tests/`: detection (accepted and refused), the package-manager commands and
  the cleanup adapter.
- Docs: the README platform table, `docs/INSTALLATION.md`, `docs/TESTING.md`
  (tested and untested), `docs/ARCHITECTURE.md`, the architecture pages and
  their diagrams, and `CHANGELOG.md` under Unreleased.

Package managers: install only what is missing, record only what SSC
installed, never remove or upgrade unrelated packages, and ask before
anything that changes the whole system.
