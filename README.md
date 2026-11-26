# Sexy Shell Config (SSC)

**Lower the learning curve, not the capabilities.**

SSC turns the plain macOS or Linux terminal into a friendly, good-looking and
fully capable Zsh setup in one step. It is made for people who are new to the
terminal: beginners, students and vibe coders who work with AI coding
assistants. It is the same toolset professionals use, without weeks of setting
it up.

- **Zero prerequisites. One command.** Nothing to install by hand first. SSC
  brings what it needs, including Homebrew on a Mac. *Zero prerequisites* means
  no tools you have to install yourself. SSC still installs dependencies, and
  macOS may ask for your administrator password once.
- **Apple Silicon native. No Rosetta required.** Every tool runs as a native
  ARM64 build on M1 and later Macs.
- **Safe to try.** SSC backs up your current shell settings before it changes
  anything, rolls back if you cancel, and `ssc-restore` brings your original
  setup back at any time.

## Install

Open **Terminal** (or iTerm2) and paste:

```sh
bash -c "$(curl -fsSL https://github.com/Hype-Cloud/sexy-shell-config/releases/latest/download/get.sh)"
```

Choose **1) Install or update**, answer a few questions (pressing Enter picks
the recommended answer), and open a new terminal window when it finishes.
That's it.

### What the installer asks

1. **Force Nano?** Nano is a terminal text editor so simple even your grandma
   can quit it. With Yes (recommended), Git, `sudoedit` and SSC's shortcuts use
   Nano. Choose No to keep your own editor.
2. **iTerm2?** (Mac, only if it is not installed.) A terminal app that shows
   this setup at its best. Optional; SSC works in Apple Terminal too.
3. **Apple Command Line Tools?** (Mac, first installation, only if they are
   missing.) Compilers, `make` and Git that many developer tools and AI coding
   assistants expect. Recommended, never required.
4. **Homebrew?** (Mac, only if it is missing.) The standard tool for adding
   software to a Mac. SSC needs it.

### Supported systems

| System | Notes |
| --- | --- |
| **macOS on Apple Silicon** (M1 or later) | Main platform. An administrator account is needed once, if Homebrew or the Command Line Tools are installed. |
| **Ubuntu or Debian** (x86-64) | Uses the system's APT packages. |
| **Windows with WSL** (Ubuntu or Debian, x86-64) | As above, inside WSL. |

Intel Macs and ARM64 Linux are not supported.

## What you get

- **A clear prompt** (Powerlevel10k) that shows the folder, Git status and
  more, with icons from the bundled **MesloLGS NF** font.
- **A system overview** (Fastfetch) and **one short tip** when a terminal opens.
- **Smarter everyday commands**: `ls` with icons (eza), `cd` that jumps to
  folders you visited by part of their name (zoxide), and fuzzy search of
  your command history with Ctrl+R (fzf).
- **Suggestions as you type** from your history, and **syntax highlighting**
  that shows a mistyped command in red before you run it.
- **Reminders** when you type a full command that has a shorter alias.
- **Terminal setup** on a Mac: the font is set in Apple Terminal, and iTerm2
  gets its own **Sexy Shell Config** profile.

### Commands to remember

Type **`tips`** at any time. It lists the aliases, keyboard shortcuts and
settings that work on your computer. Ctrl+X or q closes it.

| Command | What it does |
| --- | --- |
| `tips` | Help: aliases, shortcuts, navigation, settings |
| `aliases` | All aliases in one list |
| `ec` | Edit your own settings (`~/.zshrc.local`) |
| `ecx` | See the optional extras aliases |
| `reload` | Restart the shell after a change |
| `o` / `browse` | Open a file, folder or URL / open it in the browser |
| `docs` | Go to Documents |
| `myip` | Your local and public IP address |
| `gp` | `git push` |
| `status` | Show the system overview again |
| `upgrade` | Update everything Homebrew installed (macOS) |
| `ssc-update` | Update SSC to the latest release |
| `ssc-restore` | Remove SSC and bring back your original shell setup |

`status off` / `status on` and `tips off` / `tips on` turn the overview and
the startup tip off and on. Your choice is kept across sessions and updates.

## Make it yours

Type `ec` to open `~/.zshrc.local`, your own settings file. SSC loads it last
and never changes it, so your aliases and settings survive every update. The
first time, `ec` creates it so that only you can read it. Keep passwords and
API keys in your keychain or password manager, not in shell files.

**Extras** are more aliases for Docker, LazyGit, `dig` and other narrower
tasks ([`config/extras.zsh`](config/extras.zsh)). They are off by default.
Turn them on with `ssc-update --extras` and off with `ssc-update --no-extras`.

When the same alias exists in several places, `~/.zshrc.local` wins over the
main configuration, which wins over extras.

**Another editor:** answer No to *Force Nano*, or change it later with
`ssc-update --no-force-nano` (and back with `--force-nano`). Then set your
editor in `~/.zshrc.local`:

```zsh
export EDITOR=vim
export VISUAL=vim
```

Git keeps its own `core.editor` and `sequence.editor` in this mode, and
`sudoedit` respects `SUDO_EDITOR`.

## Update, cancel and restore

- **Update:** type `ssc-update`. It keeps your choices and `~/.zshrc.local`,
  says if you are already up to date, and never runs in the background or
  upgrades other software. Afterwards it shows the old and new version and
  where the backup is.
- **Cancel:** press **Ctrl+C** (or type **X** at a question). Configuration
  changes from that attempt are rolled back. Packages and fonts that were
  already installed may stay.
- **Restore:** type `ssc-restore` to return to the shell you had before SSC.
  If the shell no longer starts, the same works from any terminal, offline:

  ```sh
  ~/.local/share/ssc/installer/install.sh restore
  ```

**Backups.** Before every change, SSC saves the files it is about to change in
`~/SSC Backups`, in a new folder named after the time and the reason, for
example `2026-11-25_14-30-00_pre-update`. Nothing is overwritten. Each folder
has a `README.txt` that explains how to go back by hand. Backups stay on your
computer, are private to your user and never include your shell history or
`~/.zshrc.local`. If a backup cannot be written, nothing is changed.

A backup folder holds the configuration from just before one change;
`ssc-restore` returns to the shell from before the first SSC installation.
Homebrew, packages, fonts and apps that SSC installed stay installed.

If the terminal closes in the middle of a change, the next run of the
installer offers to recover.

## Good to know on a Mac

- **Homebrew** is installed from its official package after SSC checks that
  it is signed by Homebrew and notarized by Apple. macOS asks for your
  password once; SSC does not store it. SSC adds Homebrew to your shell, so
  there are no PATH steps to follow. If Homebrew is already installed, no
  password is needed.
- **Apple Command Line Tools** are optional. If you say yes, SSC searches
  Apple's servers for up to two minutes and shows the download progress;
  **S** or Ctrl+C skips at any time and SSC continues. If Apple's service
  fails, SSC can open Apple's own installation window (it may appear behind
  your terminal). Install them later with `xcode-select --install` or from
  [Apple Developer Downloads](https://developer.apple.com/download/all/).
  `tips` shows whether they are installed.
- **Rosetta:** if your terminal runs under Rosetta, the installer restarts
  itself natively. An Intel Homebrew in `/usr/local` is left alone and not used.
- **Apple Terminal:** SSC sets MesloLGS NF in Terminal's default and startup
  profiles. macOS asks once whether Terminal may control Terminal
  (Automation). If you decline, only the font step is rolled back.
- **iTerm2:** the **Sexy Shell Config** profile inherits everything else from
  your default profile. If iTerm2 is not running during the installation, it
  becomes the default; otherwise choose **Settings → Profiles → Other Actions
  → Set as Default**. Restore brings your previous default back.
- **Security settings:** files downloaded with curl are not quarantined, so
  you do not need to change any security setting.

## Fonts on other terminals

For the icons, the terminal app needs the **MesloLGS NF** font. SSC sets it up
in Apple Terminal and iTerm2. Elsewhere, install the four `.ttf` files from
[`fonts/meslo/`](fonts/meslo/) on the computer that runs the terminal:

- **Windows Terminal (WSL):** install the fonts in Windows, then open
  **Settings → Profiles → Ubuntu (or Debian) → Appearance → Font face** and
  select **MesloLGS NF**.
- **Other terminals and SSH:** select **MesloLGS NF** in the profile of the
  terminal on your own computer.

## Privacy

SSC has no telemetry and sends nothing about you anywhere. `myip` contacts
api.ipify.org only when you run it. Screenshots of the system overview can
show your username and computer name.

## Advanced

### Review before running

Download `get.sh` from the release, read it, verify it with `SHA256SUMS` from
the same release, and run `bash get.sh`. `get.sh` downloads the release
archive it was built for, checks its SHA-256, keeps a copy of the installer
in `~/.local/share/ssc/installer` and runs it.

### Manual installation from a release or checkout

Needs Bash and Python 3.9 or later. On a Mac, Homebrew must already be
installed (`get.sh` installs it for you). On Linux, the installer uses `sudo`
for APT when packages are missing.

```sh
version=v1.0.0
curl -fLO "https://github.com/Hype-Cloud/sexy-shell-config/releases/download/$version/ssc-$version.tar.gz"
curl -fLO "https://github.com/Hype-Cloud/sexy-shell-config/releases/download/$version/SHA256SUMS"
grep "ssc-$version.tar.gz" SHA256SUMS | shasum -a 256 -c
tar -xzf "ssc-$version.tar.gz" && cd "ssc-$version"
./install.sh --dry-run
./install.sh install
```

If files SSC manages already exist, review the dry run and run again with
`--yes` to allow the backup and replacement. The installer does not change
your login shell; run `zsh -l` to start a session. From a checkout,
`./install.sh update`, `./install.sh restore` and
`./install.sh recover [--dry-run]` do what `ssc-update`, `ssc-restore` and the
recovery offer do.

Options:

- `--with-tools` adds Python, toilet, jq, ripgrep, fd, bat, lazygit and
  Docker (Docker Desktop on macOS; launch it once to finish its setup). On
  Linux a working Docker CLI, including Docker Desktop's WSL integration, is
  reused.
- `--extras` / `--no-extras`, `--force-nano` / `--no-force-nano`: as above.
- `--skip-deps`: provide the dependencies yourself. Missing optional
  integrations are skipped by the shell.

### How dependencies are installed

- **macOS:** Homebrew in `/opt/homebrew` only, with native ARM64 builds of the
  shell tools, Python and Docker Desktop. iTerm2 ships one Universal app.
- **Ubuntu and Debian:** the distribution's APT packages, with pinned
  upstream checkouts of Oh My Zsh and Powerlevel10k, and pinned fzf shell
  integration where the APT version is old. Ubuntu 24.04 (the default WSL
  release) has no Fastfetch package, so SSC installs the official Fastfetch
  2.71.0 `.deb`, verified by a pinned SHA-256 checksum, without adding a
  package repository.

### Development and releases

Run `python3 -m unittest discover -s tests` and
`shellcheck get.sh install.sh`. After installing into a test
`HOME`, `python3 tests/startup_check.py` drives real login shells through a
pseudo-terminal and checks the startup overview with Powerlevel10k's instant
prompt, `reload`, `status`, the compact layout and non-interactive shells.

A `vMAJOR.MINOR.PATCH` tag runs CI and creates a draft release with the
archive, `get.sh` and `SHA256SUMS`. Archives are built with `git archive` and
are byte-for-byte reproducible from the tag. Verify downloads with
`shasum -a 256 -c SHA256SUMS` on macOS or `sha256sum -c SHA256SUMS` on Linux.

## How v1.0.0 was tested

SSC is tested automatically on every change, and by hand on real computers.
To be transparent about the scope:

**Tested by hand on real Macs (Apple silicon)**

- A clean MacBook Air M4 with macOS 26.1 and 27, without Apple's Command Line
  Tools: installing Homebrew from its signed package with one password, the
  full SSC installation without the Command Line Tools, the terminal fonts and
  iTerm2 profile, the aliases, `tips`, startup controls and `ssc-restore`, and
  installing the Command Line Tools through Apple's update service.
- A MacBook Pro M3 Pro with macOS 27.2.1 and an existing Zsh configuration:
  first installation with a backup, update, reinstallation, and the final
  look of the installer.

**Covered by automated tests only**

- The final order on a clean Mac, where one password covers both Homebrew and
  the Command Line Tools. Earlier builds tested by hand asked for it twice.
- The Command Line Tools error paths: no package offered, a timeout, S or
  Ctrl+C, a failed installation and Apple's installation window as a fallback.
- Refusing a Homebrew package with a wrong signature, and non-interactive runs.

**Linux and WSL**

- A full installation on Ubuntu 24.04 was run in clean Docker containers as a
  normal user with `sudo`, starting without Python and `tzdata`: once without
  a time zone and once with one already chosen, which the installation kept.
  This is a Linux test, not a WSL test.
- The automated tests cover the APT installation path on Ubuntu and Debian.
- WSL: v1.0.0 was tested by hand on Ubuntu 26.04.1 under WSL2, over SSH:
  installation, the new shell, `tips`, `aliases` and `ssc-restore`. Opening
  files and websites in Windows (`o`, `browse`) and the font setup in Windows
  Terminal were not part of this test.

If something does not work on your computer, please
[open an issue](https://github.com/Hype-Cloud/sexy-shell-config/issues).

## License and credits

Project code is MIT licensed. The Powerlevel10k configuration derives from its
MIT-licensed template; see `LICENSE-powerlevel10k`. Oh My Zsh is MIT licensed.
Dependencies are installed independently from upstream, including the
GPL-3.0-only zsh-you-should-use plugin; see the upstream projects for their
licenses.

[MesloLGS NF](https://github.com/romkatv/powerlevel10k/blob/master/font.md) is
based on Jim Lyles's Bitstream typeface and his adaptation for Apple, with
further work by André Berg. Roman Perepelitsa patched the font for
Powerlevel10k using tools originally developed by Ryan L McIntyre and the
Nerd Fonts contributors. The four unmodified font files come from
[Powerlevel10k Media](https://github.com/romkatv/powerlevel10k-media/tree/145eb9fbc2f42ee408dacd9b22d8e6e0e553f83d)
and are distributed under [Apache 2.0](fonts/meslo/LICENSE). See the
[upstream copyright notice](fonts/meslo/UPSTREAM-NOTICE.txt).
