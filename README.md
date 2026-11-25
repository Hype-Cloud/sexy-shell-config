# Sexy Shell Config (SSC)

A Zsh setup built around Powerlevel10k, Oh My Zsh, Fastfetch, eza, zoxide, and fzf.

## Install

### macOS disk image

On Apple Silicon, download the `macos-arm64.dmg` from Releases and verify its
SHA-256 against `SHA256SUMS`. Open the disk image and double-click
**Install Sexy Shell Config**, the only item on it. A menu in Terminal offers:

1. **Install or update** installs Zsh and sets up MesloLGS NF in Apple Terminal.
2. **Install or update, and install or update iTerm2** first installs or
   upgrades stable iTerm2 through Homebrew, then installs the same shell
   configuration. We recommend this option for the best experience. For an
   existing copy installed outside Homebrew, use **iTerm2 → Check for Updates**.
   Choose **MesloLGS NF** in iTerm2 or use the bundled profile described below.
3. **Restore your original shell configuration** restores the shell
   configuration and the previous Apple Terminal profile fonts. Font files,
   Homebrew packages, and iTerm2 stay installed.

The install options install the bundled fonts for your account and set the
font in Apple Terminal's default and startup profiles. Open a new terminal
window afterward.

#### First launch and Gatekeeper

The disk image is not signed with an Apple Developer ID and not notarized, so
macOS cannot verify it. macOS asks for your approval once, the standard way:

1. Double-click **Install Sexy Shell Config**. macOS reports that it could not
   verify the item. Choose **Done** (not **Move to Trash**).
2. Open **System Settings → Privacy & Security**, scroll to **Security**, and
   click **Open Anyway** next to *Install Sexy Shell Config*. Confirm with
   your password or Touch ID, then choose **Open Anyway** again.

The launcher is the only executable file on the disk image. It hands the rest
of the installer to the system's `python3` and `osascript` as data, so macOS has
nothing else from this project to assess. You do not need to disable Gatekeeper
or remove quarantine attributes, and you should not. Other dialogs you may see
come from macOS itself, not Gatekeeper:

- **Command Line Developer Tools**: if `python3` is not installed yet, macOS
  offers to install it. Finish that, then open the launcher again.
- **"Terminal" wants to control "Terminal"** (or iTerm2 wants to control
  Terminal): the Automation permission used to set the Terminal profile font.
  If you decline, only the font step fails and is rolled back.
- **Homebrew** asks for your password the first time it installs itself.
- **iTerm2** (option 2) shows the standard first-launch confirmation for apps
  downloaded from the internet. iTerm2 is notarized by its developer.

macOS may ask once again for a newly downloaded copy of the disk image, for
example a later release.

To avoid Gatekeeper entirely, use the command-line installation below. Files
downloaded with `curl` in Terminal are not marked as quarantined, which is the
same mechanism Homebrew's own installer relies on.

[Apple's guidance on opening downloaded software](https://support.apple.com/en-us/102445)

### Command-line installation

Use Bash and a system Python 3.9+. The installer detects Apple Silicon macOS
and x86-64 Ubuntu or Debian, including WSL2. macOS uses Homebrew. Linux uses
the distribution's APT repositories, with pinned upstream checkouts for Oh My
Zsh and Powerlevel10k. Older APT versions of fzf use pinned shell integration
scripts from upstream. Run the installer as your normal user. On Linux it uses
sudo for APT when packages are needed. Install Python 3 first if it is missing.
Fastfetch is installed when available, including on Ubuntu 26.04 and Debian 13.
On Ubuntu 24.04 the greeting is skipped unless Fastfetch is already available.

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

Keep machine-specific aliases in `~/.zshrc.local` with mode `600`. Start from
`.zshrc.local.example`. Keep credentials in your operating system keychain or
password manager. The `myip` helper queries api.ipify.org when invoked.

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

Download and extract the new release, then run `./install.sh update` from it.
Run `./install.sh restore` (or `./install.sh uninstall`) to restore the shell
configuration from before the first install, including original file permissions.
Open a fresh terminal tab to load it. If you edited a managed file and still
want to revert, run `./install.sh restore --yes` to save those edits first and
then restore the original. Your `~/.zshrc.local` stays in place.

Before changing configuration or installing dependencies on the first run, the
installer creates a private copy in `~/Dotfiles Backups` and prints its full path.
Updates and restores that change managed files also save a copy of the previous
configuration there. Use Finder's Go to Folder or your Linux file manager to open
it. `backup.json` records which files originally existed and their permissions.
Keep the installer's data directory for automatic restore
(`${XDG_DATA_HOME:-$HOME/.local/share}/hype-dotfiles`).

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
