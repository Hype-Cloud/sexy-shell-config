# Changelog

## v0.1.15

- `ec` and `zshconfig` open `~/.zshrc.local`, your own settings, instead of the
  managed `~/.zshrc`. The first time they create it, readable only by you.
  Editing the managed file used to make later updates stop.
- `ssc-restore` restores the shell from before SSC. It asks first and runs the
  installer's existing restore. If the shell does not start, the installer
  copy's `install.sh restore` still works from any terminal; backups and
  `tips` say both.
- Everything is named after SSC: data in `~/.local/share/ssc`, Homebrew setup
  in `~/.ssc-brew.zsh`, and `_ssc_` functions and variables. Installations of
  earlier test releases use the old names and need a fresh install after
  restoring with their own installer.
- The `get.sh` tests no longer run twice.
- `status off` / `status on` choose whether the system overview shows when a
  terminal opens, independently of `tips off` / `tips on`. Both are kept
  across updates and in backups; `status` still shows it by hand.
- Below the startup tip: `More: tips · Disable: tips off · Clean terminal:
  Ctrl+L`, with commands and keys in their usual colors. The empty line above
  the tip only appears below a greeting.
- `tips` lists Ctrl+W, Ctrl+U, Ctrl+Q, Ctrl+L and, on Linux, Ctrl+← / Ctrl+→,
  each only when the shell has that key bound. The installer ends with the
  startup screen controls from the same code.
- Homebrew is installed from its official macOS package instead of its install
  script, so a new Mac no longer needs Apple's Command Line Tools. On a macOS
  26.1 Mac, Apple's update service did not offer them at all, and its search
  could hang for over 20 minutes. Homebrew supports bottles and casks without
  them on Apple silicon; its package needs no Git. SSC installs the package only
  when macOS accepts it as notarized and Homebrew's Developer ID (927JGANW46)
  signed it, asks for the password once for the package installer, and sets up
  Homebrew's update history right away. Git comes from Homebrew: the
  `/usr/bin/git` stub, which only opens Apple's install dialog, is no longer
  taken for a working Git. The earlier approach is kept on the
  `variant/clt-bootstrap` branch.
- Apple's Command Line Tools, recommended for development, are optional. On a
  first interactive installation on a Mac without them or Xcode, SSC asks with
  its other questions (`Install Apple Command Line Tools (recommended for
  development)? [Y/n]`). They are installed right after the Homebrew package,
  with the same password: the authorization is kept alive only for this step
  and forgotten right after it, before Homebrew's first update, the tools and
  the configuration run. With Homebrew already installed, the password is
  asked only when Apple offers a package. SSC searches without sudo for up to
  120 seconds and shows the download progress. S or Ctrl+C skips at any time
  without further offers; during the installation, they and five minutes
  without progress only end SSC's waiting. After a technical failure, SSC can
  open Apple's installation window, warns that it may appear behind the
  terminal and continues without waiting for it. The step never stops SSC's
  installation; a failure's log is kept. Without the tools, the installer ends
  with how to install them later; `tips` shows their state.
- Homebrew supports the latest update of each macOS version. On macOS 26.1,
  its Python could not load its XML module, which a newer system library
  provides, and SSC stopped while reading iTerm2's settings. SSC now reads them
  with macOS's `plutil` and no longer needs that module. If Homebrew's Python
  does not run at all, SSC says to install the macOS updates.
- Homebrew no longer stops to ask "Do you want to proceed with the
  installation?" before installing SSC's tools and their dependencies. Its new
  default ask mode is turned off for SSC's own installs (`HOMEBREW_NO_ASK`);
  the installer has already asked.
- The installer no longer prints a "Terminated: 15" line after installing
  Homebrew.
- Apple Terminal fonts: macOS registers the just installed MesloLGS NF in the
  background, so the first try to use it could fail on a new Mac and roll the
  whole installation back. SSC now tries again for up to 10 seconds. After a
  rollback the message no longer says the installation was interrupted.
- The installer ends with "Open a new terminal window or run exec zsh -l" in
  red, with the command in the command color, so nobody thinks nothing changed.
- `tips` taller than the window opens from the top in `less`, which says how to
  scroll and leaves the text on screen. The line below it says, in pink,
  "Ctrl+X or q to close (Ctrl+X also closes Nano)" (just q with an older less).
  In a tall window it prints as before.
- `python` runs `python3` where there is no `python` command, as on a new Mac.
  A `python` of its own (virtual environment, pyenv, system) is left alone.
- `ls -ltr` and other `ls` options eza reads differently work again with eza
  0.23 and later, which reports them with exit code 2 instead of 3.
- `tips` and a startup tip explain that Ctrl+D on an empty line closes the
  shell and its window.
- `ecx` shows the extras aliases read-only in Nano and explains how to change
  one in `~/.zshrc.local`. The extras file itself stays managed by SSC.
- `aliases` shows just the alias table, as the installer does.
- The zoxide tip and `tips` use `cd my-app` as the example instead of
  `cd docs`, which is also the name of the `docs` alias.

## v0.1.14

- A new Mac needs nothing but `curl` and an administrator account. On macOS
  the installer runs the official Homebrew installer before it looks for
  Python, so Apple's Command Line Tools are installed first and their Python
  can run. If no Python 3.9+ works, it installs it with Homebrew on macOS, or
  offers to install it with APT on Ubuntu and Debian. `/usr/bin/python3` is no
  longer started before the Command Line Tools exist, which used to open a
  dialog and stop.
- Homebrew setup: SSC explains why administrator permission is needed and asks
  once, then `sudo` asks for the password the standard way. The official
  installer runs in its `NONINTERACTIVE` mode with that authorization, which
  is renewed while it runs and forgotten afterwards. It no longer ends with
  steps to edit `~/.zprofile` and PATH: it is told that the shell already loads
  Homebrew, which SSC sets up. Its warnings, errors and progress are unchanged.
  With Homebrew already installed, no password is asked.
- Apple silicon only, natively: a terminal under Rosetta restarts the
  installer as ARM64, Intel Macs get a clear message, and only the Homebrew in
  `/opt/homebrew` is used. An Intel Homebrew in `/usr/local` is ignored, also by
  the shell. Unsupported Linux architectures are refused before any download.
- CI checks that the shell tools are ARM64 builds from the native Homebrew.
  A new workflow installs SSC with `get.sh` on a macOS runner whose Homebrew
  was moved away.

## v0.1.13

- The startup tip has an empty line above it and no icon.

## v0.1.12

- `myip` is listed in `tips` and in the installer's alias table. It stays in
  the main configuration, keeps its output, works on macOS and Linux, and only
  contacts api.ipify.org when you run it.

## v0.1.11

### Aliases and extras

- `gp` is `git push` again. The old `gp` staged everything, committed with an
  empty message and pushed, which could publish files such as `.env`.
- `ipconfig` no longer replaces the macOS command of the same name.
- `browse` opens the default browser on macOS, Linux and WSL instead of
  Chrome. `o` also works on WSL. Both explain when nothing can open the file.
- `ls` (eza) falls back to the system `ls` for options eza does not know, so
  `ls -ltr` and `ls -lt` work.
- New `config/extras.zsh` with the narrower aliases: `ohmyzsh`, `softreload`,
  `d`, `dps`, `publicip`, `lg`, `neo`, `convhtml` (macOS), `ipconfig` (Linux)
  and the editor shortcuts for `.md`, `.json`, `.cs`, `.ts` and `.html` files.
  Off for new installations; `--extras` / `--no-extras` turn them on and off and
  the choice is remembered. The installer names extras aliases that the main
  configuration replaces. `~/.zshrc.local` now loads after all SSC aliases.
- Aliases for optional tools (Docker, LazyGit, Neowofetch, `dig`, Fastfetch on
  macOS) exist only when the tool is installed.

### tips

- `tips` shows the active aliases, keyboard shortcuts, zoxide navigation,
  configuration and update help, adapted to the terminal width. The installer
  shows the same alias table and points to `tips`.
- A short random tip appears below the greeting when a terminal opens. It only
  mentions features this computer has. `tips off` / `tips on` are remembered.

### Updates and backups

- `ssc-update` updates SSC from the latest release, keeps your choices, says
  when SSC is already current and prints the old and new version, the backup
  and how to go back. `ssc-update --extras` / `--no-extras` change extras.
- Backups go to `~/SSC Backups/<date>_<time>_<reason>/` with a README. Older
  `~/Dotfiles Backups` folders are left alone. If the backup fails, nothing
  changes. A failed update keeps the previous installer copy.
- Updating from older releases adds the new managed files.

### Platforms

- Ubuntu 24.04 and WSL get Fastfetch from its official GitHub `.deb`,
  pinned to 2.71.0 and verified by SHA-256, installed with APT.
- The greeting and tip only run in interactive shells.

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
