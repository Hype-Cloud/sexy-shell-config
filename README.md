# Dotfiles

A Zsh setup built around Powerlevel10k, Oh My Zsh, Fastfetch, eza, zoxide, and fzf.

## Install

Use Bash and a system Python 3.9+. The installer detects Apple Silicon macOS
and x86-64 Ubuntu or Debian, including WSL. It uses Homebrew across platforms.
For a fresh Linux or WSL system, install the [Homebrew system prerequisites](https://docs.brew.sh/Homebrew-on-Linux)
and Python 3 from the distribution first.

Download and extract a release, or clone this repository. From its directory run:

```sh
./install.sh --dry-run
./install.sh install
```

If managed paths already contain configuration, review the dry run and rerun with
`--yes` to authorize backups and replacement. The installer leaves your login
shell setting alone. Run `zsh -l` to start a session. For icons, select a Nerd Font
in your terminal. iTerm2 users can optionally copy `config/iterm2.json` into their
DynamicProfiles directory. Screenshots of the Fastfetch title can reveal the live
machine's username and hostname.

Keep machine-specific aliases in `~/.zshrc.local` with mode `600`. Start from
`.zshrc.local.example`. Keep credentials in your operating system keychain or
password manager. The `myip` helper queries api.ipify.org when invoked.

## Homebrew and general-purpose tools

Pass `--install-homebrew` to run [Homebrew's official installer](https://brew.sh/)
when brew is missing. Its normal setup prompts and any required elevation still
apply. When Homebrew already exists, the bootstrap is skipped.

```sh
./install.sh --dry-run --install-homebrew --with-tools
./install.sh install --install-homebrew --with-tools
```

`--with-tools` refreshes Homebrew's package metadata and installs or upgrades
the shell dependencies and selected general-purpose tools to their current
Homebrew versions. It includes Python, toilet, jq, ripgrep, fd, bat, and lazygit.
It also installs Docker Desktop on macOS, or the Docker CLI and Compose on Linux.
Launch Docker Desktop once to finish its setup. On Linux and WSL, provide a Docker
Engine separately. In WSL you can also use Docker Desktop's WSL integration.
An existing Docker Desktop installation outside Homebrew stays in place.

## Update and uninstall

Running `./install.sh` again in an interactive terminal offers **1) Update**
or **2) Restore** if a previous installation was recorded. A first install,
dry run, or explicit command skips this menu.

If a configuration write was interrupted, run `./install.sh recover --dry-run`
to preview the recovery, then `./install.sh recover` to undo that attempt.
Recovery preserves files edited after the interruption by stopping for review.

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

Run `python3 tests/test_install.py` and `shellcheck install.sh`.
A `vMAJOR.MINOR.PATCH` tag runs CI and creates a draft release with a tarball
and `SHA256SUMS`. Verify downloads using `shasum -a 256 -c SHA256SUMS` on macOS
or `sha256sum -c SHA256SUMS` on Linux.

The installer lifecycle has been tested on Apple Silicon macOS. Ubuntu and
Debian container jobs are configured in CI. WSL2 still needs a native verification run.

Project code is MIT licensed. The Powerlevel10k configuration derives from its
MIT-licensed template. See `LICENSE-powerlevel10k`. Oh My Zsh is MIT licensed.
Dependency code is installed independently from upstream, including the
GPL-3.0-only zsh-you-should-use plugin. See upstream projects for their licenses.
