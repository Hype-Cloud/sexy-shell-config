# Dotfiles

A Zsh setup built around Powerlevel10k, Oh My Zsh, Fastfetch, eza, zoxide, and fzf.

## Install

Use Bash, Python 3.9+, and [Homebrew](https://brew.sh/). The installer detects Apple
Silicon macOS and x86-64 Ubuntu or Debian, including WSL. It uses the same Homebrew
formulae across platforms. On Linux, follow Homebrew's instructions for installing
its system prerequisites first.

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

## Update and uninstall

Download and extract the new release, then run `./install.sh update` from it.
Run `./install.sh uninstall` to remove managed configuration and restore
backed-up files. The installer stops if a managed file differs from the installed
version. Move customizations to `~/.zshrc.local` before retrying. Package-manager
dependencies and the pinned Oh My Zsh checkout stay available after uninstall.
Installer state and original backups are in
`${XDG_DATA_HOME:-$HOME/.local/share}/hype-dotfiles`.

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
