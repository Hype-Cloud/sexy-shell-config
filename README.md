# Sexy Shell Config (SSC)

A Zsh setup built around Powerlevel10k, Oh My Zsh, Fastfetch, eza, zoxide, and fzf.

## Install

### Quick install (macOS and Linux)

Open Terminal (or iTerm2) and run:

```sh
bash -c "$(curl -fsSL https://github.com/Hype-Cloud/sexy-shell-config/releases/latest/download/get.sh)"
```

A menu offers **1) Install or update** and **2) Restore your original shell
configuration**. `get.sh` downloads the release archive it was built for,
checks its SHA-256 (pinned inside `get.sh` by the release build), keeps a copy
of the installer in `~/.local/share/ssc/installer` and runs it.

#### What a new computer needs

- **Mac:** Apple silicon (M1 or later) and an administrator account. Nothing
  else: if Homebrew is missing, the installer asks once, then macOS asks for
  your password through `sudo` (SSC does not store it). SSC installs Homebrew
  from its official package, after checking that it is signed by Homebrew and
  notarized by Apple. Apple's Command Line Tools and Xcode are not needed:
  Homebrew installs ready-made packages without them. SSC adds Homebrew to your
  shell, so there are no PATH steps to follow, and installs Python and Git with
  Homebrew when needed. If Homebrew is already installed, no password is needed.
- **Apple Command Line Tools (optional, recommended):** compilers, `make` and
  Apple's Git, which many developer tools and AI coding assistants expect. On a
  first installation SSC asks about them with its other questions. They are
  installed right after Homebrew, with the same password: SSC searches Apple's
  servers for up to two minutes and shows the download progress, and S or
  Ctrl+C skips at any time. Then SSC forgets the administrator permission and
  installs everything else without it. If Apple's service fails, SSC can open
  Apple's own installation window instead and continues without waiting for
  it. SSC never depends on them. Install them later with
  `xcode-select --install` or from
  [Apple Developer Downloads](https://developer.apple.com/download/all/);
  `tips` shows whether they are installed.
- **Windows with WSL, Ubuntu or Debian:** x86-64. If Python 3 is missing, the
  installer offers to install it with APT, which asks for your password.

SSC uses only the native Homebrew in `/opt/homebrew` and installs Apple silicon
builds. If your terminal runs under Rosetta, the installer starts itself again
natively. An Intel Homebrew in `/usr/local` is left alone and not used, and the
shell prefers the native one. Homebrew installs native ARM64 builds of the shell
tools, Python and Docker Desktop. iTerm2 ships one Universal app that includes
ARM64. Intel Macs and ARM64 Linux are not supported.

On macOS it also installs Homebrew if needed, the shell dependencies, and the
MesloLGS NF fonts for your account:

- **In Apple Terminal**, it sets MesloLGS NF in Terminal's default and startup
  profiles. macOS asks once whether Terminal may control Terminal (Automation).
  If you decline, only the font step is rolled back.
- **iTerm2**: if you run the installer in iTerm2, or iTerm2 is already
  installed, nothing more happens. Otherwise the installer offers to install
  it through Homebrew (default: no). The installer adds a **Sexy Shell Config**
  iTerm2 profile with MesloLGS NF that inherits everything else from your
  default profile. If iTerm2 is not running, it becomes the default profile.
  If you run the installer inside iTerm2, the current tab switches to it, and
  you can make it the default under **Settings → Profiles → Other Actions →
  Set as Default**. Restore removes the profile and your previous default
  profile comes back.

Files that curl downloads are not quarantined, so macOS Gatekeeper does not
ask about them. You do not need to change any security setting. Other dialogs
come from macOS itself: the Command Line Developer Tools (for `python3`), the
Homebrew password, and iTerm2's first launch confirmation.

To review before running, download `get.sh` from the release, read it, and run
`bash get.sh`. Verify it with `SHA256SUMS` from the same release. To remove
SSC later, type `ssc-restore`. If the shell no longer starts, the kept
installer copy does the same from any terminal, offline:

```sh
~/.local/share/ssc/installer/install.sh restore
```

#### Why there is no disk image

Releases up to v0.1.6 shipped a macOS disk image. Without an Apple Developer ID
and notarization, current macOS versions require approving each unsigned item
in **System Settings → Privacy & Security**, and Chrome may block the download.
The disk image build (`macos/build-dmg.sh`) stays in the repository for a
future signed and notarized release.

### Manual installation from a release or checkout

Use Bash and a system Python 3.9+. The installer detects Apple Silicon macOS
and x86-64 Ubuntu or Debian, including WSL2. macOS uses Homebrew. Linux uses
the distribution's APT repositories, with pinned upstream checkouts for Oh My
Zsh and Powerlevel10k. Older APT versions of fzf use pinned shell integration
scripts from upstream. Run the installer as your normal user. On Linux it uses
sudo for APT when packages are needed. Install Python 3 first if it is missing.
Fastfetch comes from APT where available, including on Ubuntu 26.04 and Debian 13.
Ubuntu 24.04, the default WSL release, has no Fastfetch package. There the
installer uses the official Fastfetch 2.71.0 `.deb` from the Fastfetch GitHub
release, verified by a pinned SHA-256 checksum, and installs it with APT. It
adds no package repository.

Download and extract a release, or clone this repository. From its directory run:

```sh
version=v0.1.7
curl -fLO "https://github.com/Hype-Cloud/sexy-shell-config/releases/download/$version/ssc-$version.tar.gz"
curl -fLO "https://github.com/Hype-Cloud/sexy-shell-config/releases/download/$version/SHA256SUMS"
grep "ssc-$version.tar.gz" SHA256SUMS | shasum -a 256 -c
tar -xzf "ssc-$version.tar.gz" && cd "ssc-$version"
```

Then run:

```sh
./install.sh --dry-run
./install.sh install
```

If managed paths already contain configuration, review the dry run and rerun with
`--yes` to authorize backups and replacement. The installer leaves your login
shell setting alone. Run `zsh -l` to start a session.

For Powerlevel10k icons, open and install the four `.ttf` files in
[`fonts/meslo/`](fonts/meslo/) on the computer running your terminal:

- **WSL in Windows Terminal:** Install the fonts in Windows, then open
  **Settings → Profiles → Ubuntu (or Debian) → Appearance → Font face** and
  select **MesloLGS NF**. Save and open a new tab with that profile.
- **macOS Terminal:** Install the fonts with Font Book, then select
  **Terminal → Settings → Profiles → Text → Font → Change** and choose
  **MesloLGS NF** in the profile you use. This also applies to SSH sessions.
- **iTerm2:** Select **MesloLGS NF** in your profile's text settings.
  For the bundled profile, copy `config/iterm2.json` into iTerm2's
  DynamicProfiles directory.

Screenshots of the Fastfetch title can reveal the live machine's username and
hostname.

Keep machine-specific aliases in `~/.zshrc.local`: type `ec` (or `zshconfig`)
to open it. The first time, `ec` creates it with permissions only you can read.
SSC loads it last and never changes it, so updates keep your edits. Keep credentials in your operating system keychain or
password manager. The `myip` helper queries api.ipify.org when invoked.

## Aliases, extras and tips

Type `tips` for an overview of the aliases, keyboard shortcuts, folder
navigation, your configuration and updates. It lists only what works on your
computer. When a terminal opens, SSC shows the system overview (Fastfetch) and
one short tip below it. `status off` / `status on` and `tips off` / `tips on`
turn each of them off and on, independently; the choices are kept across
sessions and updates. `status` shows the overview any time, and Ctrl+L cleans
the terminal.

The main configuration improves a few everyday commands: `ls` uses eza with
icons (options eza does not know, such as `ls -ltr`, fall back to the system
`ls`), and `cd` uses zoxide, which also jumps to folders you visited by part
of their name. Other main aliases: `reload`, `ec`/`zshconfig`, `docs`, `o`,
`browse` (default browser on macOS, Linux and WSL), `myip` (local and public
IP address, online only when you run it), `gp` (`git push`),
`status`, and `upgrade` on macOS.

Extras are more aliases for Docker, LazyGit, Neowofetch, `dig` and a few
narrow tasks, in [`config/extras.zsh`](config/extras.zsh). They are off for new
installations. Turn them on with `ssc-update --extras` (or install with
`--extras`) and off with `ssc-update --no-extras`. The installer remembers the
choice. Aliases for optional tools appear only when the tool is installed.

When the same alias name has different commands, `~/.zshrc.local` wins over the
main configuration, which wins over extras. The installer names an extras
alias that the main configuration replaces. Aliases may use each other across
these files, for example `alias e=ec` in `~/.zshrc.local`.

### Choose your editor

The installer defaults to **Force Nano**. This overrides editor preferences
for interactive Zsh, Git commits and rebases, `sudoedit`, and the bundled
editor shortcuts. Answer **No** at the installer prompt or pass
`./install.sh install --no-force-nano` to keep your preferred editor.
The installer remembers your choice across updates. To change it later,
run `./install.sh update --no-force-nano` or `./install.sh update --force-nano`,
then open a new terminal tab.

With Force Nano disabled, you can choose Vim for your shell and shortcuts
by adding the following to `~/.zshrc.local`:

```zsh
export EDITOR=vim
export VISUAL=vim
```

In this mode, Git keeps its own editor settings, including `core.editor` for commit messages
and `sequence.editor` for interactive rebase. `sudoedit` also respects a
configured `SUDO_EDITOR`.

## Homebrew and general-purpose tools

Pass `--install-homebrew` to run [Homebrew's official installer](https://brew.sh/)
when brew is missing. Its normal setup prompts and any required elevation still
apply. When Homebrew already exists, the bootstrap is skipped.

```sh
./install.sh --dry-run --install-homebrew --with-tools
./install.sh install --install-homebrew --with-tools
```

`--with-tools` adds Python, toilet, jq, ripgrep, fd, bat, lazygit, and Docker.
On macOS it installs or upgrades selected Homebrew packages and Docker Desktop.
Launch Docker Desktop once to finish its setup. On Linux it installs missing
APT packages and selects a Compose package when available. A working Docker
CLI, including one provided by Docker Desktop's WSL integration, is reused.
On Ubuntu and Debian, omit `--install-homebrew`. Use the distribution's normal
upgrade process for APT packages.

## Update and uninstall

Running `./install.sh` again in an interactive terminal offers **1) Update**
or **2) Restore** if a previous installation was recorded. A first install,
dry run, or explicit command skips this menu.

Press **Ctrl+C** to cancel an installation or update. At a prompt, you can also
enter **X**. Once config changes start, cancellation rolls back that attempt,
including Apple Terminal profile fonts changed by the macOS installer.
Packages and font files that were already installed may remain.

If the terminal closes or the process is killed before rollback finishes,
the next interactive run offers to recover. You can also run
`./install.sh recover --dry-run` to preview recovery and `./install.sh recover`
to apply it. Recovery leaves edits made after the interruption for manual review.

Type `ssc-update` to update SSC itself to the latest release. It downloads
the release's `get.sh`, which checks the archive's SHA-256, and keeps your
choices for Force Nano, extras and startup tips as well as `~/.zshrc.local`.
If SSC is already up to date, it says so. It never runs in the background and
does not upgrade other software. After an update it prints the old and new
version and where the backup is. From a checkout, download and extract the new
release, then run `./install.sh update` from it.

Type `ssc-restore` to restore the shell configuration from before the first
install, including original file permissions. It asks first and then runs the
installer's restore. From a checkout, run `./install.sh restore` (or
`./install.sh uninstall`) instead. Open a fresh terminal tab to load it. If you edited a managed file and still
want to revert, run `./install.sh restore --yes` to save those edits first and
then restore the original. Your `~/.zshrc.local` stays in place.

Before it changes configuration or installs dependencies, the installer saves
a backup in `~/SSC Backups` and prints its full path. Each backup has its own
folder named after the time and the reason, for example
`2026-11-25_14-30-00_pre-update`, so no backup is overwritten. The first
installation's backup ends in `_pre-install`. A folder holds the managed files
(`home/`), the SSC settings that belong to them (`ssc-data/`), `backup.json`
with the original permissions, and a `README.txt` that explains how to go back
to that configuration by hand. Backups stay on your computer and the folder is
private to your user. They never include shell history or `~/.zshrc.local`.
If the backup cannot be written, nothing is changed.

Two kinds of going back: a backup folder holds the configuration from just
before one change, while `ssc-restore` returns to the shell from before the
first SSC installation.
Keep the installer's data directory for automatic restore
(`${XDG_DATA_HOME:-$HOME/.local/share}/ssc`).

Restore covers shell configuration and removes files created by the installer
where no original exists. Homebrew, installed or upgraded packages, Docker, and
the Oh My Zsh checkout stay installed.

Use `--skip-deps` when providing dependencies yourself. The shell handles missing
optional integrations. The Oh My Zsh checkout, if provided separately, should be
under the installer's data directory.

## Development and releases

Run `python3 -m unittest discover -s tests` and `shellcheck install.sh macos/*.sh`.
After installing into a test `HOME`, `python3 tests/startup_check.py` drives real
login shells through a pseudo-terminal and checks the Fastfetch greeting with
Powerlevel10k's instant prompt, `reload`, `status`, the compact layout and
non-interactive shells. CI runs it on macOS and Linux. Release archives are
built with `git archive` and are byte-for-byte reproducible from the tag.
A `vMAJOR.MINOR.PATCH` tag runs CI and creates a draft release with a tarball
and `SHA256SUMS`. Verify downloads using `shasum -a 256 -c SHA256SUMS` on macOS
or `sha256sum -c SHA256SUMS` on Linux.

The installer lifecycle has been tested on Apple Silicon macOS. Ubuntu and
Debian container jobs exercise the APT installation path. The v0.1.1 release archive was also tested on
Ubuntu 26.04.1 LTS (x86-64) under WSL2 with dependency installation enabled.
Using a temporary home directory on an existing Ubuntu installation, the test
verified installation, repeat installation, the update command, shell startup,
Fastfetch status output, and restoration of the original configuration.

Project code is MIT licensed. The Powerlevel10k configuration derives from its
MIT-licensed template. See `LICENSE-powerlevel10k`. Oh My Zsh is MIT licensed.
Dependency code is installed independently from upstream, including the
GPL-3.0-only zsh-you-should-use plugin. See upstream projects for their licenses.

## Font credits

[MesloLGS NF](https://github.com/romkatv/powerlevel10k/blob/master/font.md) is
based on Jim Lyles's Bitstream typeface and his adaptation for Apple, with
further work by André Berg. Roman Perepelitsa patched the font for
Powerlevel10k using tools originally developed by Ryan L McIntyre and the
Nerd Fonts contributors. The four unmodified font files come from
[Powerlevel10k Media](https://github.com/romkatv/powerlevel10k-media/tree/145eb9fbc2f42ee408dacd9b22d8e6e0e553f83d)
and are distributed under [Apache 2.0](fonts/meslo/LICENSE). See the
[upstream copyright notice](fonts/meslo/UPSTREAM-NOTICE.txt).
