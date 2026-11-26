# Development and releases

[← Back to the README](../README.md)

## Layout

- `get.sh`: the one-line installer attached to each release. It asks the
  questions, installs Homebrew and Python where needed, downloads and verifies
  the release archive, and runs `install.py`.
- `install.py`, `install.sh`, `terminal_setup.py`: the installer itself, with
  backups, rollback, recovery and restore.
- `config/`: the managed shell configuration (`zshrc`, `zprofile`, `tips.zsh`,
  `extras.zsh`, `p10k.zsh`, Fastfetch layouts).
- `fonts/meslo/`: the MesloLGS NF fonts. `macos/`: the Apple Terminal font
  script.
- `tests/`: the regression tests.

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
