# Changelog

## v0.1.7

### macOS disk image and Gatekeeper

- The disk image now has a single launcher, **Install Sexy Shell Config**, with
  a menu for install, install with iTerm2, and restore. Earlier images had two
  launchers plus a separate `Restore Config.command`, and each of those needed
  its own Gatekeeper approval.
- The launcher is the only executable file on the image. The bundled payload
  has no executable bits, and the build fails if any appear.
- The Apple Terminal font script is passed to `osascript` as text, so no file
  from the quarantined image is opened by path.
- Python runs with `-B -E -s`: no bytecode writes to the read-only image, and
  no `PYTHON*` variables or user site-packages are used.
- A missing `python3` (Command Line Developer Tools) is reported clearly.
- After installing from the image, the restore hint points to the image menu
  instead of a path under `/Volumes` that disappears when it is ejected.
- The release build runs every menu option from the mounted image in dry-run mode.
- The image is still unsigned and not notarized. See the README for the one
  approval macOS asks for and for the Gatekeeper-free command-line install.

### Fastfetch greeting

- Added `tests/startup_check.py`, which runs in CI on macOS and Linux and
  checks the greeting in real login shells with Powerlevel10k's instant prompt,
  after `reload`, through `status`, in compact mode, and stays quiet in
  non-interactive shells. The fix itself shipped in v0.1.6.

### Release and privacy

- Added a privacy test for personal home paths, private addresses, local
  hostnames, private keys, and unexpected e-mail addresses. It also runs on the
  extracted release archive.
- The release workflow verifies that the archive rebuilds byte for byte.

## v0.1.6

- Fastfetch runs before Powerlevel10k's instant prompt. The instant prompt
  redirects stdout while Zsh starts, so from the second shell onward, once its
  cache existed, the TTY check failed and the greeting was skipped.

## v0.1.5

- Both disk image launchers call the Python installer directly instead of the
  nested `install.sh`.

## v0.1.4

- Roll back shell and Terminal changes on cancellation.

## v0.1.3

- Renamed to Sexy Shell Config and simplified the macOS disk image.

## v0.1.2

- Stabilized the disk image mount check on CI.

## v0.1.1

- Compact Fastfetch status on Ubuntu and WSL.

## v0.1.0

- First release: portable Zsh configuration and installer.
