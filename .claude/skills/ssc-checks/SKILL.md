---
name: ssc-checks
description: Run Sexy Shell Config's checks after a change and report the results, without touching the real HOME or installing anything. Use before committing or opening a pull request.
---

# SSC checks

1. From the repository root, run the checks in the "Tests" section of
   `docs/DEVELOPMENT.md`: the Python unit tests and ShellCheck.
2. PowerShell changes: if `pwsh` is installed, run the Pester files
   (`*.Tests.ps1`) under `tests/` that cover the change. If it is not, say
   that CI runs them; do not install PowerShell for this.
3. A real installation installs packages and changes the shell
   configuration. Leave it to CI (`.github/workflows/ci.yml` installs into a
   temporary `HOME` and runs `tests/startup_check.py`), a container or a
   virtual machine. Never run `install.sh`, `get.sh` or `get.ps1` against
   your own `HOME` or Windows account.
4. Add or update a regression test for the behavior you changed.
5. Report what ran, what passed, and what was skipped and why. Never weaken
   the product to make a check pass.
