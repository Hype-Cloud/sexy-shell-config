# Changelog

## v0.1.10

- The installer logo is centered on the real terminal width on macOS. The
  width came from `tput cols` inside a command substitution, where macOS
  reports its 80-column default, so wide windows showed the logo on the left.

## v0.1.8

- The installer logo and version line are centered on the terminal width.
- iTerm2 gets a **Sexy Shell Config** profile with MesloLGS NF, so the icons
  work without changing fonts by hand. It is an iTerm2 Dynamic Profile that
  inherits everything else from your default profile. When iTerm2 is not
  running it becomes the default; when the installer runs inside iTerm2, the
  current tab switches to it. Restore removes it and brings back your
  previous default profile.
- After installing, the installer shows how to load SSC right away
  (`exec zsh -l`) and introduces the `reload` alias, highlighted like the
  alias table.
- The version line uses the terminal's own dimmed text color, so it stays
  readable on the light variant of Apple Terminal's default Basic profile.
  The last rows of the gradient are darker for the same reason.

## v0.1.7

### Install with curl instead of a disk image

- New `get.sh`, published with each release:
  `bash -c "$(curl -fsSL https://github.com/Hype-Cloud/sexy-shell-config/releases/latest/download/get.sh)"`.
  It pins the release version and the SHA-256 of its archive, verifies the
  download, keeps the installer in `~/.local/share/hype-dotfiles/installer` for
  later restores, and offers install/update or restore. It also works as
  `curl … | bash`, reading answers from the terminal.
- Files downloaded with curl are not quarantined, so macOS Gatekeeper no longer
  asks for approval. The unsigned disk image required two approvals in System
  Settings and could be blocked by Chrome, so it is no longer published. The
  build script stays for a future signed and notarized release.
- iTerm2 is offered only when it is missing and the installer is not running
  in it (`TERM_PROGRAM`, `LC_TERMINAL`, the Applications folders and Spotlight).
  The default answer is no.
- The installer opens with a colored Sexy Shell Config logo and the version,
  with an ASCII fallback for narrow or non-UTF-8 terminals.
- Apple Terminal profile fonts are changed only when the installer runs in
  Apple Terminal. Elsewhere, the new `--fonts` option installs MesloLGS NF for
  your account without touching Terminal.

### Disk image hardening (kept for a future signed build)

- One launcher with an install/restore menu, no executable files in the
  payload, the Terminal font script passed to `osascript` as text, and a
  quarantine check in CI.

### Fastfetch greeting

- Added `tests/startup_check.py`, which runs in CI on macOS and Linux and
  checks the greeting in real login shells with Powerlevel10k's instant prompt,
  after `reload`, through `status`, in compact mode, and stays quiet in
  non-interactive shells. The fix itself shipped in v0.1.6 and was confirmed
  on a Mac.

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
